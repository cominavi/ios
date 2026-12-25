import XCTest

/// A circle page opens out of its card in the Explore gallery. Each way back
/// (the back button, the edge swipe, a drag down) ends at the gallery as it
/// was, and the same card opens again.
final class ExploreCardZoomUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    @MainActor
    func testEachWayBackLeavesTheGalleryWhereItWas() throws {
        let app = launchExplore()
        let gallery = app.descendants(matching: .any)["explore-gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 90))
        gallery.swipeUp()

        let page = app.descendants(matching: .any)["circle-detail-screen"].firstMatch
        let ways: [(name: String, goBack: @MainActor () -> Void)] = [
            ("back button", { app.buttons["BackButton"].firstMatch.tap() }),
            ("edge swipe", { self.drag(app, from: (0.0, 0.5), to: (0.9, 0.5)) }),
            ("drag down", {
                // Now and then the system takes the drag as a scroll of the
                // page, which jumps back to its top. The next one closes it.
                for _ in 0..<3 where page.exists {
                    self.drag(app, from: (0.5, 0.3), to: (0.5, 0.9))
                    if page.waitForNonExistence(timeout: 3) { break }
                }
            }),
            ("back button again", { app.buttons["BackButton"].firstMatch.tap() }),
        ]
        let identifier = try XCTUnwrap(cardInTheMiddle(of: app))
        let card = app.descendants(matching: .any)[identifier].firstMatch
        let frame = card.frame
        for way in ways {
            card.tap()
            XCTAssertTrue(page.waitForExistence(timeout: 20), "The card opens before the \(way.name)")
            way.goBack()
            XCTAssertTrue(page.waitForNonExistence(timeout: 10), "The \(way.name) closes the page")
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            XCTAssertEqual(card.frame, frame, "The gallery moved after the \(way.name)")
        }
    }

    /// A swipe that stops halfway keeps the page open, and the gallery
    /// under it opens nothing.
    @MainActor
    func testASwipeThatStopsKeepsThePage() throws {
        let app = launchExplore()
        let identifier = try XCTUnwrap(cardInTheMiddle(of: app))
        let card = app.descendants(matching: .any)[identifier].firstMatch
        card.tap()
        let page = app.descendants(matching: .any)["circle-detail-screen"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))

        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)),
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )
        XCTAssertTrue(page.exists)
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.isHittable)
    }

    /// A drag up and then down on a page that is not at its top scrolls it.
    @MainActor
    func testADragDownInTheMiddleOfThePageScrollsIt() throws {
        let app = launchExplore()
        let identifier = try XCTUnwrap(cardInTheMiddle(of: app))
        app.descendants(matching: .any)[identifier].firstMatch.tap()
        let page = app.descendants(matching: .any)["circle-detail-screen"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))

        let text = page.staticTexts.firstMatch
        let top = text.frame.minY
        drag(app, from: (0.5, 0.8), to: (0.5, 0.3))
        try XCTSkipIf(text.exists && text.frame.minY == top, "The page fits on this screen and does not scroll")
        drag(app, from: (0.5, 0.4), to: (0.5, 0.6))
        XCTAssertTrue(page.exists, "The page closed while it scrolled")
    }

    @MainActor
    private func launchExplore() -> XCUIApplication {
        let app = XCUIApplication.cominavi(
            [
                "-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger",
                "-cominavi-scenario-enrichment", "YES",
            ],
            initialTab: .explore
        )
        app.launch()
        return app
    }

    @MainActor
    private func cardInTheMiddle(of app: XCUIApplication) -> String? {
        let cards = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-gallery-circle-")
        )
        guard cards.firstMatch.waitForExistence(timeout: 90) else { return nil }
        let middle = app.frame.midY
        return cards.allElementsBoundByIndex
            .min { abs($0.frame.midY - middle) < abs($1.frame.midY - middle) }?
            .identifier
    }

    @MainActor
    private func drag(
        _ app: XCUIApplication, from start: (x: CGFloat, y: CGFloat), to end: (x: CGFloat, y: CGFloat)
    ) {
        app.coordinate(withNormalizedOffset: CGVector(dx: start.x, dy: start.y)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: end.x, dy: end.y)),
            withVelocity: .fast,
            thenHoldForDuration: 0
        )
    }
}
