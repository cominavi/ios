import XCTest

/// Profile's destructive steps in the offline `team` scenario ask in the
/// app's own design, never with a system alert or confirmation dialog:
/// Remove Photo asks in place, Clear Results is undone, and Sign Out asks
/// in a small sheet that signs out where it was asked.
final class ProfileConfirmationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testRemovePhotoAsksInPlaceAndCancelKeepsThePhoto() throws {
        let app = launchTeam()
        openAccount(app)

        let changePhoto = app.buttons["profile-change-photo"]
        XCTAssertTrue(changePhoto.waitForExistence(timeout: 15))
        changePhoto.tap()
        let removePhoto = app.buttons["Remove Photo"]
        XCTAssertTrue(removePhoto.waitForExistence(timeout: 5))
        removePhoto.tap()

        // The question takes Change Photo's place; no dialog covers the page.
        let cancel = app.buttons["profile-remove-photo-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["profile-remove-photo-confirm"].exists)
        XCTAssertFalse(changePhoto.exists)
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertEqual(app.sheets.count, 0)

        cancel.tap()
        XCTAssertTrue(changePhoto.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile-remove-photo-confirm"].exists)
    }

    @MainActor
    func testClearResultsIsUndoneOnTheStartPage() throws {
        let app = launchTeam()
        let findCircles = app.buttons["profile-find-circles-from-x"]
        XCTAssertTrue(findCircles.waitForExistence(timeout: 30))
        findCircles.tap()

        // The next steps are on the page, not in a menu; Clear Results is
        // the last row.
        XCTAssertTrue(app.buttons["x-search-again"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["x-search-more"].exists)
        let clear = app.buttons["x-search-clear"]
        for _ in 0..<12 where !clear.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(clear.isHittable)
        clear.tap()

        // Cleared at once, with Undo instead of a question first.
        let undo = app.buttons["x-search-undo-clear"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertTrue(app.textFields["x-search-username"].exists)

        undo.tap()
        XCTAssertTrue(app.buttons["x-search-again"].waitForExistence(timeout: 10))
        XCTAssertFalse(undo.exists)
    }

    @MainActor
    func testSignOutAsksInASheetAndSignsOutThere() throws {
        let app = launchTeam()
        openAccount(app)

        let signOut = app.buttons["profile-sign-out"]
        for _ in 0..<6 where !signOut.isHittable {
            app.swipeUp()
        }
        signOut.tap()

        let confirm = app.buttons["profile-sign-out-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertEqual(app.alerts.count, 0)

        // Closing the sheet keeps the session.
        app.buttons["profile-sign-out-close"].tap()
        XCTAssertTrue(signOut.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists)

        signOut.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()

        // Signed out: the sheet and Account close onto the signed-out Profile.
        XCTAssertTrue(app.buttons["profile-sign-in"].waitForExistence(timeout: 20))
        // The sheet may still be sliding away as the signed-out row appears.
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func launchTeam() -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()
        return app
    }

    @MainActor
    private func openAccount(_ app: XCUIApplication) {
        let account = app.buttons["profile-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()
    }
}
