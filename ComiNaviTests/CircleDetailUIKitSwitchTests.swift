import XCTest
@testable import ComiNavi

final class CircleDetailUIKitSwitchTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "CircleDetailUIKitSwitchTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testOffWithoutTheKey() {
        XCTAssertFalse(CircleDetailUIKitSwitch.isEnabled(defaults: defaults))
    }

    /// A launch argument arrives as a string, not a Bool.
    func testReadsTheLaunchArgumentStrings() {
        defaults.set("YES", forKey: CircleDetailUIKitSwitch.defaultsKey)
        XCTAssertTrue(CircleDetailUIKitSwitch.isEnabled(defaults: defaults))

        defaults.set("NO", forKey: CircleDetailUIKitSwitch.defaultsKey)
        XCTAssertFalse(CircleDetailUIKitSwitch.isEnabled(defaults: defaults))
    }
}
