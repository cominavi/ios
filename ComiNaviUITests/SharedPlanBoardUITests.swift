import XCTest

/// The Plan screen in the summer-run scenario: each control in an item row
/// does only its own thing (design §5.3.1), and a friend's new row above
/// does not move what you are reading (§7.3).
final class SharedPlanBoardUITests: XCTestCase {
    /// smycke アクスタ: Yuki wants it and you are buying it.
    private let standRow = "item:19016572:edc9fec86a9b"
    /// いちごうららか, the first circle of Day 2.
    private let dayTwoCircle = "circle:19023725"

    override func setUpWithError() throws {
        continueAfterFailure = false
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    @MainActor
    func testEachRowControlDoesOnlyItsOwnAction() throws {
        let app = launchSummerRun()
        let row = app.buttons[standRow]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        let sheetButton = app.buttons["shared-plan-item-more"]

        // The tick records the purchase and opens nothing.
        let tick = app.buttons["\(standRow):tick"]
        XCTAssertEqual(tick.label, "Mark as Bought")
        tick.tap()
        XCTAssertTrue(wait(for: tick, label: "Mark as Not Bought"))
        XCTAssertFalse(sheetButton.exists)

        // Me Too adds you and opens nothing.
        let meToo = app.buttons["\(standRow):me-too"]
        XCTAssertTrue(meToo.waitForExistence(timeout: 5))
        meToo.tap()
        XCTAssertTrue(wait(for: meToo, toExist: false))
        XCTAssertFalse(sheetButton.exists)

        // The rest of the row opens the item.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        XCTAssertTrue(sheetButton.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAControlThatIsOffSaysWhyAndOpensNothing() throws {
        let app = launchSummerRun(scenario: "summer-run-no-lease")
        let tick = app.buttons["\(standRow):tick"]
        XCTAssertTrue(tick.waitForExistence(timeout: 60))

        // Editing is off on a device that has never connected: the tick
        // says why instead of letting the tap open the item.
        tick.tap()
        XCTAssertTrue(app.descendants(matching: .any)["shared-plan-toast"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shared-plan-item-more"].exists)
        XCTAssertEqual(tick.label, "Mark as Bought")
    }

    @MainActor
    func testAFriendsNewRowAboveDoesNotMoveWhatYouRead() throws {
        let app = launchSummerRun(arguments: ["-cominavi-scenario-peers", "step"])
        let board = app.descendants(matching: .any)["shared-plan-board"]
        XCTAssertTrue(app.buttons[standRow].waitForExistence(timeout: 60))

        // Drag, and hold before lifting, so the list does not coast.
        let anchor = app.descendants(matching: .any)[dayTwoCircle]
        var drags = 0
        while !(anchor.exists && anchor.isHittable), drags < 12 {
            let start = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            drags += 1
        }
        XCTAssertTrue(anchor.isHittable)
        let before = anchor.frame.minY

        // Yuki adds an item at smycke, the first circle of Day 1.
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("net.cominavi.scenario.step" as CFString),
            nil,
            nil,
            true
        )
        XCTAssertTrue(wait(for: app.buttons["lens:all"], value: "16 items"))

        XCTAssertEqual(anchor.frame.minY, before, accuracy: 1)
    }

    // MARK: Helpers

    @MainActor
    private func launchSummerRun(scenario: String = "summer-run", arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", scenario, "-cominavi-ui-testing-hide-debugger"] + arguments,
            initialTab: .plans
        )
        app.launch()
        return app
    }

    private func wait(for element: XCUIElement, toExist exists: Bool) -> Bool {
        wait(element, NSPredicate(format: "exists == %@", NSNumber(value: exists)))
    }

    private func wait(for element: XCUIElement, label: String) -> Bool {
        wait(element, NSPredicate(format: "label == %@", label))
    }

    private func wait(for element: XCUIElement, value: String) -> Bool {
        wait(element, NSPredicate(format: "value == %@", value))
    }

    private func wait(_ element: XCUIElement, _ predicate: NSPredicate) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: 15) == .completed
    }
}
