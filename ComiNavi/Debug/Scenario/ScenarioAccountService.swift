#if DEBUG
import Foundation

/// Sign out, account deletion, Circle.ms copying and the push device of a
/// scenario. Each call waits a moment, so progress states are visible, and
/// then answers the way the service does.
struct ScenarioAccountService: ProfileAccountServicing {
    let profileService: ScenarioProfileService
    /// How copies to Circle.ms answer (`-cominavi-scenario-circlems`).
    var circlemsMode = AppScenario.CirclemsMode.copies

    func revokeSession() async throws {
        try await Task.sleep(for: .milliseconds(600))
        await profileService.signOut()
        AppScenario.log.notice("Signed out")
    }

    func deleteAccount() async throws {
        try await Task.sleep(for: .milliseconds(900))
        await profileService.signOut()
        await MainActor.run {
            AppData.userState.installPersistedUser(nil)
            AppData.profileStore.clear()
        }
        await AppData.clearSharedPlanUserData()
        AppScenario.log.notice("Deleted the account")
    }

    func syncCirclemsFavorites(
        eventNumber: Int,
        accountID _: String
    ) async throws -> CirclemsFavoriteSyncResult {
        // Long enough to see the page's copying state.
        try await Task.sleep(for: .seconds(2))
        switch circlemsMode {
        case .copies:
            break
        case .refused:
            AppScenario.log.notice("Refused the Circle.ms copy of C\(eventNumber, privacy: .public)")
            throw CominaviServiceError.server(
                code: "provider_credential_unavailable",
                message: "Provider credential is unavailable.",
                status: 404
            )
        case .signIn:
            AppScenario.log.notice("Circle.ms asked to sign in again for C\(eventNumber, privacy: .public)")
            throw CominaviServiceError.server(
                code: "circlems_reauthorization_required",
                message: "Circle.ms requires authorization again.",
                status: 401
            )
        case .offline:
            AppScenario.log.notice("Copy of C\(eventNumber, privacy: .public) failed offline")
            throw URLError(.notConnectedToInternet)
        }
        AppScenario.log.notice("Copied favorites of C\(eventNumber, privacy: .public) to Circle.ms")
        return CirclemsFavoriteSyncResult(
            eventNumber: eventNumber,
            revision: 12,
            favoriteCount: 14,
            addedCount: 3,
            updatedCount: 1,
            unchangedCount: 10,
            skippedMemoOnlyCount: 0
        )
    }

    func disablePushDevice() async throws {
        try await Task.sleep(for: .milliseconds(300))
        AppScenario.log.notice("Turned off push on this device")
    }
}
#endif
