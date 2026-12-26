import Foundation
import SwiftUI

/// Keeps the durable service logout as the first suspension/failure boundary.
/// The backend revokes the auth epoch and push registrations atomically; local
/// account caches are cleared only after the protected logout command exists.
@MainActor
struct ProfileLogoutCoordinator {
    let revokeSession: () async throws -> Void
    let clearLocalUserData: () async -> Void

    func perform() async throws {
        try await revokeSession()
        try Task.checkCancellation()
        await clearLocalUserData()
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
            clearLocalUserData: {
                await AppData.clearSharedPlanUserData()
                CirclemsBrowserSessionPreference().markSignedOut()
                profileStore.clear()
                XCircleSearch.resetAll()
            }
        )
        try await coordinator.perform()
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
