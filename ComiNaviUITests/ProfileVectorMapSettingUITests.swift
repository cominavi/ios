import XCTest

/// Profile's "New Map (Beta)" setting: a user setting in every build, not
/// a test tool. It is on by default and stores the user's choice, which
/// the next launch applies (`VectorBaseMapSwitch`).
final class ProfileVectorMapSettingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheNewMapSettingIsOnByDefaultAndChanges() throws {
        // `Scripts/test --raster-map` puts `-cominavi.map.vectorBaseMap NO` in
        // front of every launch. This test checks the default, so it leaves
        // the run's arguments out.
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile,
            usesRunArguments: false
        )
        app.launch()

        let setting = app.switches["profile-vector-map"]
        // The stored choice outlives this test: leave it on, the default,
        // for the others, also after a failed assertion below.
        addTeardownBlock { @MainActor in
            if setting.exists, setting.value as? String == "0" {
                setting.switches.firstMatch.tap()
            }
        }
        for _ in 0..<6 where !setting.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(setting.waitForExistence(timeout: 30))
        XCTAssertEqual(setting.value as? String, "1")

        setting.switches.firstMatch.tap()
        let off = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: setting)
        wait(for: [off], timeout: 5)
    }
}
