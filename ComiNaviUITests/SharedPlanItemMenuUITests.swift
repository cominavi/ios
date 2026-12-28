import XCTest

final class SharedPlanItemMenuUITests: XCTestCase {
    @MainActor
    func testSelectToCustomizeAndQuickAddOnlyOnce() throws {
        continueAfterFailure = false
        let app = XCUIApplication.cominavi([
            "-cominavi-scenario", "team",
            "-cominavi-scenario-enrichment", "YES",
            "-cominavi-ui-testing-open-circle", "9721",
        ], initialTab: .explore)
        app.launch()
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
        XCTAssertEqual(plus.label, "In Plan")
        XCTAssertFalse(plus.isEnabled)
    }
}
