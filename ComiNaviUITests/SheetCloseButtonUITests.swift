import XCTest

/// A sheet that only shows something, or whose choices apply as they are
/// made, closes with the system's round close button ("x"), not a "Done"
/// text pill or a custom "x" in a capsule (docs/design-system.md, Sheet
/// toolbars). The owner saw the pill on the map's circle sheet on an iPhone.
final class SheetCloseButtonUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    @MainActor
    func testDayAndComiketSheetClosesWithTheCloseButton() throws {
        let app = launchExplore()

        let banner = app.buttons["global-event-day-toolbar-button"]
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        banner.tap()

        assertClosesWithCloseButton(
            app,
            sheet: "catalog-event-day-sheet",
            closeButton: "catalog-settings-close"
        )
    }

    @MainActor
    func testExploreFilterSheetClosesWithTheCloseButton() throws {
        let app = launchExplore()

        let filters = app.buttons["explore-filter-button"]
        XCTAssertTrue(filters.waitForExistence(timeout: 60))
        filters.tap()

        assertClosesWithCloseButton(
            app,
            sheet: "explore-filter-sheet",
            closeButton: "explore-filter-close"
        )
    }

    @MainActor
    func testCircleDataSourcesSheetClosesWithTheCloseButton() throws {
        let app = launchExplore()

        let circle = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-gallery-circle-")
        ).firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 60))
        circle.tap()

        let dataSources = app.buttons["circle-data-sources-button"]
        XCTAssertTrue(app.descendants(matching: .any)["circle-detail-screen"].waitForExistence(timeout: 10))
        var swipes = 0
        while !(dataSources.exists && dataSources.isHittable), swipes < 15 {
            app.swipeUp()
            swipes += 1
        }
        dataSources.tap()

        assertClosesWithCloseButton(
            app,
            sheet: "circle-data-sources-sheet",
            closeButton: "circle-data-sources-close"
        )
    }

    /// The sheet the owner saw a pill on: tapping a circle on the map.
    @MainActor
    func testMapCircleSheetClosesWithTheCloseButton() throws {
        let app = launch(tab: .map)

        let search = app.buttons["map-search-button"]
        // The first launch after an install builds the map index.
        XCTAssertTrue(search.waitForExistence(timeout: 180))
        search.tap()
        let field = app.textFields["map-search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("A01")

        let result = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "map-search-result-")
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        result.tap()

        assertClosesWithCloseButton(
            app,
            sheet: "map-circle-sheet",
            closeButton: "map-circle-sheet-close"
        )
    }

    @MainActor
    func testSignInSheetFromProfileClosesWithTheCloseButton() throws {
        let app = launch(tab: .profile)

        let signIn = app.buttons["profile-sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.tap()

        assertClosesWithCloseButton(app, sheet: "sign-in-logo", closeButton: "sign-in-sheet-close")
    }

    @MainActor
    func testSignInSheetFromACirclePageClosesWithTheCloseButton() throws {
        let app = launchExplore()

        let circle = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-gallery-circle-")
        ).firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 60))
        circle.tap()

        let planWithFriends = app.buttons["circle-shared-plan-action"]
        XCTAssertTrue(planWithFriends.waitForExistence(timeout: 10))
        planWithFriends.tap()

        assertClosesWithCloseButton(app, sheet: "sign-in-logo", closeButton: "sign-in-sheet-close")
    }

    /// A Shared Plans circle → More → Circle Page: the "x" is at the top
    /// trailing edge, the same side as the Data sources sheet it opens.
    @MainActor
    func testSharedPlanCirclePageClosesWithTheCloseButtonAtTheTrailingEdge() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "summer-run", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .plans
        )
        app.launch()

        // smycke, Day 1 West. Not the first "circle:" match: the board's
        // placeholder rows exist before the plan loads.
        let circle = app.buttons["circle:19016572"]
        XCTAssertTrue(circle.waitForExistence(timeout: 60))
        circle.tap()

        let more = app.buttons["shared-plan-circle-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let circlePage = app.buttons["Circle Page"]
        XCTAssertTrue(circlePage.waitForExistence(timeout: 5))
        circlePage.tap()

        let close = app.buttons["shared-plan-circle-page-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(close.frame.midX, app.frame.midX, "Circle Page's close is not at the trailing edge")

        assertClosesWithCloseButton(
            app,
            sheet: "circle-detail-screen",
            closeButton: "shared-plan-circle-page-close"
        )
    }

    // MARK: Helpers

    @MainActor
    private func launchExplore(_ arguments: [String] = []) -> XCUIApplication {
        launch(tab: .explore, arguments)
    }

    @MainActor
    private func launch(tab: UITestTab, _ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger"] + arguments,
            initialTab: tab
        )
        app.launch()
        return app
    }

    /// The sheet's one dismiss control is the round close button: VoiceOver
    /// reads "Close", no "Done" is offered, and a tap dismisses the sheet.
    @MainActor
    private func assertClosesWithCloseButton(
        _ app: XCUIApplication,
        sheet: String,
        closeButton: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let sheetElement = app.descendants(matching: .any)[sheet]
        XCTAssertTrue(sheetElement.waitForExistence(timeout: 10), "\(sheet) did not open", file: file, line: line)

        let close = app.buttons[closeButton]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "\(sheet) has no \(closeButton)", file: file, line: line)
        XCTAssertEqual(close.label, "Close", file: file, line: line)
        // The system's close button is round; a custom label in a bar gets
        // a wider capsule, which is the pill the owner saw.
        XCTAssertEqual(close.frame.width, close.frame.height, accuracy: 1, "\(closeButton) is not round", file: file, line: line)
        XCTAssertFalse(app.navigationBars.buttons["Done"].exists, "\(sheet) still offers Done", file: file, line: line)

        close.tap()
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: sheetElement
        )
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "\(sheet) stayed open", file: file, line: line)
    }
}
