import Foundation
import SwiftUI

/// Keeps the durable service logout as the first suspension/failure boundary.
/// The backend revokes the auth epoch and push registrations atomically; local
/// account caches are cleared only after the protected logout command exists.
@MainActor
struct ProfileLogoutCoordinator {
    let revokeSession: () async throws -> Void
    /// The logout request can take 30 seconds. A return to the app sends it
    /// again, and a person can sign in before the first answer arrives. The
    /// local data then belongs to the new session.
    let isSignedInAgain: () async -> Bool
    let clearLocalUserData: () async -> Void

    /// Returns whether the local data was cleared.
    func perform() async throws -> Bool {
        try await revokeSession()
        try Task.checkCancellation()
        guard await !isSignedInAgain() else { return false }
        await clearLocalUserData()
        return true
    }
}

/// Signing out of ComiNavi, from Account.
@MainActor
enum ProfileSessionActions {
    static func signOut(catalogLibrary: CatalogLibrary) async throws {
        AppTrack.userIntent(.signOutStarted)
        let dataSource = AppData.circlems
        let profileStore = AppData.profileStore
        let service = AppData.profileAccountService
        let coordinator = ProfileLogoutCoordinator(
            revokeSession: { try await service.revokeSession() },
            isSignedInAgain: { await AppData.hasStoredSession() },
            clearLocalUserData: {
                await AppData.clearSharedPlanUserData()
                CirclemsBrowserSessionPreference().markSignedOut()
                profileStore.clear()
                XCircleSearch.resetAll()
            }
        )
        guard try await coordinator.perform() else { return }
        withAnimation {
            AppData.userState.user = nil
            catalogLibrary.reset()
        }
        await dataSource?.cleanAllCaches()
    }

    static func deleteAccount() async throws {
        AppTrack.userIntent(.accountDeletionRequested)
        // The protected exact request remains queued for lifecycle and
        // reachability recovery when this fails. Caches are cleared only
        // after the service accepted the deletion.
        try await AppData.profileAccountService.deleteAccount()
    }
}
