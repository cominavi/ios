import XCTest

final class CircleMenuItemUITests: XCTestCase {
    @MainActor
    private func launch(_ scenario: String) -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let fixture = BaselineCircleStates.circle(scenario, 9721, enrichment: true)
        let app = XCUIApplication.cominavi(fixture.arguments + ["-cominavi-ui-testing-hide-debugger"], initialTab: fixture.tab)
        app.launch()
        let button = app.buttons["shinagaki-plan-182000000000000001-0"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        show(button, in: app)
        return (app, button)
    }

    @MainActor
    private func show(_ button: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 12 {
            if button.isHittable, button.frame.midY < app.frame.height * 0.7 { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(button.isHittable)
    }

    @MainActor
    func testSignedOutOpensSignIn() {
        let (app, button) = launch("signed-out")
        button.tap()
        XCTAssertTrue(app.buttons["sign-in-sheet-close"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testNewPlanNamesTheTappedItem() throws {
        let (app, button) = launch("signed-in")
        let name = try XCTUnwrap(button.value as? String)
        XCTAssertFalse(name.isEmpty)
        button.tap()
        XCTAssertTrue(app.textFields["shared-plan-new-plan-name"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Creating this plan also adds \(name)."].exists)
    }

    @MainActor
    func testLongPressOffersBothActivePlans() {
        let (app, button) = launch("team")
        button.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Add to Day 1 West"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Add to Day 2 Sweets"].exists)
    }

    @MainActor
    func testAddUndoAndOpenMyItem() {
        let (app, button) = launch("team")
        XCTAssertEqual(button.label, "Add to Plan")
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        button.tap()
        let undo = app.buttons["shared-plan-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        undo.tap()
        XCTAssertTrue(button.wait(for: \.label, toEqual: "Add to Plan", timeout: 10))
        show(button, in: app)
        button.tap()
        XCTAssertTrue(button.wait(for: \.label, toEqual: "In Plan", timeout: 10))
        show(button, in: app)
        button.tap()
        XCTAssertTrue(app.buttons["shared-plan-item-more"].waitForExistence(timeout: 10))
    }
}
