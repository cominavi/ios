import XCTest

/// Account's Name field driven with the keyboard, in the offline `team`
/// scenario: SwiftUI ends editing on Return, which a unit test of the name
/// rules cannot show.
final class ProfileNameUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testReturnKeepsANameThatIsTooLong() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()

        let account = app.buttons["profile-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()

        let field = app.textFields["profile-name-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        // The field holds "Mika"; 80 more characters go past the limit.
        field.typeText(String(repeating: "a", count: 80))
        field.typeText("\n")

        // Return did nothing: the field still has the keyboard, so typing
        // goes on, and none of the text was thrown away.
        field.typeText("b")
        let value = try XCTUnwrap(field.value as? String)
        XCTAssertEqual(value.count, 4 + 80 + 1)
        XCTAssertTrue(value.contains("Mika"))
        XCTAssertTrue(value.contains("b"))
    }

    /// Back with the keyboard up is how most people stop editing; the name
    /// must save without Return.
    @MainActor
    func testBackSavesTheName() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()

        let account = app.buttons["profile-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()

        let field = app.textFields["profile-name-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("ko")
        // Where the cursor landed decides where "ko" went, so the test
        // reads the name back instead of assuming it.
        let typed = try XCTUnwrap(field.value as? String)
        XCTAssertNotEqual(typed, "Mika")

        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(account.waitForExistence(timeout: 10))
        let saved = expectation(
            for: NSPredicate(format: "label CONTAINS %@", typed),
            evaluatedWith: account
        )
        wait(for: [saved], timeout: 10)
    }
}
