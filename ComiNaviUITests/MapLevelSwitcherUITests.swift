import XCTest

/// The level switcher of the vector map (cominavi/cominavi#82): one
/// VoiceOver button per level, 1F by default, and the level survives
/// leaving and returning to the Map tab.
final class MapLevelSwitcherUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheSwitcherNamesEachLevelAndKeepsItAcrossTabs() throws {
        let app = XCUIApplication.cominavi([
            "-cominavi-demo-data",
            // Only the vector map has levels. On by default; this keeps it
            // on under `Scripts/test --raster-map`.
            "-cominavi.map.vectorBaseMap", "YES",
            // A level kept by an earlier run must not decide the start.
            "-cominavi.map.venueLevel", "1",
        ])
        app.launch()

        let switcher = app.otherElements["map-level-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 60))
        let first = app.buttons["map-level-1"]
        let second = app.buttons["map-level-2"]
        let fourth = app.buttons["map-level-4"]
        XCTAssertEqual(first.label, "Floor 1")
        XCTAssertEqual(second.label, "Floor 2")
        XCTAssertEqual(fourth.label, "Floor 4")
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(fourth.isSelected)

        fourth.tap()
        XCTAssertTrue(fourth.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(first.isSelected)

        let explore = app.tabBars.buttons["Explore"]
        explore.tap()
        XCTAssertTrue(explore.wait(for: \.isSelected, toEqual: true, timeout: 10))
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(fourth.waitForExistence(timeout: 10))
        XCTAssertTrue(fourth.isSelected)
        XCTAssertFalse(first.isSelected)
    }
}
