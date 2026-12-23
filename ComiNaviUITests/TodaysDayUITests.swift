import XCTest

/// On an event day Map and Explore open on that day once, and a day that
/// the person then chooses stays for the rest of the date
/// (`CatalogLibrary.takeTodaysDay`). The demo catalog is C104: 11 and
/// 12 August 2024, which `-cominavi-scenario-date` makes today.
final class TodaysDayUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    @MainActor
    func testAnEventDayOpensOnItsOwnDayAndAManualChoiceStays() throws {
        // Day 1 first, so the run starts from the same state every time:
        // the last run left Day 2 as the day that was taken.
        var app = launchExplore(at: "2024-08-11T09:00")
        assertDay(1, in: app, "11 August is Day 1")

        app = launchExplore(at: "2024-08-12T09:00")
        assertDay(2, in: app, "The day last viewed was Day 1, and 12 August is Day 2")

        // The person looks at Day 1. A return to the app keeps it.
        app.buttons["global-event-day-toolbar-button"].tap()
        let dayOne = app.buttons["global-day-1"]
        XCTAssertTrue(dayOne.waitForExistence(timeout: 10))
        dayOne.tap()
        app.buttons["catalog-settings-close"].tap()
        assertDay(1, in: app, "The person chose Day 1")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        assertDay(1, in: app, "A return on the same date keeps the chosen day")

        // So does a relaunch on that date.
        app = launchExplore(at: "2024-08-12T15:00")
        assertDay(1, in: app, "A relaunch on the same date keeps the chosen day")
    }

    @MainActor
    private func launchExplore(at venueTime: String) -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            [
                "-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger",
                "-cominavi-scenario-date", venueTime,
            ],
            initialTab: .explore
        )
        app.launch()
        return app
    }

    /// Waits for the day, because the catalog opens after the tab bar.
    @MainActor
    private func assertDay(
        _ day: Int,
        in app: XCUIApplication,
        _ message: String,
        line: UInt = #line
    ) {
        let button = app.buttons["global-event-day-toolbar-button"]
        XCTAssertTrue(button.waitForExistence(timeout: 90), "No day button. \(message)", line: line)
        let shown = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "Day \(day)"),
            evaluatedWith: button
        )
        let result = XCTWaiter().wait(for: [shown], timeout: 15)
        XCTAssertEqual(result, .completed, "\(message); the button says \"\(button.label)\"", line: line)
    }
}
