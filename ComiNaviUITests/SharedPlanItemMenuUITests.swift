import XCTest

final class SharedPlanItemMenuUITests: XCTestCase {
    @MainActor
    private func launchTeamMenu() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.cominavi([
            "-cominavi-scenario", "team",
            "-cominavi-scenario-enrichment", "YES",
            "-cominavi-ui-testing-open-circle", "9721",
        ], initialTab: .explore)
        app.launch()
        return app
    }

    @MainActor
    func testSelectToCustomizeAndQuickAddOnlyOnce() throws {
        let app = launchTeamMenu()
        let open = app.buttons["circle-plan-add-item"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 60))
        open.tap()

        let book = app.buttons.matching(identifier: "shared-plan-menu-item").firstMatch
        let plus = app.buttons.matching(identifier: "shared-plan-menu-add").firstMatch
        let confirm = app.buttons["shared-plan-add-item-confirm"]
        XCTAssertTrue(book.waitForExistence(timeout: 15))
        XCTAssertTrue(book.label.contains("500"))
        XCTAssertTrue(book.label.contains("New"))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(confirm.isEnabled)

        // Selecting a row fills both fields but leaves the want uncommitted.
        let selectedName = try XCTUnwrap(plus.value as? String)
        XCTAssertFalse(selectedName.isEmpty)
        XCTAssertTrue(book.label.contains(selectedName))
        book.tap()
        let name = app.textFields["shared-plan-add-item-name"]
        let price = app.textFields["shared-plan-add-item-price"]
        XCTAssertEqual(name.value as? String, selectedName)
        XCTAssertEqual(price.value as? String, "500")
        XCTAssertTrue(confirm.isEnabled)
        app.buttons["shared-plan-add-item-cancel"].tap()

        // Quick add needs no form input. Reopening reflects the stored want.
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertEqual(plus.label, "Add")
        XCTAssertTrue(plus.isEnabled)
        plus.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertTrue(plus.wait(for: \.label, toEqual: "In Plan", timeout: 5))
        XCTAssertFalse(plus.isEnabled)
    }

    @MainActor
    func testQuickAddUsesTheSelectedRequesterAndReopensForYou() throws {
        let app = launchTeamMenu()
        let open = app.buttons["circle-plan-add-item"].firstMatch
        let plus = app.buttons.matching(identifier: "shared-plan-menu-add").firstMatch
        let picker = app.buttons["shared-plan-requester"]
        let ren = app.buttons["Ren"].firstMatch

        XCTAssertTrue(open.waitForExistence(timeout: 60))
        open.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 15))
        XCTAssertTrue(picker.label.contains("You"))
        picker.tap()
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        XCTAssertTrue(picker.label.contains("Ren"))
        plus.tap()
        XCTAssertTrue(plus.waitForNonExistence(timeout: 10))

        // A want added for Ren is still available to me, and already in the plan for Ren.
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 15))
        XCTAssertTrue(picker.label.contains("You"))
        XCTAssertTrue(plus.isEnabled)
        XCTAssertTrue(plus.wait(for: \.label, toEqual: "Me Too", timeout: 5))
        picker.tap()
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        XCTAssertTrue(plus.wait(for: \.label, toEqual: "In Plan", timeout: 5))
        XCTAssertFalse(plus.isEnabled)
    }
}
