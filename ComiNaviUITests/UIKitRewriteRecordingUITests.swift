import os
import XCTest

/// A fixed sequence of Map screen and circle details actions to record with
/// Instruments on a device, before and after the UIKit rewrite
/// (cominavi/cominavi#102), so that both runs get the same input. It asserts
/// nothing about time; Instruments measures.
///
/// Each action is a Points of Interest interval from the test runner
/// (subsystem `app.cominavi.recording`, name `action`, message
/// `<action> #<repetition>`), so the trace can be cut per action: record with
/// `xctrace record --template 'Animation Hitches' --instrument 'Points of
/// Interest' --all-processes`. Each interval is also printed as
/// `RECORDING begin|end <action> #<n> <wall clock>`.
///
/// Opt-in: without `COMINAVI_RECORDING` every method is skipped (pass
/// `TEST_RUNNER_COMINAVI_RECORDING=1` to xcodebuild), and UISmoke lists the
/// class in `skippedTests`. The pauses are part of the input, like a
/// person's between actions, not waits for a result.
final class UIKitRewriteRecordingUITests: XCTestCase {
    private let signposter = OSSignposter(subsystem: "app.cominavi.recording", category: .pointsOfInterest)

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["COMINAVI_RECORDING"] != nil else {
            throw XCTSkip("COMINAVI_RECORDING is not set; this is an input for an Instruments recording")
        }
        continueAfterFailure = false
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    // MARK: Map

    /// Facility callout, search, circle sheet and its detent on the raster
    /// map (the user default, `VectorBaseMapSwitch.defaultValue`) with the
    /// street tiles from the network; then the level switcher, which only
    /// the vector map has.
    @MainActor
    func testMap() throws {
        let app = XCUIApplication.cominavi(Self.mapArguments(vector: false))
        app.launch()
        XCTAssertTrue(element(app, "global-event-day-banner").waitForExistence(timeout: 120))
        XCTAssertTrue(element(app, "campus-map-canvas").waitForExistence(timeout: 60))
        // Let the street tiles load so that the first action is not a load.
        pause(5)

        // Before the circle sheet: closing it leaves the map on the table,
        // away from the campus where the tower is.
        let tower = app.buttons["map-facility-conference-tower"]
        for n in 1...3 {
            try action("facility-callout", n) {
                XCTAssertTrue(tower.waitForExistence(timeout: 10))
                tower.tap()
                XCTAssertTrue(element(app, "map-facility-callout").waitForExistence(timeout: 10))
                pause(1.5)
                app.buttons["map-facility-callout-close"].tap()
                XCTAssertTrue(element(app, "map-facility-callout").waitForNonExistence(timeout: 10))
                pause(1)
            }
            pause(1)
        }

        let sheet = element(app, "map-circle-sheet")
        for n in 1...3 {
            try action("search", n) {
                try search(app, "あ01")
                pause(1)
            }
            try action("open-circle-sheet", n) {
                firstSearchResult(app).tap()
                XCTAssertTrue(sheet.waitForExistence(timeout: 60))
                pause(2)
            }
            try action("sheet-detent", n) {
                dragSheet(app, sheet, toY: 80)
                pause(1.5)
                dragSheet(app, sheet, toY: app.frame.height * 0.45)
                pause(1.5)
            }
            app.buttons["map-circle-sheet-close"].tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
            pause(2)
        }

        // The raster map has no levels: the switcher is the vector map's.
        app.terminate()
        let vector = XCUIApplication.cominavi(Self.mapArguments(vector: true))
        vector.launch()
        XCTAssertTrue(element(vector, "map-level-switcher").waitForExistence(timeout: 120))
        pause(5)
        for n in 1...3 {
            try action("change-level", n) {
                vector.buttons["map-level-2"].tap()
                pause(2)
                vector.buttons["map-level-1"].tap()
                pause(2)
            }
            pause(1)
        }
    }

    // MARK: Circle details

    /// 農耕地 (9721), whose fake Circle.ms enrichment has shinagaki posts
    /// with a photo gallery, opened by hook E from Explore; then circles
    /// opened from the Explore gallery and from the map's circle sheet.
    @MainActor
    func testCircleDetails() throws {
        let app = XCUIApplication.cominavi(
            [
                "-cominavi-scenario", "signed-in",
                "-cominavi-scenario-enrichment", "YES",
                "-cominavi-ui-testing-day", "1",
                "-cominavi-ui-testing-open-circle", "9721",
                "-cominavi.map.venueLevel", "1",
                "-map.campusHallHint.seen", "YES",
            ],
            initialTab: .explore
        )
        app.launch()
        let page = element(app, "circle-detail-screen")
        XCTAssertTrue(page.waitForExistence(timeout: 120))
        pause(3)

        for n in 1...3 {
            try action("scroll-to-end", n) {
                scrollToEnd(app, page)
                pause(1)
            }
            scrollToTop(app, page)
            pause(1)
        }

        let gallery = element(app, "shinagaki-media-gallery")
        let lightbox = element(app, "shinagaki-lightbox")
        for n in 1...3 {
            scroll(page, until: gallery)
            pause(1)
            try action("open-gallery", n) {
                let preview = app.descendants(matching: .any).matching(
                    NSPredicate(format: "identifier BEGINSWITH %@", "shinagaki-image-preview-")
                ).firstMatch
                preview.tap()
                XCTAssertTrue(lightbox.waitForExistence(timeout: 10))
                pause(1.5)
                app.buttons["shinagaki-lightbox-close"].tap()
                XCTAssertTrue(lightbox.waitForNonExistence(timeout: 10))
                pause(1)
            }
            pause(1)
        }

        // The page's own control for the user's plan is the favourite
        // button: a tap adds the circle and shows its favourite settings, a
        // second tap removes it.
        scrollToTop(app, page)
        pause(1)
        let favorite = app.buttons["circle-favorite-action"]
        for n in 1...3 {
            try action("toggle-favorite", n) {
                XCTAssertTrue(favorite.waitForExistence(timeout: 10))
                favorite.tap()
                XCTAssertTrue(favorite.wait(for: \.isSelected, toEqual: true, timeout: 10))
                pause(2)
                favorite.tap()
                XCTAssertTrue(favorite.wait(for: \.isSelected, toEqual: false, timeout: 10))
                pause(2)
            }
            pause(1)
        }

        back(app)
        let cell = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-gallery-circle-")
        ).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 30))
        pause(2)
        for n in 1...3 {
            try action("open-from-explore", n) {
                cell.tap()
                XCTAssertTrue(page.waitForExistence(timeout: 10))
                pause(2)
            }
            back(app)
            XCTAssertTrue(page.waitForNonExistence(timeout: 10))
            pause(2)
        }

        let mapTab = app.tabBars.buttons["Map"]
        mapTab.tap()
        XCTAssertTrue(mapTab.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertTrue(element(app, "map-search-button").waitForExistence(timeout: 120))
        pause(5)
        try search(app, "あ01")
        firstSearchResult(app).tap()
        let artwork = app.descendants(matching: .any)["map-circle-artwork-a"]
        XCTAssertTrue(artwork.waitForExistence(timeout: 60))
        pause(2)
        for n in 1...3 {
            try action("open-from-map-sheet", n) {
                artwork.tap()
                XCTAssertTrue(page.waitForExistence(timeout: 10))
                pause(2)
            }
            back(app)
            XCTAssertTrue(artwork.waitForExistence(timeout: 10))
            pause(2)
        }
    }

    // MARK: Helpers

    /// As the baseline's map states (BaselineMapStates.map), but with the
    /// street basemap from the network instead of the blank one.
    private static func mapArguments(vector: Bool) -> [String] {
        [
            "-cominavi-scenario", "team",
            "-cominavi.map.vectorBaseMap", vector ? "YES" : "NO",
            "-cominavi.map.venueLevel", "1",
            "-cominavi-ui-testing-day", "1",
            "-map.campusHallHint.seen", "YES",
        ]
    }

    /// One Points of Interest interval around `body`.
    @MainActor
    private func action(_ name: String, _ n: Int, _ body: () throws -> Void) rethrows {
        let label = "\(name) #\(n)"
        print("RECORDING begin \(label) \(Self.clock())")
        let state = signposter.beginInterval("action", id: signposter.makeSignpostID(), "\(label, privacy: .public)")
        defer {
            signposter.endInterval("action", state)
            print("RECORDING end \(label) \(Self.clock())")
        }
        try body()
    }

    private static func clock() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Opens the map search, empties the field and types `text` until the
    /// results are listed.
    @MainActor
    private func search(_ app: XCUIApplication, _ text: String) throws {
        app.buttons["map-search-button"].tap()
        let field = element(app, "map-search-field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let clear = app.buttons["map-search-clear"]
        if clear.exists, clear.isHittable {
            clear.tap()
        }
        if !app.keyboards.firstMatch.exists {
            field.tap()
        }
        field.typeText(text)
        XCTAssertTrue(element(app, "map-search-results").waitForExistence(timeout: 30))
    }

    @MainActor
    private func firstSearchResult(_ app: XCUIApplication) -> XCUIElement {
        let result = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND NOT identifier BEGINSWITH %@",
                "map-search-result-", "map-search-result-level-"
            )
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        return result
    }

    /// Drags the sheet by its top edge to `y` in screen points.
    @MainActor
    private func dragSheet(_ app: XCUIApplication, _ sheet: XCUIElement, toY y: CGFloat) {
        let frame = sheet.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + 8)).press(
            forDuration: 0.1,
            thenDragTo: origin.withOffset(CGVector(dx: frame.midX, dy: y)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
    }

    /// Swipes up until the data sources button, near the page's end, is on
    /// screen, then once more to the end.
    @MainActor
    private func scrollToEnd(_ app: XCUIApplication, _ page: XCUIElement) {
        let end = app.buttons["circle-data-sources-button"]
        var swipes = 0
        while !(end.exists && end.isHittable), swipes < 15 {
            page.swipeUp()
            swipes += 1
        }
        page.swipeUp()
    }

    @MainActor
    private func scrollToTop(_ app: XCUIApplication, _ page: XCUIElement) {
        let header = element(app, "circle-detail-header")
        var swipes = 0
        while !(header.exists && header.isHittable), swipes < 15 {
            page.swipeDown(velocity: .fast)
            swipes += 1
        }
        page.swipeDown(velocity: .fast)
    }

    @MainActor
    private func scroll(_ page: XCUIElement, until target: XCUIElement) {
        var swipes = 0
        while !(target.exists && target.isHittable), swipes < 15 {
            page.swipeUp()
            swipes += 1
        }
    }

    /// The navigation bar's back button of the frontmost page.
    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons["BackButton"].firstMatch
        if button.waitForExistence(timeout: 5) {
            button.tap()
        } else {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }
}
