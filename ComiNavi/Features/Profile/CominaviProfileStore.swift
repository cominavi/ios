import Foundation
import Observation

/// The signed-in person's profile and the outbox of their name and photo
/// changes. The rules of the outbox are in `ProfileChangeQueue`.
///
/// A change is written to durable storage before anything is sent. A change
/// that fails for a connection reason stays queued and is retried when the
/// network comes back; only a definitive rejection is shown as an error.
@MainActor
@Observable
final class CominaviProfileStore {
    private(set) var profile: CominaviUserProfile?
    private(set) var isLoading = false
    /// True while the outbox is sending.
    private(set) var isSaving = false
    private(set) var isIdentityVerified = false
    private(set) var requiresReauthentication = false
    /// A load or session problem, for the sign-in screen. Name and photo
    /// problems are in `rejection(for:)`.
    var issueMessage: String?
    /// True when the last send failed for a connection reason and changes
    /// are still waiting.
    private(set) var isWaitingForConnection = false
    private(set) var queue = ProfileChangeQueue()
    private var rejections: [PendingProfileChange.Subject: ProfileError] = [:]
    /// The name that the service rejected, kept for Try Again.
    private(set) var rejectedName: String?

    @ObservationIgnored private let service: any CominaviProfileServicing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey: String
    @ObservationIgnored private let mutationPersistence: any CominaviProfileMutationPersisting
    @ObservationIgnored private let onProfileIDChanged: ((String?) -> Void)?

    init(
        service: any CominaviProfileServicing,
        defaults: UserDefaults = .standard,
        storageKey: String = "cominavi.profile.v1",
        expectedUserID: String? = nil,
        initialRequiresReauthentication: Bool = false,
        mutationPersistence: any CominaviProfileMutationPersisting =
            InMemoryCominaviProfileMutationStore(),
        onProfileIDChanged: ((String?) -> Void)? = nil
    ) {
        self.service = service
        self.defaults = defaults
        self.storageKey = storageKey
        self.mutationPersistence = mutationPersistence
        self.onProfileIDChanged = onProfileIDChanged
        if let expectedUserID,
           let data = defaults.data(forKey: storageKey),
           let cached = try? JSONDecoder().decode(CominaviUserProfile.self, from: data),
           cached.id == expectedUserID
        {
            profile = cached
            // The cache is safe for offline use only because its public user
            // ID matches the ThisDeviceOnly Keychain account binding.
            isIdentityVerified = !initialRequiresReauthentication
            requiresReauthentication = initialRequiresReauthentication
            queue = Self.loadQueue(userID: expectedUserID, from: mutationPersistence)
        } else {
            // An unbound or differently bound cache is never authoritative
            // enough to open an account-scoped Shared Plan database.
            defaults.removeObject(forKey: storageKey)
        }
        // Remove the short-lived pre-release UserDefaults representation.
        defaults.removeObject(forKey: "\(storageKey).pending-mutation")
    }

    // MARK: - What the screens read

    var hasPendingChanges: Bool { !queue.isEmpty }
    var pendingChangeCount: Int { queue.count }

    /// The name to show: the newest one the person chose, sent or not.
    var displayName: String? {
        queue.latest(.name)?.displayName ?? profile?.displayName
    }

    /// The newest photo change, so the new photo shows while it uploads.
    var pendingPhotoChange: PendingProfileChange? { queue.latest(.photo) }

    func rejection(for subject: PendingProfileChange.Subject) -> ProfileError? {
        rejections[subject]
    }

    func dismissRejection(for subject: PendingProfileChange.Subject) {
        rejections[subject] = nil
        if subject == .name { rejectedName = nil }
    }

    // MARK: - Loading

    /// Opens the account of the session on this device with the profile that
    /// came with it. A sign-in answers with the profile, so a failed profile
    /// request after it no longer leaves the sign-in screen over a valid
    /// session. Returns whether it opened an account that was not open.
    @discardableResult
    func openStoredSession() async -> Bool {
        guard let stored = await service.storedUserProfile(),
              !isIdentityVerified || profile?.id != stored.id
        else { return false }
        setProfile(stored, reason: .fetched)
        isIdentityVerified = true
        requiresReauthentication = false
        issueMessage = nil
        return true
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            setProfile(try await service.fetchProfile(), reason: .fetched)
            isIdentityVerified = true
            requiresReauthentication = false
            issueMessage = nil
            await drainPendingChanges()
        } catch CominaviServiceError.notLoggedIn {
            expireSession(CominaviServiceError.notLoggedIn)
        } catch CominaviServiceError.authenticationStorageUnavailable {
            expireSession(CominaviServiceError.authenticationStorageUnavailable)
        } catch {
            if profile == nil { isIdentityVerified = false }
            if profile == nil { issueMessage = error.localizedDescription }
        }
    }

    // MARK: - Editing

    /// Queues a new name and sends it. Throws only for an invalid name, a
    /// signed-out store, or a change that could not be stored on the device.
    /// A change that waits for the network is not an error.
    func setDisplayName(_ value: String) async throws(ProfileError) {
        guard let profile, isIdentityVerified else { throw .notSignedIn }
        let name: String
        switch ProfileNameRules.validate(value) {
        case .empty: throw .nameEmpty
        case .tooLong: throw .nameTooLong
        case .valid(let valid): name = valid
        }
        dismissRejection(for: .name)
        var updated = queue
        let expected = queue.sent(.name)?.displayName ?? profile.displayName
        if name == expected {
            updated.removeUnsent(.name)
        } else {
            updated.enqueue(.displayName(name, userID: profile.id))
        }
        try commit(updated, userID: profile.id)
        await drainPendingChanges()
    }

    /// Queues a new photo (JPEG data from the crop) and sends it.
    func setAvatar(_ data: Data, contentType: String) async throws(ProfileError) {
        guard let profile, isIdentityVerified else { throw .notSignedIn }
        guard !data.isEmpty else { throw .photoUnreadable }
        dismissRejection(for: .photo)
        var updated = queue
        updated.enqueue(.avatarUpload(data, contentType: contentType, userID: profile.id))
        try commit(updated, userID: profile.id)
        await drainPendingChanges()
    }

    func removeAvatar() async throws(ProfileError) {
        guard let profile, isIdentityVerified else { throw .notSignedIn }
        dismissRejection(for: .photo)
        var updated = queue
        if profile.avatarURL == nil, queue.sent(.photo) == nil {
            updated.removeUnsent(.photo)
        } else {
            updated.enqueue(.avatarDelete(userID: profile.id))
        }
        try commit(updated, userID: profile.id)
        await drainPendingChanges()
    }

    /// Drops every queued change of `subject`, sent or not. The service keeps
    /// whatever it already applied; the next load shows it.
    func discardPendingChanges(_ subject: PendingProfileChange.Subject) throws(ProfileError) {
        guard let userID = profile?.id ?? queue.changes.first?.userID else { return }
        var updated = queue
        updated.removeAll(subject)
        try commit(updated, userID: userID)
        if queue.isEmpty { isWaitingForConnection = false }
    }

    /// Sends queued changes one at a time until the queue is empty, a send
    /// fails for a connection reason, or the session ends.
    func drainPendingChanges() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        var savedName = false

        while isIdentityVerified,
              let profile,
              let change = queue.next,
              change.userID == profile.id
        {
            if !change.hasBeenSent, isAlreadyApplied(change, to: profile) {
                var updated = queue
                updated.remove(change.requestID)
                guard (try? commit(updated, userID: profile.id)) != nil else { return }
                continue
            }

            var sending = queue
            sending.markSent(change.requestID, baseRevision: profile.revision)
            do {
                try commit(sending, userID: profile.id)
            } catch {
                // Nothing is sent before the outbox is durable.
                return
            }
            guard let outgoing = queue.changes.first(where: { $0.requestID == change.requestID })
            else { continue }

            do {
                let updatedProfile = try await send(outgoing)
                finish(outgoing)
                setProfile(updatedProfile, reason: .ownChange(outgoing.subject))
                isWaitingForConnection = false
                if outgoing.subject == .name { savedName = true }
            } catch {
                if case CominaviServiceError.revisionConflict = error {
                    await reconcileConflict(of: outgoing, nameWasSaved: savedName)
                    continue
                }
                if Self.isDefinitiveFailure(error) {
                    finish(outgoing)
                    reject(outgoing, nameWasSaved: savedName)
                    continue
                }
                if Self.endsSession(error) {
                    // The exact request waits for the person to sign in
                    // again; no connection will send it before then.
                    isWaitingForConnection = false
                    expireSession(.notLoggedIn)
                    return
                }
                // Offline, a timeout or a server outage: the exact request
                // waits for the next attempt.
                isWaitingForConnection = true
                return
            }
        }
        if queue.isEmpty { isWaitingForConnection = false }
    }

    // MARK: - Session

    func clear() {
        let previousUserID = profile?.id
        profile = nil
        isIdentityVerified = false
        requiresReauthentication = false
        issueMessage = nil
        isWaitingForConnection = false
        rejections = [:]
        rejectedName = nil
        defaults.removeObject(forKey: storageKey)
        queue = ProfileChangeQueue()
        if let previousUserID { try? mutationPersistence.clear(userID: previousUserID) }
        if previousUserID != nil {
            onProfileIDChanged?(nil)
        }
    }

    func invalidateIdentityVerification(issueMessage: String? = nil) {
        isIdentityVerified = false
        requiresReauthentication = true
        if let issueMessage { self.issueMessage = issueMessage }
    }

    /// Records a definitive authentication failure from `load()`. Only a
    /// session that existed on this device can expire: a person who never
    /// signed in, or who signed out, sees the first-launch sign-in screen
    /// without a re-authentication notice.
    private func expireSession(_ error: CominaviServiceError) {
        let hadSession = profile != nil || requiresReauthentication
        isIdentityVerified = false
        requiresReauthentication = hadSession
        issueMessage = hadSession ? error.localizedDescription : nil
    }

    // MARK: - Internals

    private enum ProfileUpdateReason {
        case fetched
        case ownChange(PendingProfileChange.Subject)
    }

    private func setProfile(_ new: CominaviUserProfile, reason: ProfileUpdateReason) {
        var new = new
        let old = profile?.id == new.id ? profile : nil
        switch reason {
        case .ownChange(.name) where old?.avatarURL == new.avatarURL:
            new.avatarVersion = old?.avatarVersion ?? new.revision
        case .fetched where old?.avatarURL == new.avatarURL && old?.revision == new.revision:
            new.avatarVersion = old?.avatarVersion ?? new.revision
        default:
            new.avatarVersion = new.revision
        }
        let previousUserID = profile?.id
        if previousUserID != new.id {
            // The outbox is user-scoped. An explicit account transition
            // detaches the prior account's record without deleting it and
            // loads only the newly authenticated user's work.
            queue = Self.loadQueue(userID: new.id, from: mutationPersistence)
            rejections = [:]
            rejectedName = nil
            isWaitingForConnection = false
        }
        profile = new
        if let data = try? JSONEncoder().encode(new) {
            defaults.set(data, forKey: storageKey)
        }
        if previousUserID != new.id {
            onProfileIDChanged?(new.id)
        }
    }

    private func isAlreadyApplied(
        _ change: PendingProfileChange,
        to profile: CominaviUserProfile
    ) -> Bool {
        switch change.kind {
        case .displayName: change.displayName == profile.displayName
        case .avatarDelete: profile.avatarURL == nil
        case .avatarUpload: false
        }
    }

    private func send(_ change: PendingProfileChange) async throws -> CominaviUserProfile {
        guard let baseRevision = change.baseRevision else {
            throw CominaviServiceError.invalidResponse
        }
        switch change.kind {
        case .displayName:
            guard let displayName = change.displayName else {
                throw CominaviServiceError.invalidResponse
            }
            return try await service.updateDisplayName(
                displayName,
                baseRevision: baseRevision,
                requestID: change.requestID
            )
        case .avatarUpload:
            guard let data = change.avatarData, let contentType = change.contentType else {
                throw CominaviServiceError.invalidResponse
            }
            return try await service.uploadAvatar(
                data,
                contentType: contentType,
                baseRevision: baseRevision,
                requestID: change.requestID
            )
        case .avatarDelete:
            return try await service.deleteAvatar(
                baseRevision: baseRevision,
                requestID: change.requestID
            )
        }
    }

    /// Someone changed the profile on another device first. The change is
    /// dropped either way; it is an error only when the service's profile
    /// does not already say what the person asked for.
    private func reconcileConflict(of change: PendingProfileChange, nameWasSaved: Bool) async {
        finish(change)
        guard let authoritative = try? await service.fetchProfile() else {
            reject(change, nameWasSaved: nameWasSaved)
            return
        }
        setProfile(authoritative, reason: .fetched)
        isIdentityVerified = true
        if !isAlreadyApplied(change, to: authoritative) {
            reject(change, nameWasSaved: nameWasSaved)
        }
    }

    private func finish(_ change: PendingProfileChange) {
        var updated = queue
        updated.remove(change.requestID)
        try? commit(updated, userID: change.userID)
    }

    private func reject(_ change: PendingProfileChange, nameWasSaved: Bool) {
        switch change.subject {
        case .name:
            rejections[.name] = .nameNotSaved
            rejectedName = change.displayName
        case .photo:
            rejections[.photo] = nameWasSaved ? .nameSavedPhotoNotUsable : .photoNotUsable
        }
    }

    /// Writes the queue before it becomes the store's queue, so nothing is
    /// sent that a relaunch would not replay.
    private func commit(_ updated: ProfileChangeQueue, userID: String) throws(ProfileError) {
        do {
            if updated.isEmpty {
                try mutationPersistence.clear(userID: userID)
            } else {
                let data = try JSONEncoder().encode(updated.changes)
                try mutationPersistence.save(data, userID: userID)
            }
        } catch {
            throw .notSavedOnDevice
        }
        queue = updated
    }

    private static func loadQueue(
        userID: String,
        from persistence: any CominaviProfileMutationPersisting
    ) -> ProfileChangeQueue {
        guard let data = try? persistence.load(userID: userID) else { return ProfileChangeQueue() }
        let decoder = JSONDecoder()
        let changes: [PendingProfileChange]
        if let list = try? decoder.decode([PendingProfileChange].self, from: data) {
            changes = list
        } else if let single = try? decoder.decode(PendingProfileChange.self, from: data) {
            changes = [single]
        } else {
            changes = []
        }
        return ProfileChangeQueue(changes.filter { $0.userID == userID })
    }

    /// The service no longer accepts the session (a definitive 401 after
    /// the client's own refresh), so only signing in again helps.
    static func endsSession(_ error: Error) -> Bool {
        switch error {
        case CominaviServiceError.notLoggedIn, CominaviServiceError.authenticationStorageUnavailable:
            return true
        case CominaviServiceError.server(_, _, let status):
            return status == 401
        default:
            return false
        }
    }

    static func isDefinitiveFailure(_ error: Error) -> Bool {
        if case CominaviServiceError.revisionConflict = error { return true }
        if case CominaviServiceError.server(_, _, let status) = error {
            return (400..<500).contains(status) && status != 401 && status != 408 && status != 429
        }
        return false
    }
}
