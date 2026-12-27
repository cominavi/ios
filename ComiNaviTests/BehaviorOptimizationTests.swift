import Foundation
import XCTest
@testable import ComiNavi

final class BehaviorOptimizationTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "BehaviorOptimizationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - CirclemsBrowserSessionPreference

    func testCirclemsBrowserSessionDefaultsToNonEphemeral() {
        let preference = CirclemsBrowserSessionPreference(defaults: defaults)
        XCTAssertFalse(preference.prefersEphemeralSession)
    }

    func testCirclemsBrowserSessionBecomesEphemeralAfterSignOutAndResetsAfterSignIn() {
        let preference = CirclemsBrowserSessionPreference(defaults: defaults)

        preference.markSignedOut()
        XCTAssertTrue(preference.prefersEphemeralSession)

        preference.recordCompletedAuthentication()
        XCTAssertFalse(preference.prefersEphemeralSession)
    }

    func testCirclemsBrowserSessionBecomesEphemeralAfterAuthorizationFailure() {
        let preference = CirclemsBrowserSessionPreference(defaults: defaults)

        preference.markAuthorizationFailed()
        XCTAssertTrue(preference.prefersEphemeralSession)

        preference.recordCompletedAuthentication()
        XCTAssertFalse(preference.prefersEphemeralSession)
    }

    func testCirclemsAuthorizationFailedMessageExplainsGoldAccess() {
        let message = CirclemsAuthorizationFlowError.authorizationFailed.errorDescription ?? ""
        XCTAssertFalse(message.isEmpty)
        XCTAssertTrue(message.localizedCaseInsensitiveContains("Gold"))
    }

    // MARK: - AppTrackIdentityCoordinator

    func testColdAnonymousLaunchDoesNotResetPostHog() {
        let coordinator = AppTrackIdentityCoordinator(defaults: defaults)
        var sentryUsers: [String?] = []
        var identified: [String] = []
        var resetCount = 0

        coordinator.sync(
            publicUserID: nil,
            legacyUserID: nil,
            onSentryUser: { sentryUsers.append($0) },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )

        XCTAssertEqual(sentryUsers, [nil])
        XCTAssertTrue(identified.isEmpty)
        XCTAssertEqual(resetCount, 0)
        XCTAssertFalse(defaults.bool(forKey: AppTrackIdentityCoordinator.hasIdentifiedSessionKey))
    }

    func testIdentifyDeduplicatesAndSignOutResetsExactlyOnce() {
        let coordinator = AppTrackIdentityCoordinator(defaults: defaults)
        var sentryUsers: [String?] = []
        var identified: [String] = []
        var resetCount = 0

        coordinator.sync(
            publicUserID: "usr_abc123",
            legacyUserID: "999",
            onSentryUser: { sentryUsers.append($0) },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )
        coordinator.sync(
            publicUserID: "usr_abc123",
            legacyUserID: nil,
            onSentryUser: { sentryUsers.append($0) },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )
        coordinator.sync(
            publicUserID: "   ",
            legacyUserID: nil,
            onSentryUser: { sentryUsers.append($0) },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )
        coordinator.sync(
            publicUserID: nil,
            legacyUserID: nil,
            onSentryUser: { sentryUsers.append($0) },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )

        XCTAssertEqual(sentryUsers, ["usr_abc123", "usr_abc123", nil, nil])
        XCTAssertEqual(identified, ["usr_abc123"])
        XCTAssertEqual(resetCount, 1)
    }

    func testAccountSwitchResetsBeforeIdentifyingNewUser() {
        let coordinator = AppTrackIdentityCoordinator(defaults: defaults)
        var identified: [String] = []
        var resetCount = 0

        coordinator.sync(
            publicUserID: "usr_one",
            legacyUserID: nil,
            onSentryUser: { _ in },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )
        coordinator.sync(
            publicUserID: "usr_two",
            legacyUserID: nil,
            onSentryUser: { _ in },
            onPostHogIdentify: { identified.append($0) },
            onPostHogReset: { resetCount += 1 }
        )

        XCTAssertEqual(identified, ["usr_one", "usr_two"])
        XCTAssertEqual(resetCount, 1)
    }

    // MARK: - ExploreArtworkLightboxController

    @MainActor
    func testLightboxControllerReturnsNoContextWhenIdleOrWithoutDataSource() {
        let controller = ExploreArtworkLightboxController()
        XCTAssertNil(controller.presentedCircle)
        XCTAssertNil(controller.circleContext(dataSource: nil, onOpenCircle: { _ in }))

        controller.presentation = nil
        XCTAssertNil(controller.presentedCircle)
    }
}
