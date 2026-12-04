import XCTest

/// The path App Review takes without an account: ten taps on the sign-in
/// logo open the bundled demo catalog, and its map survives a trip to the
/// background.
final class AppReviewPathUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false

        // The device orientation outlives a test, and a test that stopped
        // early leaves its rotation behind.
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    @MainActor
    func testTenLogoTapsUnlockDemoCatalogWithoutAuthentication() throws {
        let app = XCUIApplication.cominavi()
        app.launchArguments += [
            "-cominavi-ui-testing-show-sign-in",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["sign-in-circlems"].waitForExistence(timeout: 5))

        let logo = app.descendants(matching: .any)["sign-in-logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        for _ in 0..<9 {
            logo.tap()
        }
        XCTAssertFalse(app.buttons["sign-in-demo-data"].exists)

        logo.tap()
        let demoButton = app.buttons["sign-in-demo-data"]
        XCTAssertTrue(demoButton.waitForExistence(timeout: 2))
        XCTAssertEqual(demoButton.label, "Continue with demo data")
        demoButton.tap()

        XCTAssertTrue(
            app.buttons["global-event-day-banner"].waitForExistence(timeout: 120)
        )
        XCTAssertFalse(app.buttons["sign-in-circlems"].exists)
    }

    @MainActor
    func testDemoMapDatabaseSurvivesBackgroundAndReconnect() throws {
        let app = XCUIApplication.cominavi()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        XCTAssertTrue(app.otherElements["campus-map-canvas"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["Map unavailable"].exists)

        XCUIDevice.shared.press(.home)
        let enteredBackground =
            app.wait(for: .runningBackground, timeout: 2)
            || app.wait(for: .runningBackgroundSuspended, timeout: 5)
        XCTAssertTrue(enteredBackground)

        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.otherElements["campus-map-canvas"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Map unavailable"].exists)
    }
}
