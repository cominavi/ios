import XCTest

/// A sheet that only shows something, or whose choices apply as they are
/// made, closes with the system's round close button ("x"), not a "Done"
/// text pill (docs/design-system.md, Sheet close). The owner saw the pill
/// on the circle page's sheets on an iPhone.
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

    // MARK: Helpers

    @MainActor
    private func launchExplore(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger"] + arguments,
            initialTab: .explore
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
        XCTAssertFalse(app.navigationBars.buttons["Done"].exists, "\(sheet) still offers Done", file: file, line: line)

        close.tap()
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: sheetElement
        )
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "\(sheet) stayed open", file: file, line: line)
    }
}
