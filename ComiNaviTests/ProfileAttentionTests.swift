@testable import ComiNavi
import XCTest

final class ProfileAttentionTests: XCTestCase {
    func testNothingNeedsAttentionByDefault() {
        XCTAssertEqual(AttentionRules.items(AttentionInputs()), [])
    }

    func testItemsAppearInTheOrderOfThePage() {
        var inputs = AttentionInputs()
        inputs.unsentProfileSubjects = [.name, .photo]
        inputs.rejectedFavoriteChangeCount = 3
        inputs.circlemsNeedsSignIn = true
        inputs.notificationAuthorization = .denied
        inputs.isInActivePlan = true

        XCTAssertEqual(AttentionRules.items(inputs), [
            .profileChange(.name, needsSignIn: false),
            .profileChange(.photo, needsSignIn: false),
            .favoriteChanges(count: 3),
            .circlemsSignIn,
            .notificationsOff(isOffInSettings: true),
        ])
    }

    func testNotificationsMatterOnlyInAPlanAndUntilDismissed() {
        var inputs = AttentionInputs()
        inputs.notificationAuthorization = .notDetermined
        XCTAssertEqual(AttentionRules.items(inputs), [], "not in a plan")

        inputs.isInActivePlan = true
        XCTAssertEqual(AttentionRules.items(inputs), [.notificationsOff(isOffInSettings: false)])

        inputs.notificationReminderDismissed = true
        XCTAssertEqual(AttentionRules.items(inputs), [])

        // Allowed by the system: switching this iPhone off in Notification
        // Settings is a choice, not listed, so the root's row and the tab's
        // badge, which both count these items, agree.
        inputs.notificationReminderDismissed = false
        inputs.notificationAuthorization = .authorized
        XCTAssertEqual(AttentionRules.items(inputs), [], "allowed")
    }

    func testCircleListShowsThreeNamesThenTheRest() {
        XCTAssertNil(AttentionRules.circleList([]))
        XCTAssertEqual(AttentionRules.circleList(["A", "B"]), "A\nB")
        let list = AttentionRules.circleList(["A", "B", "C", "D", "E"])
        XCTAssertEqual(list?.split(separator: "\n").prefix(3), ["A", "B", "C"])
        XCTAssertEqual(list?.split(separator: "\n").count, 4)
    }

    func testImageLimitSplitsInFixedProportionsAndReadsOldLimits() {
        for limit in ImageStorageLimit.allCases {
            let parts = limit.categoryLimits
            XCTAssertEqual(parts.values.reduce(0) { $0 + $1.rawValue }, limit.rawValue)
            XCTAssertEqual(parts[.shinagaki]?.rawValue, limit.rawValue / 2)
        }
        // The earlier per-cache defaults, 512 + 256 + 128 MB, read as 1 GB.
        XCTAssertEqual(
            ImageStorageLimit.closest(to: [
                .shinagaki: .megabytes512,
                .circleArtwork: .megabytes256,
                .profileImages: .megabytes128,
            ]),
            .gigabyte1
        )
    }
}
