@testable import ComiNavi
import XCTest

@MainActor
final class NotificationSettingsModelTests: XCTestCase {
    private struct FixedAuthorization: ProfileNotificationAuthorizing {
        let value: ProfileNotificationAuthorization
        func status() async -> ProfileNotificationAuthorization { value }
        func request() async -> Bool { value == .authorized }
    }

    func testALaunchStartsFromTheLastAnswerUntilTheSystemAnswers() async throws {
        let suite = "NotificationSettingsModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // The first launch on this iPhone has nothing to show until it asks.
        let first = NotificationSettingsModel(
            authorizer: FixedAuthorization(value: .denied),
            service: { LiveProfileAccountService() },
            defaults: defaults
        )
        XCTAssertNil(first.authorization)
        await first.refresh()

        // The next launch shows that answer at once, then the new one.
        let next = NotificationSettingsModel(
            authorizer: FixedAuthorization(value: .authorized),
            service: { LiveProfileAccountService() },
            defaults: defaults
        )
        XCTAssertEqual(next.authorization, .denied)
        await next.refresh()
        XCTAssertEqual(next.authorization, .authorized)
    }
}
