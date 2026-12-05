import XCTest

/// The Circle.ms page in the offline `team` scenario: its status card says
/// in one headline whether copying works, and offers the action that fixes
/// it.
final class CirclemsPageUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTurningCopyingOnCopiesAndSaysWhatWasCopied() throws {
        let app = launch()
        let status = app.descendants(matching: .any)["profile-circlems-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("Copying is off"), status.label)

        let toggle = app.descendants(matching: .any)["profile-circlems-copy-toggle"]
        let copyNow = app.buttons["profile-circlems-copy-now"]
        let toggleFrame = toggle.frame
        let copyNowFrame = copyNow.frame
        // The switch is at the trailing end of the row; its label is not.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()

        wait(for: [labelContains("3 added, 1 updated", status)], timeout: 15)
        // The status card keeps one height, so nothing moved under the
        // finger (profile-v2 decision 55).
        XCTAssertTrue(status.label.contains("Copying is on"), status.label)
        XCTAssertEqual(toggle.frame, toggleFrame)
        XCTAssertEqual(copyNow.frame, copyNowFrame)
    }

    @MainActor
    func testCirclemsAskingForSignInLeavesSignInAgainAsTheOnlyAction() throws {
        let app = launch(["-cominavi-scenario-circlems", "sign-in"])
        let copyNow = app.buttons["profile-circlems-copy-now"]
        XCTAssertTrue(copyNow.waitForExistence(timeout: 10))
        let copyNowFrame = copyNow.frame
        copyNow.tap()

        let status = app.descendants(matching: .any)["profile-circlems-status"]
        wait(for: [labelContains("Sign in to Circle.ms again", status)], timeout: 15)
        // Sign In Again takes Copy Now's place.
        XCTAssertEqual(app.buttons["profile-circlems-sign-in-again"].frame, copyNowFrame)
        XCTAssertFalse(copyNow.exists)
    }

    @MainActor
    func testARefusedConnectionOffersSignInUnderCopyNow() throws {
        let app = launch(["-cominavi-scenario-circlems", "refused"])
        let copyNow = app.buttons["profile-circlems-copy-now"]
        XCTAssertTrue(copyNow.waitForExistence(timeout: 10))
        let copyNowFrame = copyNow.frame
        copyNow.tap()

        let status = app.descendants(matching: .any)["profile-circlems-status"]
        wait(for: [labelContains("Couldn't connect to Circle.ms", status)], timeout: 15)
        let signIn = app.buttons["profile-circlems-sign-in-again"]
        XCTAssertTrue(signIn.exists)
        XCTAssertEqual(copyNow.frame, copyNowFrame)
        XCTAssertGreaterThan(signIn.frame.minY, copyNowFrame.maxY)
    }

    @MainActor
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"] + arguments,
            initialTab: .profile
        )
        app.launch()
        let row = app.buttons["profile-circlems"]
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        // The row is off until the catalog has opened.
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: row)], timeout: 60)
        row.tap()
        return app
    }

    private func labelContains(_ text: String, _ element: XCUIElement) -> XCTestExpectation {
        expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
    }
}
