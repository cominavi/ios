import Foundation
import UserNotifications

/// The service calls of the Profile pages besides the profile itself. The
/// app uses `CominaviServiceClient`; a Debug scenario uses a fake, so every
/// Profile page can be driven offline.
protocol ProfileAccountServicing: Sendable {
    /// Ends the session on the service. Local data is cleared by the caller
    /// only after this returns.
    func revokeSession() async throws
    /// Asks the service to delete the account, then clears this device's
    /// copy of it.
    func deleteAccount() async throws
    /// Copies for `accountID`, or ends as cancelled when a different account
    /// is signed in.
    func syncCirclemsFavorites(
        eventNumber: Int,
        accountID: String
    ) async throws -> CirclemsFavoriteSyncResult
    func disablePushDevice() async throws
}

struct LiveProfileAccountService: ProfileAccountServicing {
    func revokeSession() async throws {
        try await CominaviServiceClient.shared.revokeSession()
    }

    func deleteAccount() async throws {
        _ = try await CominaviServiceClient.shared.requestAccountDeletion()
        _ = try await AppData.finishAccountDeletionLocalCleanupIfNeeded()
    }

    func syncCirclemsFavorites(
        eventNumber: Int,
        accountID: String
    ) async throws -> CirclemsFavoriteSyncResult {
        try await CominaviServiceClient.shared.syncCirclemsFavorites(
            eventNumber: eventNumber,
            accountID: accountID
        )
    }

    func disablePushDevice() async throws {
        try await CominaviServiceClient.shared.disablePushDevice()
    }
}

/// Whether the system lets ComiNavi show notifications.
enum ProfileNotificationAuthorization: String, Equatable, Sendable {
    case notDetermined
    case denied
    case authorized
}

protocol ProfileNotificationAuthorizing: Sendable {
    func status() async -> ProfileNotificationAuthorization
    /// Shows the system prompt. Returns whether notifications are allowed.
    func request() async -> Bool
}

struct SystemNotificationAuthorization: ProfileNotificationAuthorizing {
    func status() async -> ProfileNotificationAuthorization {
        #if DEBUG
        if let forced = ScenarioLaunch.notificationAuthorization {
            return forced
        }
        #endif
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorized, .provisional, .ephemeral: return .authorized
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    func request() async -> Bool {
        #if DEBUG
        if let forced = ScenarioLaunch.notificationAuthorization {
            return forced == .authorized
        }
        #endif
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
        )
        return granted == true
    }
}

/// Whether the server confirmed this iPhone's push token in this launch.
/// While it did not, the app asks for the token again each time it comes
/// to the foreground.
@MainActor
enum PushTokenRegistration {
    static var isConfirmed = false

    nonisolated static func needsRetry(
        isConfirmed: Bool,
        authorizationStatus: UNAuthorizationStatus,
        deviceEnabled: Bool
    ) -> Bool {
        guard !isConfirmed, deviceEnabled else { return false }
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }
}

/// Whether this iPhone receives push notifications for the account. The
/// person turns it off in Notification Settings; the app then stops
/// registering for remote notifications until it is turned on again.
enum PushDevicePreference {
    private static var key: String {
        "cominavi.push.device-enabled.\(AppEnvironment.current.storageNamespace)"
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
