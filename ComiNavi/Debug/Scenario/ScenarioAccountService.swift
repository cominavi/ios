#if DEBUG
import Foundation

/// Sign out, account deletion, Circle.ms copying and the push device of a
/// scenario. Each call waits a moment, so progress states are visible, and
/// then answers the way the service does.
struct ScenarioAccountService: ProfileAccountServicing {
    let profileService: ScenarioProfileService
    /// Copies fail as the service answers when Circle.ms refuses to renew
    /// the connection it keeps.
    var circlemsRefused = false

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

    func syncCirclemsFavorites(eventNumber: Int) async throws -> CirclemsFavoriteSyncResult {
        try await Task.sleep(for: .milliseconds(800))
        if circlemsRefused {
            AppScenario.log.notice("Refused the Circle.ms copy of C\(eventNumber, privacy: .public)")
            throw CominaviServiceError.server(
                code: "provider_credential_unavailable",
                message: "Provider credential is unavailable.",
                status: 404
            )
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
