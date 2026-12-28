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
        // Circle detail lays out the plan section while the item list loads.
        let parsed = app.buttons["shinagaki-plan-182000000000000001-0"]
        XCTAssertTrue(parsed.waitForExistence(timeout: 60))
        return app
    }

    @MainActor
    private func openAddItem(in app: XCUIApplication) {
        let open = app.buttons["circle-plan-add-item"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        // The newly added row can push Add an Item behind the tab bar.
        if !open.isHittable && open.frame.midY > app.frame.midY {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["shared-plan-add-item-confirm"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testSelectToCustomizeAndQuickAddOnlyOnce() throws {
        let app = launchTeamMenu()
        openAddItem(in: app)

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
        openAddItem(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertEqual(plus.label, "Add")
        XCTAssertTrue(plus.isEnabled)
        plus.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        openAddItem(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertTrue(plus.wait(for: \.label, toEqual: "In Plan", timeout: 5))
        XCTAssertFalse(plus.isEnabled)
    }

    @MainActor
    func testQuickAddUsesTheSelectedRequesterAndReopensForYou() throws {
        let app = launchTeamMenu()
        let plus = app.buttons.matching(identifier: "shared-plan-menu-add").firstMatch
        let picker = app.buttons["shared-plan-requester"]
        let ren = app.buttons["Ren"].firstMatch

        openAddItem(in: app)
        XCTAssertTrue(plus.waitForExistence(timeout: 15))
        XCTAssertTrue(picker.label.contains("You"))
        picker.tap()
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        XCTAssertTrue(picker.label.contains("Ren"))
        plus.tap()
        XCTAssertTrue(plus.waitForNonExistence(timeout: 10))

        // A want added for Ren is still available to me, and already in the plan for Ren.
        openAddItem(in: app)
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
