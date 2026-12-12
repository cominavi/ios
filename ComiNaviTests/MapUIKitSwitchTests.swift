import XCTest
@testable import ComiNavi

final class MapUIKitSwitchTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "MapUIKitSwitchTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testOffWithoutTheKey() {
        XCTAssertFalse(MapUIKitSwitch.isEnabled(defaults: defaults))
    }

    /// A launch argument arrives as a string, not a Bool.
    func testReadsTheLaunchArgumentStrings() {
        defaults.set("YES", forKey: MapUIKitSwitch.defaultsKey)
        XCTAssertTrue(MapUIKitSwitch.isEnabled(defaults: defaults))

        defaults.set("NO", forKey: MapUIKitSwitch.defaultsKey)
        XCTAssertFalse(MapUIKitSwitch.isEnabled(defaults: defaults))
    }
}
