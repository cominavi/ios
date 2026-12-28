import XCTest

/// The Plan screen in the summer-run scenario: each control in an item row
/// does only its own thing (design §5.3.1), a friend's new row above
/// does not move what you are reading (§7.3), and each Decide answer
/// shows its toast (§5.7).
final class SharedPlanBoardUITests: XCTestCase {
    /// smycke アクスタ: Yuki wants it and you are buying it.
    private let standRow = "item:19016572:edc9fec86a9b"
    /// ケンソウオガワ 新刊: Hina is buying both of Yuki's copies.
    private let hinasRow = "item:19002261:26b94bb866be"
    /// いちごうららか, the first circle of Day 2.
    private let dayTwoCircle = "circle:19023725"
    /// smycke, the first circle of Day 1.
    private let firstCircle = "circle:19016572"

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
    func testChangingBuyerCommitsWithoutConfirmationAndOffersUndo() throws {
        let app = launchSummerRun()
        let row = app.buttons[standRow]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let mine = app.buttons["Buying quantity for You"]
        XCTAssertTrue(wait(for: mine, value: "1"))
        let change = app.buttons["Change Buyer"]
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        let ren = app.buttons["Ren"]
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        let undo = app.buttons["shared-plan-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(wait(for: mine, value: "0"))
        undo.tap()
        XCTAssertTrue(wait(for: mine, value: "1"))
    }

    @MainActor
    func testTickingWhatAFriendIsBuyingAsksOnceAndRecordsTheCount() throws {
        let app = launchSummerRun()
        XCTAssertTrue(app.buttons[standRow].waitForExistence(timeout: 60))
        let tick = app.buttons["\(hinasRow):tick"]
        scroll(app, until: tick)

        // One alert: the confirmation and how many, together.
        tick.tap()
        let all = app.alerts.buttons["All 2"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(wait(for: tick, label: "Mark as Not Bought"))

        app.buttons["shared-plan-undo"].tap()
        XCTAssertTrue(wait(for: tick, label: "Mark as Bought"))
    }

    @MainActor
    func testRejectedChangeCanBeRetriedFromTheItem() throws {
        let app = launchSummerRun(scenario: "summer-run-unsent")
        let row = app.buttons[standRow]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        XCTAssertTrue(app.images["exclamationmark.icloud"].waitForExistence(timeout: 15))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let details = app.buttons["shared-plan-recovery-details"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        app.buttons["Retry Sharing"].tap()
        XCTAssertTrue(wait(for: details, toExist: false))
        let soldOut = app.buttons["shared-plan-item-sold-out"]
        XCTAssertTrue(wait(soldOut, NSPredicate(format: "exists == true AND enabled == true")))
    }

    @MainActor
    func testAControlThatIsOffSaysWhyAndOpensNothing() throws {
        let app = launchSummerRun(scenario: "summer-run-no-lease")
        let tick = app.buttons["\(standRow):tick"]
        XCTAssertTrue(tick.waitForExistence(timeout: 60))
        // The notice that says editing is off arrives with the board on a
        // cold launch and moves the rows down; tap once it is there.
        let notice = app.cells.matching(NSPredicate(format: "label == %@", "Connect once to start editing")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15))

        // Editing is off on a device that has never connected: the tick
        // says why instead of letting the tap open the item.
        tick.tap()
        XCTAssertTrue(app.descendants(matching: .any)["shared-plan-toast"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shared-plan-item-more"].exists)
        XCTAssertEqual(tick.label, "Mark as Bought")
    }

    @MainActor
    func testDecideToastsShowOverTheSheetAndThenThePlan() throws {
        let app = launchSummerRun()
        XCTAssertTrue(app.buttons[standRow].waitForExistence(timeout: 60))
        let notice = app.cells.matching(NSPredicate(format: "label == %@", "2 items need your choice")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        notice.tap()

        // An answer's toast shows over the sheet, above the question
        // still open.
        let next = app.buttons["decide-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let ren = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ren,")).firstMatch
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        let toast = app.descendants(matching: .any)["shared-plan-toast"]
        XCTAssertTrue(toast.staticTexts["Ren buys 色紙"].waitForExistence(timeout: 5))
        let countBoth = app.buttons["decide-choice-count-both"]
        XCTAssertTrue(countBoth.waitForExistence(timeout: 5))

        // Decide Later closes the sheet; the toast goes on over the Plan.
        app.buttons["decide-later"].tap()
        XCTAssertTrue(wait(for: app.buttons["decide-later"], toExist: false))
        XCTAssertTrue(toast.staticTexts["Ren buys 色紙"].exists)
        XCTAssertTrue(wait(for: toast, toExist: false))

        // Count Both has no Undo, so it shows no toast.
        let remaining = app.cells.matching(NSPredicate(format: "label == %@", "1 item needs your choice")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        remaining.tap()
        XCTAssertTrue(countBoth.waitForExistence(timeout: 5))
        countBoth.tap()
        XCTAssertTrue(wait(for: app.buttons["decide-later"], toExist: false))
        XCTAssertFalse(toast.exists)
    }

    @MainActor
    func testAFriendsNewRowAboveDoesNotMoveWhatYouRead() throws {
        let app = launchSummerRun(arguments: ["-cominavi-scenario-peers", "step"])
        XCTAssertTrue(app.buttons[standRow].waitForExistence(timeout: 60))

        let anchor = app.descendants(matching: .any)[dayTwoCircle]
        scroll(app, until: anchor)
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

    @MainActor
    func testTheCircleHeaderOpensTheCirclePage() throws {
        let app = launchSummerRun()
        let circleRow = app.buttons[firstCircle]
        XCTAssertTrue(circleRow.waitForExistence(timeout: 60))
        circleRow.tap()

        // The header is the way to the circle's own page: one tap, no menu
        // to find first (§5.4). It is the whole cell, chevron included, so
        // XCUITest sees a cell rather than a button.
        let header = app.cells["shared-plan-circle-page"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(header.label.hasPrefix("smycke"), header.label)
        header.tap()

        // It is pushed, with no plan control on it (§5.10), and Back
        // returns to the Circle screen.
        let page = app.descendants(matching: .any)["circle-detail-screen"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["circle-favorite-action"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["circle-shared-plan-action"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertFalse(page.exists)
    }

    @MainActor
    func testACircleRowsMenuOpensTheCirclePage() throws {
        let app = launchSummerRun()
        let circleRow = app.buttons[firstCircle]
        XCTAssertTrue(circleRow.waitForExistence(timeout: 60))

        circleRow.press(forDuration: 1.0)
        let menuItem = app.buttons["Circle Page"]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Show on Map"].exists)
        menuItem.tap()

        let page = app.descendants(matching: .any)["circle-detail-screen"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(circleRow.waitForExistence(timeout: 5))
        XCTAssertFalse(page.exists)
    }

    @MainActor
    func testRemovingACircleWithPurchasesWarnsAndStillAllowsRemoval() throws {
        let app = launchSummerRun()
        let row = app.buttons[firstCircle]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.tap()
        let more = app.buttons["shared-plan-circle-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let remove = app.buttons["shared-plan-circle-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(remove.isEnabled)
        remove.tap()
        let warning = app.staticTexts["Its items and recorded purchases leave the list for everyone."]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        app.buttons["shared-plan-circle-confirm-removal"].firstMatch.tap()
        XCTAssertTrue(wait(for: more, toExist: false))
        XCTAssertTrue(app.buttons["lens:all"].waitForExistence(timeout: 5))
        XCTAssertTrue(wait(for: row, toExist: false))
    }

    @MainActor
    func testTeammateWantAndPurchaseCountsCommitWithoutAlertsAndCanBeUndone() throws {
        let app = launchSummerRun()
        let row = app.buttons[standRow]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let wanted = app.steppers.matching(NSPredicate(format: "identifier BEGINSWITH 'shared-plan-wanted-'")).firstMatch
        let bought = app.steppers.matching(NSPredicate(format: "identifier BEGINSWITH 'shared-plan-bought-'")).firstMatch
        XCTAssertTrue(wanted.waitForExistence(timeout: 5))
        wanted.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertTrue(wait(for: wanted, value: "2"))
        bought.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertTrue(wait(for: bought, value: "1"))
        let remove = app.buttons["Remove Yuki's Want"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(wait(for: remove, toExist: false))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["shared-plan-undo"].tap()
        XCTAssertTrue(wait(for: wanted, value: "2"))
        XCTAssertTrue(wait(for: bought, value: "1"))
    }

    @MainActor
    func testAddForSomeoneAndEditSharedNameWithoutMyOwnWant() throws {
        let app = launchSummerRun()
        let row = app.buttons[standRow]
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let add = app.buttons["shared-plan-add-for-someone"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let ren = app.buttons["Ren"].firstMatch
        XCTAssertTrue(ren.waitForExistence(timeout: 5))
        ren.tap()
        XCTAssertTrue(app.buttons["Remove Ren's Want"].waitForExistence(timeout: 5))
        app.buttons["shared-plan-item-more"].tap()
        app.buttons["shared-plan-edit-item"].tap()
        let name = app.textFields["shared-plan-edit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" ABC")
        app.buttons["Save"].tap()
        let renamed = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'ABC'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Remove Yuki's Want"].exists)
        XCTAssertTrue(app.buttons["Remove Ren's Want"].exists)
        app.buttons["shared-plan-undo"].tap()
        XCTAssertTrue(wait(for: renamed, toExist: false))
        XCTAssertTrue(app.buttons["Remove Ren's Want"].exists)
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

    /// Drags the plan up until the element can be tapped. Each drag holds
    /// before lifting, so the list does not coast past it.
    @MainActor
    private func scroll(_ app: XCUIApplication, until element: XCUIElement) {
        let board = app.descendants(matching: .any)["shared-plan-board"]
        var drags = 0
        while !(element.exists && element.isHittable), drags < 12 {
            let start = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            drags += 1
        }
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
