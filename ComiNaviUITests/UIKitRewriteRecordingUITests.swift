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
/// Every query of the accessibility tree costs the app main-thread time, in
/// proportion to the size of its tree, which the rewrite changes. So an
/// interval holds only gestures at coordinates resolved before it begins and
/// the wait for its end condition, one specific identifier. Everything that
/// finds an element or puts the screen back into the same state for the next
/// repetition runs between intervals.
///
/// Needs a build in which `DEBUG` is defined (the scenario and UI testing
/// launch flags exist only there); for the device, Staging with
/// `SWIFT_ACTIVE_COMPILATION_CONDITIONS='COMINAVI_STAGING DEBUG'`.
///
/// Opt-in: without `COMINAVI_RECORDING` every method is skipped (pass
/// `TEST_RUNNER_COMINAVI_RECORDING=1` to xcodebuild), and UISmoke lists the
/// class in `skippedTests`. The pauses are part of the input, like a
/// person's between actions, not waits for a result.
final class UIKitRewriteRecordingUITests: XCTestCase {
    private let signposter = OSSignposter(subsystem: "app.cominavi.recording", category: .pointsOfInterest)

    /// Typed into map search. In the demo catalog (C104) it is a space code
    /// with four results: on day 1 table 西あ01, smycke (a, circle 9719) and
    /// GLOOMY SUNDAY (b, 9720), two circles and so two cards in the circle
    /// sheet; on day 2 みずきちゃんくらぶ at a+b. While it is typed, "あ"
    /// matches thousands of circles and "あ0" none, and neither lists 9719,
    /// so the row of 9719 appears only for the whole query.
    private static let searchQuery = "あ01"
    private static let searchResult = "map-search-result-1-circle-9719"

    /// The circle sheet's smaller detent, `.fraction(0.62)` of the large
    /// detent's height (MapView).
    private static let sheetDetentFraction: CGFloat = 0.62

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
        let calloutClose = app.buttons["map-facility-callout-close"]
        for n in 1...3 {
            XCTAssertTrue(tower.waitForExistence(timeout: 10))
            let towerPoint = center(app, tower)
            try action("facility-callout", n) {
                towerPoint.tap()
                XCTAssertTrue(calloutClose.waitForExistence(timeout: 10))
                pause(1.5)
                calloutClose.tap()
                XCTAssertTrue(calloutClose.waitForNonExistence(timeout: 10))
                pause(1)
            }
            pause(1)
        }

        let searchButton = app.buttons["map-search-button"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 10))
        resetSearch(app)
        let searchButtonPoint = center(app, searchButton)
        let result = app.buttons[Self.searchResult]
        let sheetClose = app.buttons["map-circle-sheet-close"]
        for n in 1...3 {
            // Each repetition starts with search closed and its query empty.
            try action("search", n) {
                searchButtonPoint.tap()
                app.typeText(Self.searchQuery)
                XCTAssertTrue(result.waitForExistence(timeout: 30))
                pause(1)
            }
            let resultPoint = center(app, result)
            try action("open-circle-sheet", n) {
                resultPoint.tap()
                XCTAssertTrue(sheetClose.waitForExistence(timeout: 60))
                pause(2)
            }
            // Opening a circle always shows the sheet at the 0.62 detent.
            // From there to the large detent and back, each drag ending on
            // a detent's position.
            let screenHeight = app.windows.firstMatch.frame.height
            let sheetFrame = app.descendants(matching: .any)
                .matching(identifier: "map-circle-sheet").firstMatch.frame
            let detentTop = sheetFrame.minY
            XCTAssertTrue(
                (screenHeight * 0.2...screenHeight * 0.5).contains(detentTop),
                "The circle sheet's top, \(detentTop) of \(screenHeight), is not at the 0.62 detent"
            )
            let largeTop = screenHeight - (screenHeight - detentTop) / Self.sheetDetentFraction
            try action("sheet-detent", n) {
                drag(app, x: sheetFrame.midX, from: detentTop + 8, to: largeTop + 8)
                pause(1.5)
                drag(app, x: sheetFrame.midX, from: largeTop + 8, to: detentTop + 8)
                pause(1.5)
            }
            sheetClose.tap()
            XCTAssertTrue(sheetClose.waitForNonExistence(timeout: 10))
            resetSearch(app)
            pause(2)
        }

        // The raster map has no levels: the switcher is the vector map's.
        app.terminate()
        let vector = XCUIApplication.cominavi(Self.mapArguments(vector: true))
        vector.launch()
        XCTAssertTrue(element(vector, "map-level-switcher").waitForExistence(timeout: 120))
        pause(5)
        let level2 = vector.buttons["map-level-2"]
        let level1 = vector.buttons["map-level-1"]
        XCTAssertTrue(level2.waitForExistence(timeout: 10))
        XCTAssertTrue(level1.waitForExistence(timeout: 10))
        let level2Point = center(vector, level2)
        let level1Point = center(vector, level1)
        for n in 1...3 {
            try action("change-level", n) {
                level2Point.tap()
                pause(2)
                level1Point.tap()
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
                "-cominavi-ui-testing-hide-debugger",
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

        // Swipes on the middle of the page, at coordinates. How many reach
        // the end is counted once, outside the intervals, and printed so
        // two builds' inputs can be compared.
        let pageFrame = page.frame
        let swipesToEnd = countSwipesToEnd(app, pageFrame)
        print("RECORDING scroll-to-end swipes \(swipesToEnd + 1)")
        scrollToTop(app, page)
        pause(1)
        for n in 1...3 {
            try action("scroll-to-end", n) {
                for _ in 0...swipesToEnd {
                    swipeUp(app, pageFrame)
                }
                pause(1)
            }
            scrollToTop(app, page)
            pause(1)
        }

        let gallery = element(app, "shinagaki-media-gallery")
        let lightbox = element(app, "shinagaki-lightbox")
        let lightboxClose = app.buttons["shinagaki-lightbox-close"]
        let preview = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shinagaki-image-preview-")
        ).firstMatch
        for n in 1...3 {
            scroll(page, until: gallery)
            pause(1)
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            let previewPoint = center(app, preview)
            try action("open-gallery", n) {
                previewPoint.tap()
                XCTAssertTrue(lightbox.waitForExistence(timeout: 10))
                pause(1.5)
                lightboxClose.tap()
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
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        let favoritePoint = center(app, favorite)
        for n in 1...3 {
            try action("toggle-favorite", n) {
                favoritePoint.tap()
                XCTAssertTrue(favorite.wait(for: \.isSelected, toEqual: true, timeout: 10))
                pause(2)
                favoritePoint.tap()
                XCTAssertTrue(favorite.wait(for: \.isSelected, toEqual: false, timeout: 10))
                pause(2)
            }
            pause(1)
        }

        back(app)
        let cell = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-gallery-circle-")
        ).firstMatch
        pause(2)
        for n in 1...3 {
            XCTAssertTrue(cell.waitForExistence(timeout: 30))
            let cellPoint = center(app, cell)
            try action("open-from-explore", n) {
                cellPoint.tap()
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
        let searchButton = app.buttons["map-search-button"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 120))
        pause(5)
        resetSearch(app)
        // Card a of 西あ01, smycke: one circle, so the card opens its page
        // only when tapped (a combined a+b card opens it by itself).
        let artwork = app.buttons["map-circle-artwork-a"]
        let sheetClose = app.buttons["map-circle-sheet-close"]
        for n in 1...3 {
            // Each repetition opens a new circle sheet, which starts at the
            // 0.62 detent; opening the page then expands it to large.
            searchButton.tap()
            app.typeText(Self.searchQuery)
            let result = app.buttons[Self.searchResult]
            XCTAssertTrue(result.waitForExistence(timeout: 30))
            result.tap()
            XCTAssertTrue(artwork.waitForExistence(timeout: 60))
            pause(2)
            let artworkPoint = center(app, artwork)
            try action("open-from-map-sheet", n) {
                artworkPoint.tap()
                XCTAssertTrue(page.waitForExistence(timeout: 10))
                pause(2)
            }
            back(app)
            XCTAssertTrue(sheetClose.waitForExistence(timeout: 10))
            sheetClose.tap()
            XCTAssertTrue(sheetClose.waitForNonExistence(timeout: 10))
            resetSearch(app)
            pause(2)
        }
    }

    // MARK: Helpers

    /// As the baseline's map states (BaselineMapStates.map), but with the
    /// street basemap from the network instead of the blank one.
    private static func mapArguments(vector: Bool) -> [String] {
        [
            "-cominavi-scenario", "team",
            "-cominavi-ui-testing-hide-debugger",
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

    /// The screen point at the centre of `element`, resolved now, so that a
    /// tap on it in an interval queries nothing.
    @MainActor
    /// Points are offset from the app's window, not from the app: on an
    /// unfolded iPhone Duo the app element's frame is the cover display's,
    /// and taps offset from it do not land (docs/uikit-baseline.md).
    private func center(_ app: XCUIApplication, _ element: XCUIElement) -> XCUICoordinate {
        let frame = element.frame
        return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
    }

    /// Puts map search into the state each repetition starts from: closed,
    /// with an empty query. Closing search keeps its query and opening it
    /// restores the query, so the query is cleared with search open.
    @MainActor
    private func resetSearch(_ app: XCUIApplication) {
        let button = app.buttons["map-search-button"]
        let field = app.textFields["map-search-field"]
        let clear = app.buttons["map-search-clear"]
        if !field.exists {
            button.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // The field shows the kept query a moment after it appears.
        if clear.waitForExistence(timeout: 3) {
            clear.tap()
            XCTAssertTrue(clear.waitForNonExistence(timeout: 10))
        }
        button.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    }

    /// Drags at `x` from `from` to `to` in screen points, slowly, holding at
    /// the end so that the sheet stays where the finger stops.
    @MainActor
    private func drag(_ app: XCUIApplication, x: CGFloat, from: CGFloat, to: CGFloat) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: from)).press(
            forDuration: 0.1,
            thenDragTo: origin.withOffset(CGVector(dx: x, dy: to)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
    }

    /// One fast upward swipe over the middle half of `frame`, then a fixed
    /// pause for the scroll to settle.
    @MainActor
    private func swipeUp(_ app: XCUIApplication, _ frame: CGRect) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.75)).press(
            forDuration: 0.05,
            thenDragTo: origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.25)),
            withVelocity: .fast,
            thenHoldForDuration: 0
        )
        pause(0.5)
    }

    /// The swipes from the top of the page until the data sources button,
    /// near its end, is on screen.
    @MainActor
    private func countSwipesToEnd(_ app: XCUIApplication, _ frame: CGRect) -> Int {
        let end = app.buttons["circle-data-sources-button"]
        var swipes = 0
        while !(end.exists && end.isHittable), swipes < 15 {
            swipeUp(app, frame)
            swipes += 1
        }
        XCTAssertTrue(end.isHittable, "The data sources button is not on screen after \(swipes) swipes")
        return swipes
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

    /// The navigation bar's back button of the frontmost page. Fails rather
    /// than tap another button when there is none.
    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No navigation bar back button (BackButton)")
        button.tap()
    }
}
