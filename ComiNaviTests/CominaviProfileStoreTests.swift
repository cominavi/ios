@testable import ComiNavi
import XCTest

@MainActor
final class CominaviProfileStoreTests: XCTestCase {
    private let userA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    private let userB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    private var suites: [String] = []

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        try await super.tearDown()
    }

    func testOfflineNameWaitsWithoutAnErrorAndRelaunchReplaysTheSameRequest() async throws {
        let initial = profile(userA, name: "Old")
        let defaults = try cachedDefaults(initial)
        let persistence = InMemoryCominaviProfileMutationStore()
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let first = makeStore(service, defaults, initial.id, persistence)

        try await first.setDisplayName("New")

        XCTAssertTrue(first.hasPendingChanges)
        XCTAssertTrue(first.isWaitingForConnection)
        XCTAssertNil(first.rejection(for: .name))
        XCTAssertEqual(first.displayName, "New")

        await service.setOffline(false)
        let relaunched = makeStore(service, defaults, initial.id, persistence)
        XCTAssertTrue(relaunched.hasPendingChanges)
        await relaunched.load()

        let attempts = await service.attempts
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(attempts[0].requestID, attempts[1].requestID)
        XCTAssertEqual(attempts[0].baseRevision, attempts[1].baseRevision)
        XCTAssertEqual(attempts[1].displayName, "New")
        XCTAssertEqual(relaunched.profile?.displayName, "New")
        XCTAssertFalse(relaunched.hasPendingChanges)
    }

    func testPhotoQueuedBehindANameTakesTheRevisionOfTheNamesAcknowledgement() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        try await store.setDisplayName("New")
        try await store.setAvatar(Data([0xFF]), contentType: "image/jpeg")
        XCTAssertEqual(store.pendingChangeCount, 2)

        await service.setOffline(false)
        await store.drainPendingChanges()

        let attempts = await service.attempts
        XCTAssertEqual(
            attempts.map(\.kind),
            [.displayName, .displayName, .displayName, .avatarUpload]
        )
        XCTAssertEqual(attempts.map(\.baseRevision), [1, 1, 1, 2])
        XCTAssertFalse(store.hasPendingChanges)
        XCTAssertEqual(store.profile?.revision, 3)
    }

    func testANewerNameWaitsBehindASentOne() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        try await store.setDisplayName("First")
        try await store.setDisplayName("Second")
        XCTAssertEqual(store.pendingChangeCount, 2)
        XCTAssertEqual(store.displayName, "Second")

        await service.setOffline(false)
        await store.drainPendingChanges()

        let attempts = await service.attempts
        XCTAssertEqual(attempts.map(\.displayName), ["First", "First", "First", "Second"])
        XCTAssertEqual(store.profile?.displayName, "Second")
    }

    func testReturningToTheSentNameDropsTheUnsentOne() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        try await store.setDisplayName("First")
        try await store.setDisplayName("Second")
        try await store.setDisplayName("First")

        XCTAssertEqual(store.pendingChangeCount, 1)
        XCTAssertEqual(store.displayName, "First")
    }

    func testConflictReconcilesAndShowsAnErrorOnlyWhenTheNameDiffers() async throws {
        let cached = profile(userA, name: "Here")
        var authoritative = cached
        authoritative.displayName = "Elsewhere"
        authoritative.revision = 2
        let service = ProfileServiceStub(profile: authoritative)
        let store = makeStore(service, try cachedDefaults(cached), cached.id)

        try await store.setDisplayName("Mine")

        XCTAssertEqual(store.profile?.displayName, "Elsewhere")
        XCTAssertEqual(store.rejection(for: .name), .nameNotSaved)
        XCTAssertEqual(store.rejectedName, "Mine")
        XCTAssertFalse(store.hasPendingChanges)

        try await store.setDisplayName("Mine")
        XCTAssertNil(store.rejection(for: .name))
        XCTAssertEqual(store.profile?.displayName, "Mine")
        let attempts = await service.attempts
        XCTAssertEqual(attempts.map(\.baseRevision), [1, 2])
        XCTAssertNotEqual(attempts[0].requestID, attempts[1].requestID)
    }

    func testRejectedPhotoAfterASavedNameSaysTheNameWasSaved() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        await service.rejectUploads()
        let store = makeStore(service, try cachedDefaults(initial), initial.id)
        try await store.setDisplayName("New")
        try await store.setAvatar(Data([0xFF]), contentType: "image/jpeg")

        await service.setOffline(false)
        await store.drainPendingChanges()

        XCTAssertEqual(store.profile?.displayName, "New")
        XCTAssertEqual(store.rejection(for: .photo), .nameSavedPhotoNotUsable)
        XCTAssertFalse(store.hasPendingChanges)
    }

    func testInvalidNameIsRefusedBeforeAnythingIsQueued() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        do throws(ProfileError) {
            try await store.setDisplayName("  ")
            XCTFail("An empty name must be refused")
        } catch {
            XCTAssertEqual(error, .nameEmpty)
        }
        do throws(ProfileError) {
            try await store.setDisplayName(String(repeating: "a", count: 81))
            XCTFail("A long name must be refused")
        } catch {
            XCTAssertEqual(error, .nameTooLong)
        }
        XCTAssertFalse(store.hasPendingChanges)
        let attempts = await service.attempts
        XCTAssertTrue(attempts.isEmpty)
    }

    func testNothingIsSentWhenTheChangeCannotBeStored() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        let store = makeStore(
            service,
            try cachedDefaults(initial),
            initial.id,
            FailingProfileMutationStore()
        )

        do throws(ProfileError) {
            try await store.setDisplayName("New")
            XCTFail("A change must be durable before it is sent")
        } catch {
            XCTAssertEqual(error, .notSavedOnDevice)
        }
        let attempts = await service.attempts
        XCTAssertTrue(attempts.isEmpty)
        XCTAssertFalse(store.hasPendingChanges)
    }

    func testDiscardRemovesQueuedChangesOfOneSubject() async throws {
        let initial = profile(userA, name: "Old")
        let persistence = InMemoryCominaviProfileMutationStore()
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(initial), initial.id, persistence)
        try await store.setDisplayName("New")
        try await store.setAvatar(Data([0xFF]), contentType: "image/jpeg")

        try store.discardPendingChanges(.name)

        XCTAssertEqual(store.queue.changes.map(\.kind), [.avatarUpload])
        XCTAssertEqual(store.displayName, "Old")
        try store.discardPendingChanges(.photo)
        XCTAssertNil(persistence.load(userID: initial.id))
    }

    func testOwnNameChangeKeepsTheAvatarVersionAndAPhotoChangeMovesIt() async throws {
        var initial = profile(userA, name: "Old")
        initial.avatarURL = URL(string: "/api/v2/users/\(userA)/avatar")
        let service = ProfileServiceStub(profile: initial)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)
        await store.load()
        let loadedVersion = try XCTUnwrap(store.profile?.avatarVersion)

        try await store.setDisplayName("New")
        XCTAssertEqual(store.profile?.avatarVersion, loadedVersion)

        try await store.setAvatar(Data([0xFF]), contentType: "image/jpeg")
        XCTAssertEqual(store.profile?.avatarVersion, store.profile?.revision)
        XCTAssertNotEqual(store.profile?.avatarVersion, loadedVersion)
    }

    func testAccountSwitchDetachesThePriorUsersQueue() async throws {
        let a = profile(userA, name: "A")
        let persistence = InMemoryCominaviProfileMutationStore()
        let service = ProfileServiceStub(profile: a)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(a), a.id, persistence)
        try await store.setDisplayName("A2")
        XCTAssertTrue(store.hasPendingChanges)

        await service.setOffline(false)
        await service.setProfile(profile(userB, name: "B"))
        await store.load()

        XCTAssertEqual(store.profile?.id, userB)
        XCTAssertFalse(store.hasPendingChanges)
        XCTAssertNotNil(persistence.load(userID: userA), "A's record is kept for A")
    }

    func testCachedProfileNeedsTheProtectedUserBinding() throws {
        let a = profile(userA, name: "A")
        let service = ProfileServiceStub(profile: a)

        let mismatched = makeStore(service, try cachedDefaults(a), userB)
        XCTAssertNil(mismatched.profile)
        XCTAssertFalse(mismatched.isIdentityVerified)

        let matching = makeStore(service, try cachedDefaults(a), userA)
        XCTAssertEqual(matching.profile?.id, userA)
        XCTAssertTrue(matching.isIdentityVerified)

        let reauthentication = CominaviProfileStore(
            service: service,
            defaults: try cachedDefaults(a),
            storageKey: "profile",
            expectedUserID: userA,
            initialRequiresReauthentication: true
        )
        XCTAssertFalse(reauthentication.isIdentityVerified)
        XCTAssertTrue(reauthentication.requiresReauthentication)
    }

    func testAnExpiredSessionAsksToSignInAgainAndKeepsTheChange() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.expireSession()
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        try await store.setDisplayName("New")

        XCTAssertTrue(store.requiresReauthentication)
        XCTAssertFalse(store.isIdentityVerified)
        XCTAssertFalse(store.isWaitingForConnection)
        XCTAssertTrue(store.hasPendingChanges)
        XCTAssertNil(store.rejection(for: .name))
        XCTAssertEqual(
            ProfileAccountRowSubtitle(
                requiresReauthentication: store.requiresReauthentication,
                hasPendingChanges: store.hasPendingChanges,
                isWaitingForConnection: store.isWaitingForConnection
            ),
            .signInToSend
        )

        // Needs Your Attention offers signing in, not sending again.
        var inputs = AttentionInputs()
        ProfileAttention.addUnsentProfileChanges(of: store, to: &inputs)
        XCTAssertEqual(AttentionRules.items(inputs), [.profileChange(.name, needsSignIn: true)])
    }

    /// `invalidateIdentityVerification()` without a message is what each
    /// sign-in attempt and each sign-out do to the store.
    func testOnlyASessionThatExistedAsksToSignInAgain() async throws {
        let a = profile(userA, name: "A")
        let expired = CominaviServiceError.notLoggedIn.localizedDescription
        let service = ProfileServiceStub(profile: a)

        // Never signed in, then a cancelled attempt.
        let newPerson = CominaviProfileStore(
            service: service,
            defaults: try emptyDefaults(),
            storageKey: "profile"
        )
        XCTAssertEqual(SignInReason(profileStore: newPerson), .firstLaunch)
        newPerson.invalidateIdentityVerification()
        XCTAssertTrue(newPerson.requiresReauthentication)
        XCTAssertEqual(SignInReason(profileStore: newPerson), .firstLaunch)

        // An expired session, also after a cancelled attempt.
        let member = makeStore(service, try cachedDefaults(a), userA)
        member.invalidateIdentityVerification(issueMessage: expired)
        let signInAgain = SignInReason.sessionExpired(message: expired, displayName: "A")
        XCTAssertEqual(SignInReason(profileStore: member), signInAgain)
        member.invalidateIdentityVerification()
        XCTAssertEqual(SignInReason(profileStore: member), signInAgain)

        // A message about the session, without a profile on this device.
        newPerson.invalidateIdentityVerification(issueMessage: expired)
        XCTAssertEqual(
            SignInReason(profileStore: newPerson),
            .sessionExpired(message: expired, displayName: nil)
        )

        // Signed out by the person, then a cancelled attempt.
        member.invalidateIdentityVerification()
        member.clear()
        XCTAssertEqual(SignInReason(profileStore: member), .firstLaunch)
        member.invalidateIdentityVerification()
        XCTAssertEqual(SignInReason(profileStore: member), .firstLaunch)
    }

    func testAChangeWaitingForAConnectionNeedsNoAttention() async throws {
        let initial = profile(userA, name: "Old")
        let service = ProfileServiceStub(profile: initial)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(initial), initial.id)

        try await store.setDisplayName("New")

        XCTAssertTrue(store.isWaitingForConnection)
        var inputs = AttentionInputs()
        ProfileAttention.addUnsentProfileChanges(of: store, to: &inputs)
        XCTAssertEqual(AttentionRules.items(inputs), [])
    }

    func testAccountRowAsksToSignInBeforeSayingItWaitsForAConnection() {
        XCTAssertEqual(
            ProfileAccountRowSubtitle(
                requiresReauthentication: true,
                hasPendingChanges: true,
                isWaitingForConnection: true
            ),
            .signInToSend
        )
        XCTAssertEqual(
            ProfileAccountRowSubtitle(
                requiresReauthentication: true,
                hasPendingChanges: false,
                isWaitingForConnection: false
            ),
            .signInToEdit
        )
        XCTAssertEqual(
            ProfileAccountRowSubtitle(
                requiresReauthentication: false,
                hasPendingChanges: true,
                isWaitingForConnection: true
            ),
            .waitingForConnection
        )
        XCTAssertEqual(
            ProfileAccountRowSubtitle(
                requiresReauthentication: false,
                hasPendingChanges: true,
                isWaitingForConnection: false
            ),
            .summary
        )
    }

    func testCachedProfileStaysVerifiedWhenOffline() async throws {
        let a = profile(userA, name: "A")
        let service = ProfileServiceStub(profile: a)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(a), userA)

        await store.load()

        XCTAssertEqual(store.profile?.displayName, "A")
        XCTAssertTrue(store.isIdentityVerified)
        XCTAssertNil(store.issueMessage)
    }

    /// Signed in, then the separate profile request failed: the sign-in
    /// screen stayed over a valid session until the app was started again.
    func testASignInOpensTheAccountWhenTheProfileRequestFails() async throws {
        let a = profile(userA, name: "A")
        let service = ProfileServiceStub(profile: a)
        await service.setOffline(true)
        let store = makeStore(service, try emptyDefaults(), userA)
        await store.load()
        XCTAssertFalse(store.isIdentityVerified)

        await service.storeSession(of: a)
        let opened = await store.openStoredSession()
        await store.load()

        XCTAssertTrue(opened)
        XCTAssertTrue(store.isIdentityVerified)
        XCTAssertEqual(store.profile?.id, userA)
        XCTAssertNil(store.issueMessage)
        let openedAgain = await store.openStoredSession()
        XCTAssertFalse(openedAgain)
    }

    func testSigningInAgainOpensTheAccountWhenTheProfileRequestFails() async throws {
        let a = profile(userA, name: "A")
        let service = ProfileServiceStub(profile: a)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(a), userA)
        store.invalidateIdentityVerification(issueMessage: "expired")

        let openedWithoutASession = await store.openStoredSession()
        XCTAssertFalse(openedWithoutASession)
        XCTAssertTrue(store.requiresReauthentication)

        await service.storeSession(of: a)
        await store.openStoredSession()
        await store.load()

        XCTAssertTrue(store.isIdentityVerified)
        XCTAssertFalse(store.requiresReauthentication)
        XCTAssertNil(store.issueMessage)
    }

    func testTheStoredSessionReplacesAnotherAccountThatIsOpen() async throws {
        let a = profile(userA, name: "A")
        let service = ProfileServiceStub(profile: a)
        await service.setOffline(true)
        let store = makeStore(service, try cachedDefaults(a), userA)
        XCTAssertTrue(store.isIdentityVerified)

        await service.storeSession(of: a)
        let reopened = await store.openStoredSession()
        XCTAssertFalse(reopened)

        await service.storeSession(of: profile(userB, name: "B"))
        let opened = await store.openStoredSession()
        XCTAssertTrue(opened)
        XCTAssertEqual(store.profile?.id, userB)
    }

    // MARK: - Helpers

    private func emptyDefaults() throws -> UserDefaults {
        let suite = "profile-store-\(UUID())"
        suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func profile(_ id: String, name: String) -> CominaviUserProfile {
        CominaviUserProfile(
            id: id,
            displayName: name,
            avatarURL: nil,
            revision: 1,
            identities: [],
            displayNameExplicitlyEdited: false,
            avatarExplicitlyEdited: false
        )
    }

    private func cachedDefaults(_ profile: CominaviUserProfile) throws -> UserDefaults {
        let suite = "profile-store-\(UUID())"
        suites.append(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(try JSONEncoder().encode(profile), forKey: "profile")
        return defaults
    }

    private func makeStore(
        _ service: ProfileServiceStub,
        _ defaults: UserDefaults,
        _ expectedUserID: String,
        _ persistence: any CominaviProfileMutationPersisting = InMemoryCominaviProfileMutationStore()
    ) -> CominaviProfileStore {
        CominaviProfileStore(
            service: service,
            defaults: defaults,
            storageKey: "profile",
            expectedUserID: expectedUserID,
            mutationPersistence: persistence
        )
    }
}

private actor ProfileServiceStub: CominaviProfileServicing {
    struct Attempt: Sendable {
        let kind: PendingProfileChange.Kind
        let displayName: String?
        let baseRevision: Int
        let requestID: UUID
    }

    private var profile: CominaviUserProfile
    private var storedProfile: CominaviUserProfile?
    private var isOffline = false
    private var isSessionExpired = false
    private var rejectsUploads = false
    private(set) var attempts: [Attempt] = []

    init(profile: CominaviUserProfile) {
        self.profile = profile
    }

    func setOffline(_ offline: Bool) { isOffline = offline }
    func expireSession() { isSessionExpired = true }
    func rejectUploads() { rejectsUploads = true }
    func setProfile(_ profile: CominaviUserProfile) { self.profile = profile }
    func storeSession(of profile: CominaviUserProfile) { storedProfile = profile }

    func storedUserProfile() -> CominaviUserProfile? { storedProfile }

    func fetchProfile() async throws -> CominaviUserProfile {
        if isOffline { throw URLError(.notConnectedToInternet) }
        return profile
    }

    func updateDisplayName(
        _ displayName: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile {
        attempts.append(Attempt(
            kind: .displayName,
            displayName: displayName,
            baseRevision: baseRevision,
            requestID: requestID
        ))
        try check(baseRevision)
        profile.displayName = displayName
        profile.revision += 1
        return profile
    }

    func uploadAvatar(
        _ data: Data,
        contentType: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile {
        attempts.append(Attempt(
            kind: .avatarUpload,
            displayName: nil,
            baseRevision: baseRevision,
            requestID: requestID
        ))
        try check(baseRevision)
        if rejectsUploads {
            throw CominaviServiceError.server(
                code: "avatar_invalid",
                message: "invalid image",
                status: 422
            )
        }
        profile.avatarURL = URL(string: "/api/v2/users/\(profile.id)/avatar")
        profile.revision += 1
        return profile
    }

    func deleteAvatar(baseRevision: Int, requestID: UUID) async throws -> CominaviUserProfile {
        attempts.append(Attempt(
            kind: .avatarDelete,
            displayName: nil,
            baseRevision: baseRevision,
            requestID: requestID
        ))
        try check(baseRevision)
        profile.avatarURL = nil
        profile.revision += 1
        return profile
    }

    private func check(_ baseRevision: Int) throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        if isSessionExpired { throw CominaviServiceError.notLoggedIn }
        guard baseRevision == profile.revision else {
            throw CominaviServiceError.revisionConflict(
                code: "profile_revision_conflict",
                message: "stale profile revision",
                currentRevision: profile.revision,
                currentPlan: nil
            )
        }
    }
}

private struct FailingProfileMutationStore: CominaviProfileMutationPersisting {
    func load(userID: String) throws -> Data? { nil }
    func save(_ data: Data, userID: String) throws {
        throw CocoaError(.fileWriteNoPermission)
    }
    func clear(userID: String) throws {}
}
