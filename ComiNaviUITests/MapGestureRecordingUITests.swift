import XCTest

/// A fixed sequence of map gestures to record with Instruments on a device,
/// so that runs before and after a change are compared on the same input
/// (cominavi/cominavi#100, "How to record again"). It asserts nothing about
/// time; Instruments measures. `UISmoke` skips it.
///
/// Each phase prints `MAP-GESTURE <phase>` with the time since launch, to
/// line the trace up with the gestures. The pauses are part of the input,
/// like a person's between gestures, not waits for a result.
final class MapGestureRecordingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPanPinchAndChangeLevel() throws {
        let app = XCUIApplication.cominavi([
            "-cominavi-demo-data",
            "-cominavi.map.vectorBaseMap", "YES",
            "-cominavi.map.venueLevel", "1",
        ])
        app.launch()
        let start = Date()
        func phase(_ name: String) {
            print(String(format: "MAP-GESTURE %@ %.2f", name, Date().timeIntervalSince(start)))
        }

        let canvas = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 60))
        // Let the street tiles load so that the first pan is not a load.
        Thread.sleep(forTimeInterval: 4)

        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func drag(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), velocity: XCUIGestureVelocity) {
            point(from.0, from.1).press(
                forDuration: 0.05, thenDragTo: point(to.0, to.1), withVelocity: velocity, thenHoldForDuration: 0)
        }
        /// Slow drags and flicks in four directions.
        func pans() {
            drag((0.5, 0.65), (0.5, 0.4), velocity: .slow)
            drag((0.5, 0.4), (0.5, 0.65), velocity: .slow)
            drag((0.3, 0.5), (0.7, 0.5), velocity: .default)
            drag((0.7, 0.5), (0.3, 0.5), velocity: .default)
            drag((0.5, 0.7), (0.5, 0.35), velocity: .fast)
            Thread.sleep(forTimeInterval: 1)
            drag((0.5, 0.35), (0.5, 0.7), velocity: .fast)
            Thread.sleep(forTimeInterval: 1)
        }

        /// Two fingers around the middle of the map, from `from` to `to`
        /// points apart. `XCUIElement.pinch` puts the fingers near the
        /// canvas's edges, where a zoom-out lands on the tab bar.
        func pinch(from: Double, to: Double, seconds: Double = 0.6) throws {
            let frame = canvas.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let steps = 12
            func finger(_ sign: Double) -> [[Double]] {
                (0...steps).map { step in
                    let t = Double(step) / Double(steps)
                    let half = (from + (to - from) * t) / 2 / 2.squareRoot()
                    return [seconds * t, center.x + sign * half, center.y + sign * half]
                }
            }
            try AgentDriverTests.TouchSynthesizer.perform(.init(fingers: [finger(1), finger(-1)]))
            Thread.sleep(forTimeInterval: 0.8)
        }

        phase("pan-campus")
        pans()

        phase("pinch-in")
        try pinch(from: 80, to: 200)
        try pinch(from: 80, to: 200)
        phase("pan-venue")
        pans()

        phase("pinch-in-close")
        try pinch(from: 90, to: 180)
        phase("pan-close")
        pans()

        phase("pinch-out-and-in")
        try pinch(from: 180, to: 90)
        try pinch(from: 90, to: 180)
        try pinch(from: 180, to: 90)

        phase("change-level")
        let second = app.buttons["map-level-2"]
        if second.waitForExistence(timeout: 5) {
            second.tap()
            Thread.sleep(forTimeInterval: 2)
            drag((0.5, 0.65), (0.5, 0.4), velocity: .slow)
            app.buttons["map-level-1"].tap()
            Thread.sleep(forTimeInterval: 2)
        }

        phase("facility-callout")
        let facility = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'map-venue-facility-'")).firstMatch
        if facility.waitForExistence(timeout: 5) {
            facility.tap()
            let close = app.buttons["map-event-feature-callout-close"]
            if close.waitForExistence(timeout: 5) {
                Thread.sleep(forTimeInterval: 1)
                close.tap()
            }
        }

        phase("pinch-out")
        try pinch(from: 200, to: 80)
        try pinch(from: 200, to: 80)
        Thread.sleep(forTimeInterval: 2)
        phase("done")
    }
}
