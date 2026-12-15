import XCTest

/// Measures the map's frames on a device while `MapAutopilot` moves the
/// camera, three launches in a row (cominavi/cominavi#100). XCUITest only
/// launches the app, moves East 4–6 to the centre once, waits, and reads
/// the frame log, so its accessibility snapshots stay out of the gestures.
/// Each launch prints `MAP-FRAMES <summary>`. `UISmoke` skips it.
final class AutopilotUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Three launches of about a minute each.
        executionTimeAllowance = 600
    }

    @MainActor
    func testAutopilot() throws {
        let app = XCUIApplication.cominavi([
            "-cominavi-demo-data",
            "-cominavi.map.vectorBaseMap", "YES",
            "-cominavi.map.venueLevel", "1",
            "-cominavi.map.frameLog", "YES",
            "-cominavi.map.autopilot", "YES",
        ])
        for _ in 0..<3 {
            XCUIDevice.shared.orientation = .portrait
            app.launch()
            XCUIDevice.shared.orientation = .portrait
            // A Staging build ignores the initial-tab argument and reopens
            // the tab that was last open.
            let mapTab = app.tabBars.buttons["Map"]
            if mapTab.waitForExistence(timeout: 10), !mapTab.isSelected {
                mapTab.tap()
            }
            let canvas = app.otherElements["unified-map-canvas"]
            XCTAssertTrue(canvas.waitForExistence(timeout: 60))
            // The autopilot zooms around the centre.
            let hall = app.descendants(matching: .any)["map-venue-badge-2"]
            if hall.waitForExistence(timeout: 5) {
                hall.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                    forDuration: 0.05,
                    thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
            }
            // It starts 12 s after the map is made, runs 36 s, and then
            // ends the frame log.
            let log = app.descendants(matching: .any)["map-frame-log"]
            let finished = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label ENDSWITH %@", "| finished"),
                object: log
            )
            XCTAssertEqual(XCTWaiter().wait(for: [finished], timeout: 120), .completed)
            print("MAP-FRAMES " + log.label)
            print("MAP-ZOOM \(canvas.value as? String ?? "")")
            app.terminate()
        }
    }
}
