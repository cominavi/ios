@testable import ComiNavi
import XCTest

/// Choices one account makes on this iPhone stay with that account.
@MainActor
final class AccountDefaultsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "AccountDefaultsTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testASecondAccountStartsWithNothingDismissed() {
        let first = XCircleSearchMemory(publicUserID: "user-a", eventNumber: 104, defaults: defaults)
        first.setDismissedIDs([7, 9])
        first.setAddedFromSearchAt(Date(timeIntervalSince1970: 1_700_000_000))

        let second = XCircleSearchMemory(publicUserID: "user-b", eventNumber: 104, defaults: defaults)
        XCTAssertEqual(second.dismissedIDs, [])
        XCTAssertNil(second.addedFromSearchAt)

        // The same account reads its choices back after a relaunch.
        let relaunched = XCircleSearchMemory(publicUserID: "user-a", eventNumber: 104, defaults: defaults)
        XCTAssertEqual(relaunched.dismissedIDs, [7, 9])
        XCTAssertNotNil(relaunched.addedFromSearchAt)
    }

    func testWithoutAnAccountNothingIsKept() {
        let memory = XCircleSearchMemory(publicUserID: nil, eventNumber: 104, defaults: defaults)
        memory.setDismissedIDs([7])

        XCTAssertEqual(memory.dismissedIDs, [])
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.contains("x-search") })
    }

    func testDeletingAnAccountRemovesOnlyItsValues() {
        XCircleSearchMemory(publicUserID: "user-a", eventNumber: 104, defaults: defaults).setDismissedIDs([7])
        XCircleSearchMemory(publicUserID: "user-a", eventNumber: 108, defaults: defaults).setDismissedIDs([8])
        // An ID that starts with the deleted one is another account.
        XCircleSearchMemory(publicUserID: "user-ab", eventNumber: 104, defaults: defaults).setDismissedIDs([9])
        defaults.set(true, forKey: "cominavi.device-setting")

        AccountDefaults.removeAll(publicUserID: "user-a", defaults: defaults)

        XCTAssertEqual(XCircleSearchMemory(publicUserID: "user-a", eventNumber: 104, defaults: defaults).dismissedIDs, [])
        XCTAssertEqual(XCircleSearchMemory(publicUserID: "user-a", eventNumber: 108, defaults: defaults).dismissedIDs, [])
        XCTAssertEqual(XCircleSearchMemory(publicUserID: "user-ab", eventNumber: 104, defaults: defaults).dismissedIDs, [9])
        XCTAssertTrue(defaults.bool(forKey: "cominavi.device-setting"))
    }

    func testDontRemindMeIsTheAccountsChoice() {
        let attention = ProfileAttention(defaults: defaults)
        attention.dismissNotificationReminder(publicUserID: "user-a")

        XCTAssertTrue(attention.isNotificationReminderDismissed(publicUserID: "user-a"))
        XCTAssertFalse(attention.isNotificationReminderDismissed(publicUserID: "user-b"))

        AccountDefaults.removeAll(publicUserID: "user-a", defaults: defaults)
        XCTAssertFalse(attention.isNotificationReminderDismissed(publicUserID: "user-a"))
    }
}
