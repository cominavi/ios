import XCTest

/// Profile's "New Map (Beta)" setting: a user setting in every build, not
/// a test tool. It is off by default and stores the user's choice, which
/// the next launch applies (`VectorBaseMapSwitch`).
final class ProfileVectorMapSettingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheNewMapSettingIsOffByDefaultAndChanges() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "signed-out", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()

        let setting = app.switches["profile-vector-map"]
        for _ in 0..<6 where !setting.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(setting.waitForExistence(timeout: 30))
        XCTAssertEqual(setting.value as? String, "0")
        // The stored choice outlives this test: leave it off for the others.
        addTeardownBlock { @MainActor in
            if setting.exists, setting.value as? String == "1" {
                setting.switches.firstMatch.tap()
            }
        }

        setting.switches.firstMatch.tap()
        let on = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: setting)
        wait(for: [on], timeout: 5)
    }
}
