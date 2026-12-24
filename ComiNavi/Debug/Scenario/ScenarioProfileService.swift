#if DEBUG
import Foundation

/// The signed-in profile of every scenario but `signed-out`: Mika, signed
/// in with Google, with a generated avatar. Edits change the in-memory
/// profile the way the service would, including the revision and replayed
/// request IDs.
///
/// `signed-out` starts without a session, the team scenarios add Circle.ms
/// and Apple sign-ins, and `-cominavi-scenario-profile offline` makes every
/// edit fail as if the iPhone were offline.
actor ScenarioProfileService: CominaviProfileServicing {
    private let avatars: ScenarioAvatarStore
    private let gate = ScenarioGate()
    private var profile: CominaviUserProfile
    private var results: [UUID: CominaviUserProfile] = [:]
    private var isSignedIn: Bool
    private let isOffline: Bool

    init(
        avatars: ScenarioAvatarStore,
        member: ScenarioMember = ScenarioCast.mika,
        linksEveryProvider: Bool = false,
        isSignedIn: Bool = true,
        isOffline: Bool = false
    ) {
        self.avatars = avatars
        self.isSignedIn = isSignedIn
        self.isOffline = isOffline
        var identities = [
            CominaviProfileIdentity(
                provider: "google",
                providerUserID: "104920017463519208127",
                email: "\(member.key)@example.com"
            ),
        ]
        if linksEveryProvider {
            identities.insert(
                CominaviProfileIdentity(
                    provider: "circlems",
                    environment: "production",
                    providerUserID: "8812045",
                    email: "\(member.key).cm@example.com"
                ),
                at: 0
            )
            identities.append(CominaviProfileIdentity(
                provider: "apple",
                providerUserID: "001234.5c1a0e5d3f.0912",
                email: "x7k2m9q4ph@privaterelay.appleid.com"
            ))
        }
        profile = CominaviUserProfile(
            id: member.userID,
            displayName: member.displayName,
            avatarURL: member.avatarURL,
            revision: 3,
            identities: identities,
            displayNameExplicitlyEdited: true,
            avatarExplicitlyEdited: true
        )
    }

    /// Ends the session, as a sign-out or an account deletion does.
    func signOut() {
        isSignedIn = false
    }

    /// Holds `fetchProfile` until `work` finishes, so launch-time cleanup
    /// runs before the first screen asks for the profile.
    nonisolated func prepare(_ work: @escaping @Sendable () async -> Void) {
        gate.close()
        Task {
            await work()
            gate.open()
        }
    }

    /// A scenario has no session on the device; its profile is fetched.
    func storedUserProfile() -> CominaviUserProfile? { nil }

    func fetchProfile() async throws -> CominaviUserProfile {
        await gate.wait()
        guard isSignedIn else { throw CominaviServiceError.notLoggedIn }
        return profile
    }

    func updateDisplayName(
        _ displayName: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile {
        try await mutate(requestID: requestID) { profile in
            profile.displayName = displayName
            profile.displayNameExplicitlyEdited = true
        }
    }

    func uploadAvatar(
        _ data: Data,
        contentType: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile {
        let url = ScenarioMember.avatarURL(userID: profile.id)
        return try await mutate(requestID: requestID) { profile in
            avatars.setPicture(data, for: url)
            profile.avatarURL = url
            profile.avatarExplicitlyEdited = true
        }
    }

    func deleteAvatar(baseRevision: Int, requestID: UUID) async throws -> CominaviUserProfile {
        let url = ScenarioMember.avatarURL(userID: profile.id)
        return try await mutate(requestID: requestID) { profile in
            avatars.setPicture(nil, for: url)
            profile.avatarURL = nil
            profile.avatarExplicitlyEdited = true
        }
    }

    private func mutate(
        requestID: UUID,
        _ change: (inout CominaviUserProfile) -> Void
    ) async throws -> CominaviUserProfile {
        if let replayed = results[requestID] { return replayed }
        // A short delay, so saving states are visible on screen.
        try await Task.sleep(for: .milliseconds(300))
        if isOffline { throw URLError(.notConnectedToInternet) }
        change(&profile)
        profile.revision += 1
        results[requestID] = profile
        return profile
    }
}

/// A one-shot latch: `wait` returns at once while open.
final class ScenarioGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = true
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func close() {
        lock.withLock { isOpen = false }
    }

    func open() {
        let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { waiters.removeAll() }
            return waiters
        }
        ready.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if isOpen { return true }
                waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}
#endif
