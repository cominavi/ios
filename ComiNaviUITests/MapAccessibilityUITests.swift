import XCTest

/// The vector map's buttons for assistive technology: hall badges,
/// base map facilities and event layer features. The map builds them when
/// they are read, not on every camera frame (cominavi/cominavi#100), so
/// this checks that a reader finds them, and finds the new ones after the
/// map moves.
final class MapAccessibilityUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testHallsFacilitiesAndEventFeaturesAreReadableAndFollowTheCamera() throws {
        let app = XCUIApplication.cominavi([
            "-cominavi-demo-data",
            "-cominavi.map.vectorBaseMap", "YES",
            // Only C109 has an event layer; the C104 demo borrows it.
            "-cominavi.map.eventLayerComiket", "109",
            "-cominavi.map.venueLevel", "1",
        ])
        app.launch()

        let canvas = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 60))
        let westHall = app.buttons["map-venue-badge-4"]
        XCTAssertTrue(westHall.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["map-venue-badge-1"].exists)

        // Bring the West Hall to the middle, then zoom in on it.
        let hallPoint = westHall.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let middle = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        hallPoint.press(forDuration: 0.1, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 0.3)
        canvas.pinch(withScale: 3, velocity: 2)
        canvas.pinch(withScale: 2.5, velocity: 2)

        let eventFeatures = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'map-event-feature-'"))
        let facilities = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'map-venue-facility-'"))
        XCTAssertTrue(eventFeatures.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(facilities.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(canvas.value as? String ?? "" != "")
        let facility = facilities.firstMatch
        let id = facility.identifier
        let before = facility.frame

        // After a pan the same facility's button sits where its icon moved.
        let top = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let bottom = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        bottom.press(forDuration: 0.1, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.5)
        let moved = app.buttons[id]
        let followed = expectation(for: NSPredicate { _, _ in
            !moved.exists || abs(moved.frame.midY - before.midY) > 40
        }, evaluatedWith: nil)
        wait(for: [followed], timeout: 20)
        if moved.exists {
            XCTAssertEqual(moved.frame.midX, before.midX, accuracy: 20)
        }

        let feature = eventFeatures.firstMatch
        XCTAssertFalse(feature.label.isEmpty)
        feature.tap()
        XCTAssertTrue(app.otherElements["map-event-feature-callout"].waitForExistence(timeout: 10)
            || app.staticTexts["map-event-feature-callout"].waitForExistence(timeout: 1))
    }
}
