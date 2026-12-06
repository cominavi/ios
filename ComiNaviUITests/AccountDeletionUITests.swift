import XCTest

/// Delete Account in the offline `team` scenario, where Mika owns plans
/// that friends are in: the sheet names them, a tap on the delete control
/// deletes nothing, and holding it until it fills deletes the account.
final class AccountDeletionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testATapDeletesNothingAndHoldingDeletesTheAccount() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()

        let account = app.buttons["profile-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()

        let deleteAccount = app.buttons["profile-delete-account"]
        for _ in 0..<6 where !deleteAccount.isHittable {
            app.swipeUp()
        }
        deleteAccount.tap()

        // The plans that end for friends are named before anything can be
        // deleted.
        let endingPlans = app.otherElements["profile-delete-plans-ending"]
        XCTAssertTrue(endingPlans.waitForExistence(timeout: 15))
        let dayOneWest = endingPlans.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Day 1 West"))
        XCTAssertTrue(dayOneWest.firstMatch.exists, "the plan that ends for five friends is named")

        let confirm = app.buttons["profile-delete-account-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(confirm.isEnabled)

        // A tap is not a decision: nothing opens over the sheet, the account
        // stays, and the sheet says to hold.
        confirm.tap()
        XCTAssertTrue(app.staticTexts["profile-delete-account-hold-hint"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertTrue(confirm.exists)

        confirm.press(forDuration: 2.5)

        // Deleted: the sheet and Account close onto the signed-out Profile.
        XCTAssertTrue(app.buttons["profile-sign-in"].waitForExistence(timeout: 15))
        XCTAssertFalse(confirm.exists)
    }

    /// Closing is deciding not to delete, so the round "x" sits where a task
    /// sheet's Cancel sits, at the leading edge, and leaves the account as
    /// it was (profile-v2 decision 80).
    @MainActor
    func testTheRoundCloseAtTheLeadingEdgeLeavesTheAccount() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()

        let account = app.buttons["profile-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()

        let deleteAccount = app.buttons["profile-delete-account"]
        for _ in 0..<6 where !deleteAccount.isHittable {
            app.swipeUp()
        }
        deleteAccount.tap()

        let close = app.buttons["profile-delete-account-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertEqual(close.label, "Close")
        XCTAssertEqual(close.frame.width, close.frame.height, accuracy: 1, "round, not a pill")
        XCTAssertLessThan(close.frame.midX, app.frame.midX, "at the leading edge")

        close.tap()

        XCTAssertTrue(deleteAccount.waitForExistence(timeout: 10))
        XCTAssertFalse(close.exists)
        XCTAssertFalse(app.buttons["profile-sign-in"].exists)
    }
}
