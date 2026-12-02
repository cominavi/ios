//
//  ComiNaviUITests.swift
//  ComiNaviUITests
//
//  Created by Galvin Gao on 10/16/24.
//

import XCTest

final class ComiNaviUITests: XCTestCase {
    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // The device orientation outlives a test, and a test that stopped
        // early leaves its rotation behind. Tests that need another
        // orientation set it themselves.
        MainActor.assumeIsolated {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testLaunch() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Wait for app to become idle and take a screenshot
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        takeScreenshot(named: "MainView")
    }

    @MainActor
    func testSharedPlanOverviewAndInformationReopenAfterReturning() throws {
        let planID = "11111111-1111-4111-8111-111111111111"
        let secondPlanID = "11111111-1111-4111-8111-111111111112"
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-ui-testing-shared-plan-list",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-test-detail"]
                .waitForExistence(timeout: 5),
            "The primary plan must open directly"
        )
        XCTAssertTrue(app.navigationBars["Shopping list"].exists)
        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-empty-circles"].exists,
            "An empty plan should show the designed empty-state card"
        )
        for _ in 0 ..< 3 {
            let switcher = app.buttons["shared-plan-switcher-button"]
            XCTAssertTrue(switcher.waitForExistence(timeout: 5))
            switcher.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["shared-plan-switcher-sheet"]
                    .waitForExistence(timeout: 5)
            )
            let secondPlan = app.buttons["shared-plan-picker-\(secondPlanID)"]
            XCTAssertTrue(secondPlan.waitForExistence(timeout: 5))
            secondPlan.tap()
            XCTAssertTrue(app.navigationBars["Travel team"].waitForExistence(timeout: 5))

            let information = app.buttons["shared-plan-information-button"]
            XCTAssertTrue(information.waitForExistence(timeout: 5))
            information.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["shared-plan-test-information"]
                    .waitForExistence(timeout: 5),
                "The info button must open Plan Information"
            )

            // Plan Information adds members in a sheet; it no longer pushes
            // a separate invitations page.
            let informationBackButton = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(informationBackButton.waitForExistence(timeout: 5))
            informationBackButton.tap()
            XCTAssertTrue(app.navigationBars["Travel team"].waitForExistence(timeout: 5))

            switcher.tap()
            let firstPlan = app.buttons["shared-plan-picker-\(planID)"]
            XCTAssertTrue(firstPlan.waitForExistence(timeout: 5))
            firstPlan.tap()
            XCTAssertTrue(app.navigationBars["Shopping list"].waitForExistence(timeout: 5))
        }
    }

    @MainActor
    func testSharedPlanOverviewShowsTotalRequestedAmount() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-ui-testing-shared-plan-list",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-test-detail"]
                .waitForExistence(timeout: 5)
        )
        let totalAmount = app.descendants(matching: .any)[
            "shared-plan-editor-total-amount"
        ]
        XCTAssertTrue(totalAmount.waitForExistence(timeout: 5))
        XCTAssertTrue(
            totalAmount.label.contains("14,000")
                || (totalAmount.value as? String)?.contains("14,000") == true,
            "The plan footer must total unit prices across requested quantities"
        )
        takeScreenshot(named: "Shared-Plan-Total-Amount")
    }

    @MainActor
    func testSharedPlanNotificationDismissesBeforeOpeningItsCirclePlan() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-ui-testing-shared-plan-list",
        ]
        app.launch()

        let notificationsButton = app.buttons["shared-plan-notifications-button"]
        XCTAssertTrue(notificationsButton.waitForExistence(timeout: 5))
        notificationsButton.tap()

        let notification = app.buttons["shared-plan-test-notification"]
        XCTAssertTrue(notification.waitForExistence(timeout: 5))
        notification.tap()

        XCTAssertFalse(
            app.descendants(matching: .any)["shared-plan-notifications-sheet"]
                .waitForExistence(timeout: 2)
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-test-circle-purchases"]
                .waitForExistence(timeout: 5),
            "The notification's circle plan should open after the sheet closes"
        )
    }

    @MainActor
    func testSharedPlanEmptyHomeOffersCreateAndJoinAsStackedActions() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-ui-testing-shared-plan-empty",
            "-AppleLanguages", "(en)",
        ]
        app.launch()

        // One primary action (Create) above the secondary Join action, in
        // one column that shares its leading and trailing edges.
        let create = app.buttons["shared-plan-create-button"]
        let join = app.buttons["shared-plan-join-button"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        XCTAssertLessThan(create.frame.maxY, join.frame.minY + 1)
        XCTAssertEqual(create.frame.minX, join.frame.minX, accuracy: 2)
        XCTAssertEqual(create.frame.width, join.frame.width, accuracy: 2)
        XCTAssertGreaterThanOrEqual(create.frame.height, 44)
        XCTAssertGreaterThanOrEqual(join.frame.height, 44)

        create.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-create-test-surface"]
                .waitForExistence(timeout: 5)
        )

        app.terminate()
        app.launch()
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        makeHittable(join, in: app)
        join.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-join-guide"]
                .waitForExistence(timeout: 5)
        )
    }

    @MainActor
    func testSharedPlanPurchaseRowsShowFiveCompactThreeStageRequests() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-ui-testing-shared-plan-purchases",
            "-AppleLanguages", "(en)",
        ]
        app.launch()

        XCTAssertTrue(
            app.descendants(matching: .any)["shared-plan-purchase-test-surface"]
                .waitForExistence(timeout: 8)
        )

        XCTAssertEqual(
            app.staticTexts.matching(
                NSPredicate(format: "label == %@", "うどん道場 · 青井")
            ).count,
            1,
            "The circle and pen name should remain available in the navigation subtitle"
        )
        XCTAssertFalse(app.staticTexts["Day 1 · 東A12a"].exists)
        XCTAssertFalse(app.staticTexts["Active"].exists)
        XCTAssertFalse(app.buttons["shared-plan-circle-overview"].exists)

        var rowHeights: [CGFloat] = []
        for index in 1 ... 5 {
            let id = String(format: "10000000-0000-4000-8000-%012d", index)
            let row = app.descendants(matching: .any)["shared-plan-editor-need-\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 3), "Request \(index) must be visible")
            rowHeights.append(row.frame.height)
            XCTAssertTrue(
                app.descendants(matching: .any)["shared-plan-editor-need-progress-\(id)"].exists,
                "Request \(index) must show requested, assigned, and bought progress"
            )
        }

        // The price sits on its own line under the item name. Request 3 has
        // no price, so only the rows with a price share one height.
        let pricedRowHeights = rowHeights.enumerated().filter { $0.offset != 2 }.map(\.element)
        guard let expectedRowHeight = pricedRowHeights.first, rowHeights.count == 5 else {
            return XCTFail("Purchase rows must be visible")
        }
        for rowHeight in pricedRowHeights.dropFirst() {
            XCTAssertEqual(
                rowHeight,
                expectedRowHeight,
                accuracy: 0.5,
                "Purchase request rows must have a consistent height"
            )
        }
        XCTAssertLessThan(
            rowHeights[2],
            expectedRowHeight,
            "A request without a price must not reserve an empty price line"
        )

        XCTAssertFalse(app.staticTexts["Needs a buyer"].exists)

        let firstNeedID = "10000000-0000-4000-8000-000000000001"
        let progressButton = app.buttons[
            "shared-plan-editor-need-progress-\(firstNeedID)"
        ]
        XCTAssertTrue(progressButton.waitForExistence(timeout: 3))
        progressButton.tap()

        XCTAssertTrue(app.navigationBars["Purchase progress"].waitForExistence(timeout: 3))
        let preview = app.descendants(matching: .any)[
            "shared-plan-editor-need-progress-preview-\(firstNeedID)"
        ]
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertEqual(
            preview.value as? String,
            "Requested 2, assigned 0, bought 0"
        )
        XCTAssertEqual(app.steppers.count, 2)
        let requestedStepper = app.steppers.element(boundBy: 0)
        let boughtStepper = app.steppers.element(boundBy: 1)
        XCTAssertEqual(requestedStepper.label, "Requested, 2")
        XCTAssertEqual(boughtStepper.label, "Bought, 0")
        XCTAssertEqual(requestedStepper.value as? String, "2")
        XCTAssertEqual(boughtStepper.value as? String, "0")
        app.sheetCloseButton.tap()
        XCTAssertFalse(app.navigationBars["Purchase progress"].waitForExistence(timeout: 2))

        let firstRowMenu = app.buttons["More actions for 新刊セット"]
        XCTAssertTrue(firstRowMenu.waitForExistence(timeout: 3))
        firstRowMenu.tap()
        let purchaseProgressAction = app.buttons["Purchase progress"].firstMatch
        XCTAssertTrue(purchaseProgressAction.waitForExistence(timeout: 3))
        purchaseProgressAction.tap()
        XCTAssertTrue(app.navigationBars["Purchase progress"].waitForExistence(timeout: 3))

        XCTAssertFalse(app.staticTexts["Wanted, assigned, and fulfilled quantities are saved as separate collaborative edits."].exists)
        takeScreenshot(named: "Shared-Plan-Purchase-Redesign")
    }

    @MainActor
    func testProductionInvitationSurfaceWhenExplicitlyRequired() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COMINAVI_E2E_INVITATION_UI_REQUIRED"] == "1" else {
            return
        }

        let app = XCUIApplication()
        guard let rawInvitationURL = environment["COMINAVI_E2E_INVITATION_URL"],
              let invitationURL = URL(string: rawInvitationURL)
        else {
            return XCTFail("A valid invitation URL is required")
        }

        switch environment["COMINAVI_E2E_INVITATION_OPEN_MODE"] {
        case "cold":
            if app.state != .notRunning {
                app.terminate()
            }
            XCUIDevice.shared.system.open(invitationURL)
        case "warm":
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            app.open(invitationURL)
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for label in ["Open", "開く"] {
                let button = springboard.buttons[label]
                if button.waitForExistence(timeout: 2) {
                    button.tap()
                    break
                }
            }
        default:
            return XCTFail("A supported invitation open mode is required")
        }

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        let invitationTitle = app.navigationBars["共有プランへの招待"]
        XCTAssertTrue(invitationTitle.waitForExistence(timeout: 20))
        XCTAssertEqual(app.navigationBars.matching(
            NSPredicate(format: "identifier == %@", "共有プランへの招待")
        ).count, 1)

        let action = environment["COMINAVI_E2E_INVITATION_UI_ACTION"]
        if action == "expect-unavailable" {
            let error = app.staticTexts["shared-plan-invitation-error"]
            XCTAssertTrue(error.waitForExistence(timeout: 20))
            XCTAssertFalse(app.buttons["このプランに参加"].exists)
            let cancel = app.buttons["キャンセル"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            cancel.tap()
            XCTAssertTrue(invitationTitle.waitForNonExistence(timeout: 10))
            return
        }

        if let expectedPlanName = environment["COMINAVI_E2E_INVITATION_PLAN_NAME"] {
            let planName = app.staticTexts["shared-plan-invitation-plan-name"]
            XCTAssertTrue(planName.waitForExistence(timeout: 20))
            XCTAssertTrue(planName.label.contains(expectedPlanName))
        }
        let comiket = app.staticTexts["shared-plan-invitation-comiket"]
        XCTAssertTrue(comiket.waitForExistence(timeout: 5))
        XCTAssertTrue(comiket.label.contains("C108"))

        switch action {
        case "authenticate-google-accept":
            let login = app.buttons["ログインして続ける"]
            XCTAssertTrue(login.waitForExistence(timeout: 10))
            login.tap()

            let google = app.buttons.matching(
                NSPredicate(
                    format: "label IN %@",
                    ["Googleでログイン", "Sign in with Google"]
                )
            ).firstMatch
            XCTAssertTrue(google.waitForExistence(timeout: 15))
            google.tap()

            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let continueLabels = ["続ける", "Continue"]
            for label in continueLabels {
                let button = springboard.buttons[label]
                if button.waitForExistence(timeout: 2) {
                    button.tap()
                    break
                }
            }

            let accept = app.buttons["このプランに参加"]
            XCTAssertTrue(
                accept.waitForExistence(timeout: 90),
                "The preserved Google provider session did not return to invitation confirmation"
            )
            accept.tap()
            XCTAssertTrue(invitationTitle.waitForNonExistence(timeout: 30))
        case "accept":
            let accept = app.buttons["このプランに参加"]
            XCTAssertTrue(accept.waitForExistence(timeout: 10))
            accept.tap()
            XCTAssertTrue(invitationTitle.waitForNonExistence(timeout: 20))
        case "dismiss":
            let cancel = app.buttons["キャンセル"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            cancel.tap()
            XCTAssertTrue(invitationTitle.waitForNonExistence(timeout: 10))
        default:
            XCTFail("A supported invitation UI action is required")
        }
    }

    @MainActor
    func testShinagakiLightboxDoubleTapZoomsAndResets() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-shinagaki-lightbox")
        app.launch()

        let zoomImage = app.images["Test Shinagaki page 1"]
        XCTAssertTrue(zoomImage.waitForExistence(timeout: 5))
        let fittedZoomValue = try XCTUnwrap(zoomImage.value as? String)

        zoomImage
            .coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.65))
            .doubleTap()
        expectation(
            for: NSPredicate(format: "value != %@", fittedZoomValue),
            evaluatedWith: zoomImage
        )
        waitForExpectations(timeout: 3)
        takeScreenshot(named: "Shinagaki-Double-Tap-Zoom")

        zoomImage.doubleTap()
        expectation(
            for: NSPredicate(format: "value == %@", fittedZoomValue),
            evaluatedWith: zoomImage
        )
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func testShinagakiLightboxBrowsesPagesInSourceOrder() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-shinagaki-lightbox")
        app.launch()

        let lightbox = app.scrollViews["shinagaki-lightbox"]
        let firstPage = app.images["Test Shinagaki page 1"]
        let secondPage = app.images["Test Shinagaki page 2"]
        let shareButton = app.buttons["shinagaki-lightbox-share"]
        let saveButton = app.buttons["shinagaki-lightbox-save"]
        XCTAssertTrue(lightbox.waitForExistence(timeout: 5))
        XCTAssertTrue(firstPage.waitForExistence(timeout: 5))
        XCTAssertTrue(firstPage.isHittable)
        XCTAssertTrue(shareButton.waitForExistence(timeout: 5))
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(shareButton.isHittable)
        XCTAssertTrue(saveButton.isHittable)

        lightbox.swipeLeft()

        expectation(
            for: NSPredicate(format: "hittable == true"),
            evaluatedWith: secondPage
        )
        waitForExpectations(timeout: 3)
        XCTAssertTrue(shareButton.isHittable)
        XCTAssertTrue(saveButton.isHittable)

        lightbox.swipeRight()
        expectation(
            for: NSPredicate(format: "hittable == true"),
            evaluatedWith: firstPage
        )
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func testCircleDetailShinagakiGalleryOpensSecondMediaInSourceOrder() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-shinagaki-media-gallery",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        let gallery = app.descendants(matching: .any)["shinagaki-media-gallery"]
        let firstPreview = app.buttons[
            "shinagaki-image-preview-ui-test-post-media-0"
        ]
        let secondPreview = app.buttons[
            "shinagaki-image-preview-ui-test-post-media-1"
        ]
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))
        XCTAssertTrue(firstPreview.waitForExistence(timeout: 5))
        XCTAssertTrue(firstPreview.isHittable)
        XCTAssertEqual(firstPreview.label, "Image 1 of 2: UI test Shinagaki")

        gallery.swipeLeft()

        XCTAssertTrue(secondPreview.waitForExistence(timeout: 5))
        expectation(
            for: NSPredicate(format: "hittable == true"),
            evaluatedWith: secondPreview
        )
        waitForExpectations(timeout: 3)
        XCTAssertEqual(secondPreview.label, "Image 2 of 2: UI test Shinagaki")
        secondPreview.tap()

        let lightbox = app.scrollViews["shinagaki-lightbox"]
        let pageIndicator = app.descendants(matching: .any)[
            "shinagaki-lightbox-page-indicator"
        ]
        let secondPage = app.images["Image 2 of 2: UI test Shinagaki"]
        XCTAssertTrue(lightbox.waitForExistence(timeout: 5))
        XCTAssertTrue(pageIndicator.waitForExistence(timeout: 5))
        XCTAssertEqual(pageIndicator.value as? String, "2/2")
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        XCTAssertTrue(secondPage.isHittable)
    }

    @MainActor
    func testShinagakiLightboxActionsUseSelectedPage() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-shinagaki-lightbox")
        app.launch()

        let lightbox = app.scrollViews["shinagaki-lightbox"]
        let secondPage = app.images["Test Shinagaki page 2"]
        XCTAssertTrue(lightbox.waitForExistence(timeout: 5))
        lightbox.swipeLeft()
        expectation(
            for: NSPredicate(format: "hittable == true"),
            evaluatedWith: secondPage
        )
        waitForExpectations(timeout: 3)

        app.buttons["shinagaki-lightbox-save"].tap()
        let savedAlert = app.alerts["Image saved"]
        XCTAssertTrue(savedAlert.waitForExistence(timeout: 5))
        savedAlert.buttons["OK"].tap()

        app.buttons["shinagaki-lightbox-share"].tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
        )
    }

    @MainActor
    func testDismissingLightboxCancelsPendingPhotoSave() throws {
        let app = XCUIApplication()
        app.launchArguments.append(
            "-cominavi-ui-testing-shinagaki-lightbox-cancel-save"
        )
        app.launch()

        let saveButton = app.buttons["shinagaki-lightbox-save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()
        XCTAssertTrue(
            app.staticTexts["shinagaki-test-authorization-started"]
                .waitForExistence(timeout: 5)
        )
        app.buttons["shinagaki-lightbox-close"].tap()

        XCTAssertTrue(
            app.staticTexts["shinagaki-test-lightbox-dismissed"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.staticTexts["shinagaki-test-authorization-resumed"]
                .waitForExistence(timeout: 5)
        )

        let unexpectedSave = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"),
            object: app.staticTexts["shinagaki-test-photo-save-performed"]
        )
        unexpectedSave.isInverted = true
        XCTAssertEqual(
            XCTWaiter.wait(for: [unexpectedSave], timeout: 1),
            .completed
        )
    }

    @MainActor
    func testCatalogTabsExploreLayoutsAndGlobalDay() throws {
        let app = XCUIApplication()
        app.launch()

        // A signed-out simulator shows the sign-in screen and no tabs.
        let catalogTab = app.buttons["Map"].firstMatch
        guard catalogTab.waitForExistence(timeout: 10) else {
            throw XCTSkip("A signed-in account is required for this integration test.")
        }
        catalogTab.tap()

        let retryButton = app.buttons["Try Again"]
        if retryButton.waitForExistence(timeout: 2) {
            retryButton.tap()
        }

        let eventDayBanner = app.buttons["global-event-day-banner"]
        // A launch without arguments restores the last catalog mode, which
        // can be the demo catalog that other UI tests open.
        guard eventDayBanner.waitForExistence(timeout: 20),
              !eventDayBanner.label.hasSuffix(", Demo")
        else {
            throw XCTSkip(
                "A downloaded authenticated catalog is required for this integration test.")
        }

        let mapTab = app.buttons["Map"].firstMatch
        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(mapTab.exists)
        XCTAssertTrue(exploreTab.exists)
        XCTAssertLessThan(mapTab.frame.minX, exploreTab.frame.minX)

        exploreTab.tap()
        XCTAssertTrue(app.otherElements["explore-screen"].waitForExistence(timeout: 5))
        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        XCTAssertEqual(
            gallery.value as? String,
            expectedInitialGalleryColumns(for: app)
        )

        galleryCell(nearMiddleOf: gallery).pinch(withScale: 0.35, velocity: -1.5)
        expectation(
            for: NSPredicate(format: "value == %@", "5 columns"),
            evaluatedWith: gallery
        )
        waitForExpectations(timeout: 5)

        galleryCell(nearMiddleOf: gallery).pinch(withScale: 2.7, velocity: 1.5)
        expectation(
            for: NSPredicate(format: "value == %@", "2 columns"),
            evaluatedWith: gallery
        )
        waitForExpectations(timeout: 5)

        app.buttons["explore-view-options-button"].tap()
        let listLayout = menuItem(titled: "List", in: app)
        XCTAssertTrue(listLayout.waitForExistence(timeout: 5))
        listLayout.tap()
        XCTAssertTrue(app.scrollViews["explore-list"].waitForExistence(timeout: 5))

        app.buttons["explore-filter-button"].tap()
        XCTAssertTrue(app.otherElements["explore-filter-sheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["explore-genre-picker"].exists)
        XCTAssertTrue(app.buttons["explore-tag-picker"].exists)
        XCTAssertTrue(app.buttons["explore-shinagaki-all"].exists)
        XCTAssertTrue(app.buttons["explore-attendance-all"].exists)
        XCTAssertTrue(app.buttons["explore-space-all"].exists)
        takeScreenshot(named: "Explore-Filters-Expanded")
        app.sheetCloseButton.tap()

        app.buttons["global-event-day-toolbar-button"].tap()
        XCTAssertTrue(app.otherElements["catalog-event-day-sheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["global-day-1"].exists)
        let secondDay = app.buttons["global-day-2"]
        XCTAssertTrue(secondDay.exists)
        secondDay.tap()
        // Picking a day closes the sheet.
        XCTAssertTrue(
            app.otherElements["catalog-event-day-sheet"].waitForNonExistence(timeout: 5)
        )

        mapTab.tap()
        XCTAssertTrue(eventDayBanner.waitForExistence(timeout: 5))
        XCTAssertTrue(eventDayBanner.label.contains("Day 2"))
    }

    @MainActor
    func testNoCatalogKeepsSharedPlansAndProfileAvailable() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-no-catalog-shell")
        app.launch()

        let shell = app.otherElements["app-shell"]
        XCTAssertTrue(shell.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Map"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Shared Plans"].exists)
        XCTAssertTrue(app.buttons["Profile"].exists)

        app.buttons["Map"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: 5))

        app.buttons["Shared Plans"].tap()
        XCTAssertTrue(app.navigationBars["Shared Plans"].waitForExistence(timeout: 5))
    }

    /// Profile does not depend on the selected day, and on iPad a banner
    /// above its navigation stack sat under the tab bar and caught its taps.
    @MainActor
    func testProfileHasNoEventDayBanner() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        XCTAssertTrue(app.buttons["global-event-day-banner"].waitForExistence(timeout: 30))
        app.buttons["Profile"].firstMatch.tap()
        XCTAssertFalse(app.buttons["global-event-day-banner"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testProfileOpensCategorizedImageCacheManagement() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-no-catalog-shell")
        app.launch()

        XCTAssertTrue(
            app.otherElements["app-shell"].waitForExistence(timeout: 5)
        )
        app.buttons["Profile"].tap()
        let imageCacheLink = app.buttons["profile-image-cache"]
        for _ in 0 ..< 6 where !imageCacheLink.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(imageCacheLink.isHittable)
        imageCacheLink.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["image-cache-screen"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.buttons["image-cache-clear-all"].exists)
        XCTAssertTrue(app.buttons["image-cache-shinagaki-clear"].exists)
        XCTAssertTrue(
            app.descendants(matching: .any)["image-cache-shinagaki-limit"].exists
        )
        takeScreenshot(named: "Image-Cache-Management-Top")

        for _ in 0 ..< 6 where !app.buttons["image-cache-profileImages-clear"].isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(app.buttons["image-cache-circleArtwork-clear"].exists)
        XCTAssertTrue(app.buttons["image-cache-profileImages-clear"].isHittable)
        XCTAssertTrue(
            app.descendants(matching: .any)["image-cache-profileImages-limit"].exists
        )
        takeScreenshot(named: "Image-Cache-Management-Categories")
    }

    /// Opt-in production acceptance for a preserved signed-in device or
    /// simulator. This exercises discovery, authenticated artifact download,
    /// verification, installation, and the real C108 catalog shell.
    @MainActor
    func testLiveProductionC108CatalogDownloadsAndOpens() throws {
        guard ProcessInfo.processInfo.environment["COMINAVI_E2E_LIVE_CATALOG_REQUIRED"] == "1" else {
            throw XCTSkip(
                "Set COMINAVI_E2E_LIVE_CATALOG_REQUIRED=1 (TEST_RUNNER_ prefix) on a signed-in device to download the production catalog."
            )
        }
        let app = XCUIApplication()
        app.launch()

        let eventDayBanner = app.buttons["global-event-day-banner"]
        if !eventDayBanner.waitForExistence(timeout: 5) {
            let mapTab = app.buttons["Map"].firstMatch
            if mapTab.waitForExistence(timeout: 10), mapTab.isHittable {
                mapTab.tap()
            } else {
                let catalogTab = app.buttons["Catalog"].firstMatch
                XCTAssertTrue(catalogTab.waitForExistence(timeout: 10))
                XCTAssertTrue(catalogTab.isHittable)
                catalogTab.tap()
            }
        }

        let retryButton = app.buttons["Try Again"]
        if retryButton.waitForExistence(timeout: 2) {
            retryButton.tap()
        }

        XCTAssertTrue(
            eventDayBanner.waitForExistence(timeout: 180),
            "The authenticated production C108 catalog did not finish installing"
        )
        XCTAssertTrue(
            eventDayBanner.label.contains("108"),
            "The installed production catalog is not C108: \(eventDayBanner.label)"
        )

        eventDayBanner.tap()
        XCTAssertTrue(
            app.otherElements["catalog-event-day-sheet"].waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.buttons["global-day-1"].exists)
        XCTAssertTrue(app.buttons["global-day-2"].exists)
        takeScreenshot(named: "Live-C108-Catalog-Ready")
    }

    /// Opt-in production acceptance for a preserved signed-in physical device.
    /// The stable prefix names only agent-created test data; no account or
    /// invitation capability is embedded in source. Devices without it skip.
    @MainActor
    func testLiveSharedPlanRebootstrapStaysQuietAfterSuccess() throws {
        #if targetEnvironment(simulator)
            throw XCTSkip("The live Shared Plan acceptance runs only on a physical device")
        #else
            let planNamePrefix = "[E2E] Shared Plans Acceptance"

            let app = XCUIApplication()
            app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()

            let plansTab = app.buttons["Shared Plans"].exists
                ? app.buttons["Shared Plans"]
                : app.buttons["共有プラン"]
            XCTAssertTrue(plansTab.waitForExistence(timeout: 15))
            plansTab.tap()

            let plan = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", planNamePrefix)
            ).firstMatch
            guard plan.waitForExistence(timeout: 15) else {
                throw XCTSkip("No preserved live Shared Plan test fixture is installed")
            }
            plan.tap()

            let recovery = app.descendants(matching: .any)[
                "shared-plan-editor-recovery"
            ]
            let discard = app.buttons["shared-plan-editor-recovery-discard"]
            if discard.waitForExistence(timeout: 3) {
                discard.tap()
                let confirm = app.buttons[
                    "shared-plan-editor-recovery-discard-confirmation"
                ]
                XCTAssertTrue(confirm.waitForExistence(timeout: 5))
                confirm.tap()
            }

            let editor = app.descendants(matching: .any)["shared-plan-editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            XCTAssertFalse(
                app.descendants(matching: .any)["shared-plan-editor-sync-status"].exists
            )
            XCTAssertFalse(recovery.exists)

            // A framing regression can briefly clear recovery while reconnecting
            // and then quarantine again. Keep the editor alive for another cycle.
            expectation(
                for: NSPredicate(format: "exists == false"),
                evaluatedWith: recovery
            )
            waitForExpectations(timeout: 5)
            XCTAssertFalse(recovery.exists)
            takeScreenshot(named: "Live-Shared-Plan-Synchronized")
        #endif
    }

    @MainActor
    func testExploreEventDaySelectorStaysAtTopLeading() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launchArguments += XCUIApplication.initialTabArguments("explore")
        app.launch()

        XCTAssertTrue(app.otherElements["explore-screen"].waitForExistence(timeout: 30))
        let eventDaySelector = app.buttons["global-event-day-toolbar-button"]
        XCTAssertTrue(eventDaySelector.waitForExistence(timeout: 5))
        // The capsule shows the same content as the map pill; it may drop
        // the date or a status capsule to fit, but never the day.
        XCTAssertTrue(eventDaySelector.label.contains("Day 1"))

        let filterButton = app.buttons["explore-filter-button"]
        XCTAssertTrue(filterButton.exists)
        let selector = eventDaySelector.frame
        // The capsule starts in the leading half of the bar and stays in the
        // window, whatever width its content takes.
        XCTAssertLessThan(selector.minX, app.frame.midX)
        XCTAssertTrue(app.frame.contains(selector), "The capsule must not leave the window")
        XCTAssertLessThan(selector.minY, app.frame.height / 4)
        // iPhone puts the capsule in the row of the trailing buttons, so it
        // must end before them; iPad gives it its own row below them.
        let sharesRow = selector.minY < filterButton.frame.maxY
            && selector.maxY > filterButton.frame.minY
        if sharesRow {
            XCTAssertLessThanOrEqual(selector.maxX, filterButton.frame.minX)
        }
        takeScreenshot(named: "Explore-Selector-Top-Leading")
    }

    @MainActor
    func testDemoExploreFirstVisitExplainsPinchZoom() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-hide-debugger",
            "-cominavi-demo-data",
            "-cominavi-ui-testing-show-explore-onboarding",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        XCTAssertTrue(
            app.otherElements["explore-screen"].waitForExistence(timeout: 60),
            "The demo Explore screen must be ready"
        )

        let dismissButton = app.buttons["explore-zoom-onboarding-dismiss"]
        XCTAssertTrue(dismissButton.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Make Explore yours"].exists)
        XCTAssertTrue(
            app.staticTexts[
                "Pinch the gallery to make circle images larger or fit more on screen."
            ].exists
        )
        takeScreenshot(named: "Explore-Pinch-Zoom-Onboarding")

        dismissButton.tap()
        XCTAssertFalse(dismissButton.waitForExistence(timeout: 2))
        XCTAssertTrue(app.collectionViews["explore-gallery"].isHittable)
    }

    @MainActor
    func testDemoIPadMapSelectorsLeadAndLocationActionsTrail() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        // The idiom, not the window width: an iPhone in landscape is wider
        // than 700 pt.
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("This adaptive layout assertion requires an iPad.")
        }

        let eventDaySelector = app.buttons["global-event-day-banner"]
        XCTAssertTrue(eventDaySelector.waitForExistence(timeout: 20))
        XCTAssertLessThan(eventDaySelector.frame.midX, app.frame.midX)
        assertBottomTrailingLocationActions(in: app)
        takeScreenshot(named: "Map-iPad-Location-Actions-Bottom-Trailing")
    }

    @MainActor
    func testDemoIPhoneLandscapeMapSelectorsShareOneRow() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        guard app.frame.width > app.frame.height, app.frame.height < 500 else {
            throw XCTSkip("This adaptive layout assertion requires an iPhone landscape window.")
        }

        let eventDaySelector = app.buttons["global-event-day-banner"]
        let venueSelector = app.buttons["map-venue-selector"]
        let layerButton = app.buttons["map-layer-button"]
        XCTAssertTrue(eventDaySelector.waitForExistence(timeout: 20))
        XCTAssertTrue(venueSelector.exists)
        XCTAssertTrue(layerButton.exists)

        XCTAssertEqual(eventDaySelector.frame.midY, venueSelector.frame.midY, accuracy: 2)
        XCTAssertEqual(venueSelector.frame.midY, layerButton.frame.midY, accuracy: 2)
        XCTAssertEqual(eventDaySelector.frame.minY, venueSelector.frame.minY, accuracy: 2)
        XCTAssertEqual(eventDaySelector.frame.maxY, venueSelector.frame.maxY, accuracy: 2)
        XCTAssertEqual(venueSelector.frame.minY, layerButton.frame.minY, accuracy: 2)
        XCTAssertEqual(venueSelector.frame.maxY, layerButton.frame.maxY, accuracy: 2)
        XCTAssertLessThan(eventDaySelector.frame.maxX, venueSelector.frame.minX)
        XCTAssertLessThan(venueSelector.frame.maxX, layerButton.frame.minX)

        assertBottomTrailingLocationActions(in: app)
        // The map tools sit at the trailing edge of the row, in line with
        // the location button below them.
        XCTAssertEqual(
            app.buttons["map-search-button"].frame.maxX,
            app.buttons["where-am-i-button"].frame.maxX,
            accuracy: 2
        )
        XCTAssertGreaterThan(
            app.buttons["where-am-i-button"].frame.maxY, app.frame.maxY * 0.75
        )
        takeScreenshot(named: "Map-iPhone-Landscape-Compact-Chrome")
    }

    @MainActor
    func testDemoIPhonePortraitMapLocationActionsUseBottomTrailingIcons() throws {
        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        guard app.frame.height > app.frame.width, app.frame.width < 500 else {
            throw XCTSkip("This adaptive layout assertion requires an iPhone portrait window.")
        }

        assertBottomTrailingLocationActions(in: app)
        XCTAssertGreaterThan(
            app.buttons["where-am-i-button"].frame.maxY, app.frame.maxY * 0.75
        )
        takeScreenshot(named: "Map-iPhone-Portrait-Location-Actions-Bottom-Trailing")
    }

    @MainActor
    func testDemoExploreExpandedFiltersScrollAndFit() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        XCTAssertTrue(app.buttons["global-event-day-banner"].waitForExistence(timeout: 20))
        app.buttons["Explore"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["explore-screen"].waitForExistence(timeout: 5))
        app.buttons["explore-filter-button"].tap()
        XCTAssertTrue(app.otherElements["explore-filter-sheet"].waitForExistence(timeout: 5))

        for identifier in [
            "explore-genre-picker",
            "explore-shinagaki-all",
            "explore-attendance-all",
            "explore-space-all",
        ] {
            XCTAssertTrue(app.buttons[identifier].exists, "Missing expanded filter \(identifier)")
        }
        // The demo catalog has no tags, so the Tags row would lead nowhere.
        XCTAssertFalse(app.buttons["explore-tag-picker"].exists)

        let filterSheet = app.otherElements["explore-filter-sheet"]
        let savedFilter = app.buttons["explore-saved-all"]
        for _ in 0 ..< 4 {
            if savedFilter.exists { break }
            filterSheet.swipeUp()
        }
        XCTAssertTrue(savedFilter.exists)

        let lastFavoriteColor = app.buttons["explore-favorite-color-9"]
        for _ in 0 ..< 4 {
            if lastFavoriteColor.isHittable { break }
            filterSheet.swipeUp()
        }
        XCTAssertTrue(lastFavoriteColor.isHittable)
        lastFavoriteColor.tap()
        XCTAssertEqual(lastFavoriteColor.value as? String, "Selected")

        XCTAssertTrue(app.sheetCloseButton.isHittable)
        takeScreenshot(named: "Explore-Filters-Expanded")
    }

    @MainActor
    func testDemoProfileProvidesItsNavigationContext() {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let profileTab = app.buttons["Profile"].firstMatch
        XCTAssertTrue(profileTab.waitForExistence(timeout: 20))
        profileTab.tap()

        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        let followingImport = app.descendants(matching: .any)["profile-following-import"]
        XCTAssertTrue(
            followingImport.exists,
            "Profile destinations should remain discoverable inside a navigation container."
        )
        XCTAssertTrue(
            followingImport.isEnabled,
            "The import destination must remain open so authentication errors can provide recovery."
        )
        followingImport.tap()
        XCTAssertTrue(app.navigationBars["X followed circles"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testBackgroundingAndReturningToLogin() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-ui-testing-show-sign-in")
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))

        XCUIDevice.shared.press(.home)
        let enteredBackground =
            app.wait(for: .runningBackground, timeout: 2)
            || app.wait(for: .runningBackgroundSuspended, timeout: 5)
        XCTAssertTrue(enteredBackground)

        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.buttons["sign-in-circlems"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testJapaneseLocalizationLaunchesWithLocalizedSignIn() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
            "-cominavi-ui-testing-show-sign-in",
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["ComiNaviへようこそ！"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sign-in-circlems"].exists)
        XCTAssertFalse(app.buttons["C104のデモデータを見る"].exists)
    }

    /// The Toolbox is under Profile > Tools. Its checklist state persists
    /// across launches.
    @MainActor
    func testJapaneseToolboxShowsOfficialResourcesAndPersistentChecklist() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP",
            "-cominavi-demo-data",
        ] + XCUIApplication.initialTabArguments("profile")
        app.launch()

        openJapaneseToolbox(in: app)
        XCTAssertTrue(app.buttons["toolbox-copy-venue"].exists)

        app.buttons["toolbox-open-official-links"].tap()
        let officialLinks = app.navigationBars["公式リンク"]
        XCTAssertTrue(officialLinks.waitForExistence(timeout: 5))
        let comiketXResource =
            app.descendants(matching: .any)["toolbox-resource-comiket-x"]
        for _ in 0..<6 where !comiketXResource.exists {
            app.swipeUp()
        }
        XCTAssertTrue(comiketXResource.exists)
        officialLinks.buttons.element(boundBy: 0).tap()

        let admissionItem = openJapaneseChecklistAdmissionItem(in: app)
        let initialValue = try XCTUnwrap(admissionItem.value as? String)
        admissionItem.tap()
        expectation(
            for: NSPredicate(format: "value != %@", initialValue),
            evaluatedWith: admissionItem
        )
        waitForExpectations(timeout: 3)
        let toggledValue = try XCTUnwrap(admissionItem.value as? String)

        app.terminate()
        app.launch()
        openJapaneseToolbox(in: app)
        let reopenedAdmissionItem = openJapaneseChecklistAdmissionItem(in: app)
        XCTAssertEqual(reopenedAdmissionItem.value as? String, toggledValue)

        takeScreenshot(named: "Toolbox-Japanese")
    }

    @MainActor
    private func openJapaneseToolbox(in app: XCUIApplication) {
        let toolboxLink = app.buttons["profile-toolbox"]
        XCTAssertTrue(toolboxLink.waitForExistence(timeout: 20))
        makeHittable(toolboxLink, in: app)
        toolboxLink.tap()
        XCTAssertTrue(app.navigationBars["お役立ち"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openJapaneseChecklistAdmissionItem(in app: XCUIApplication) -> XCUIElement {
        let checklistLink = app.buttons["toolbox-open-checklist"]
        XCTAssertTrue(checklistLink.waitForExistence(timeout: 5))
        checklistLink.tap()
        // A checklist row has the toggle trait, so it is a switch.
        let admissionItem = app.switches["toolbox-checklist-admission"]
        XCTAssertTrue(admissionItem.waitForExistence(timeout: 5))
        makeHittable(admissionItem, in: app)
        return admissionItem
    }

    /// App Review Guideline 4.8: both hidden special-entry links show Sign in
    /// with Apple beside Sign in with Google, at the same size. Completing
    /// either provider needs a real account, so the test stops at the
    /// sign-in screen.
    @MainActor
    func testSpecialEntryLinksOfferAppleBesideGoogle() throws {
        for path in ["google", "apple"] {
            let app = XCUIApplication()
            app.launchArguments += [
                "-cominavi-ui-testing-show-sign-in",
                "-AppleLanguages", "(en)",
                "-AppleLocale", "en_US",
            ]
            app.launch()

            // No "hidden by default" assertion here: a pending provider flow
            // in the simulator Keychain correctly restores the special entry.
            XCTAssertTrue(app.buttons["sign-in-circlems"].waitForExistence(timeout: 10))

            app.open(try XCTUnwrap(URL(string: "cominavi://auth/\(path)")))
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let openButton = springboard.buttons["Open"]
            if openButton.waitForExistence(timeout: 2) {
                openButton.tap()
            }

            let apple = app.buttons["sign-in-apple-special-entry"]
            let google = app.buttons["sign-in-google-special-entry"]
            XCTAssertTrue(apple.waitForExistence(timeout: 10), "cominavi://auth/\(path)")
            XCTAssertTrue(google.waitForExistence(timeout: 5), "cominavi://auth/\(path)")
            XCTAssertTrue(apple.isHittable)
            XCTAssertEqual(apple.frame.height, google.frame.height, accuracy: 1)
            XCTAssertEqual(apple.frame.width, google.frame.width, accuracy: 1)
            XCTAssertLessThan(apple.frame.minY, google.frame.minY)
            takeScreenshot(named: "Special-Entry-\(path)")
            app.terminate()
        }
    }

    @MainActor
    func testTenLogoTapsUnlockDemoCatalogWithoutAuthentication() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-show-sign-in",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["sign-in-circlems"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["sign-in-circlems-environment"].exists)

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
        let app = XCUIApplication()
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

    @MainActor
    func testDemoMapRemainsVisibleAcrossDaySwitches() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        let eventDayBanner = app.buttons["global-event-day-banner"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(eventDayBanner.waitForExistence(timeout: 5))

        for day in [2, 1] {
            eventDayBanner.tap()
            let dayButton = app.buttons["global-day-\(day)"]
            XCTAssertTrue(dayButton.waitForExistence(timeout: 5))
            dayButton.tap()

            XCTAssertTrue(map.exists, "The map surface disappeared while switching to day \(day)")
            takeScreenshot(named: "C104-Day-\(day)-Map-Transition")

            // Picking a day closes the sheet.
            XCTAssertTrue(dayButton.waitForNonExistence(timeout: 5))
            XCTAssertTrue(eventDayBanner.label.contains("Day \(day)"))
            takeScreenshot(named: "C104-Day-\(day)-Map-Visible")
            XCTAssertTrue(map.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Map unavailable"].exists)
        }
    }

    @MainActor
    func testDemoCampusLongPressSetsCurrentLocation() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))

        map.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.50))
            .press(forDuration: 0.7)

        XCTAssertTrue(
            app.descendants(matching: .any)["current-location-sheet"]
                .waitForExistence(timeout: 8),
            "Long-pressing East 1–3 from campus should set and present the current location"
        )
        takeScreenshot(named: "Current-Location-Visible-Viewport-Center")
    }

    @MainActor
    func testDemoExploreGalleryPinchZoomPinsItsOrigin() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(exploreTab.waitForExistence(timeout: 30))
        exploreTab.tap()

        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 15))
        XCTAssertEqual(
            gallery.value as? String,
            expectedInitialGalleryColumns(for: app)
        )
        for _ in 0..<4 {
            gallery.swipeUp(velocity: .fast)
        }

        let gestureOrigin = CGPoint(x: gallery.frame.midX, y: gallery.frame.midY)
        let visibleCells = gallery.cells.allElementsBoundByIndex.filter {
            $0.frame.intersects(gallery.frame) && !$0.identifier.isEmpty
        }
        let anchoredCell = try XCTUnwrap(
            visibleCells.first { $0.frame.contains(gestureOrigin) }
                ?? visibleCells.min {
                    let lhsDistance = distance(from: gestureOrigin, to: $0.frame)
                    let rhsDistance = distance(from: gestureOrigin, to: $1.frame)
                    if abs(lhsDistance - rhsDistance) < 0.5 {
                        return $0.frame.minX < $1.frame.minX
                    }
                    return lhsDistance < rhsDistance
                }
        )
        let anchoredIdentifier = anchoredCell.identifier
        let anchoredFrame = anchoredCell.frame
        // The gallery runs under the tab bar, so a pinch over its whole
        // frame put a finger on a tab. Pinch over the anchored circle: its
        // center is the pinch origin.
        let pinchOrigin = CGPoint(x: anchoredFrame.midX, y: anchoredFrame.midY)

        anchoredCell.pinch(withScale: 0.35, velocity: -1.5)
        expectation(
            for: NSPredicate(format: "value == %@", "5 columns"),
            evaluatedWith: gallery
        )
        waitForExpectations(timeout: 5)

        let zoomedAnchor = gallery.cells[anchoredIdentifier]
        XCTAssertTrue(zoomedAnchor.waitForExistence(timeout: 5))
        XCTAssertLessThan(
            distance(from: pinchOrigin, to: zoomedAnchor.frame),
            8,
            "The circle under the pinch origin moved away while the gallery zoomed; "
                + "id=\(anchoredIdentifier), "
                + "origin=\(pinchOrigin), before=\(anchoredFrame), after=\(zoomedAnchor.frame)"
        )
        takeScreenshot(named: "Explore-Gallery-Anchored-Pinch-Zoom")

        zoomedAnchor.pinch(withScale: 2.7, velocity: 1.5)
        expectation(
            for: NSPredicate(format: "value == %@", "2 columns"),
            evaluatedWith: gallery
        )
        waitForExpectations(timeout: 5)

        let restoredAnchor = gallery.cells[anchoredIdentifier]
        XCTAssertTrue(restoredAnchor.waitForExistence(timeout: 5))
        XCTAssertLessThan(
            distance(from: pinchOrigin, to: restoredAnchor.frame),
            8,
            "The circle under the pinch origin moved away while the gallery zoomed back in"
        )
    }

    @MainActor
    func testExploreMultiPostLongPressOpensOneOrderedLightboxOnEverySurface() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-explore-multi-post-longpress",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        let fixtureTitle = app.staticTexts["explore-longpress-fixture-title"]
        XCTAssertTrue(fixtureTitle.waitForExistence(timeout: 10))

        let surfaces = [
            (
                name: "gallery",
                targetID: "explore-gallery-circle-10802055"
            ),
            (
                name: "list",
                targetID: "explore-list-circle-10802055"
            ),
            (
                name: "tag",
                targetID: "explore-tag-circle-10802055"
            ),
        ]

        for surface in surfaces {
            let surfaceButton = app.buttons[
                "explore-longpress-surface-\(surface.name)"
            ]
            XCTAssertTrue(surfaceButton.waitForExistence(timeout: 5))
            surfaceButton.tap()

            let target = app.descendants(matching: .any)[surface.targetID]
            XCTAssertTrue(
                target.waitForExistence(timeout: 10),
                "Missing the real \(surface.name) long-press target"
            )
            XCTAssertTrue(target.isHittable)
            target.press(forDuration: 0.7)

            let lightboxes = app.scrollViews.matching(
                identifier: "shinagaki-lightbox"
            )
            let lightbox = lightboxes.firstMatch
            XCTAssertTrue(
                lightbox.waitForExistence(timeout: 10),
                "The \(surface.name) long press did not open a lightbox"
            )
            XCTAssertEqual(
                lightboxes.count,
                1,
                "The \(surface.name) long press presented more than one lightbox"
            )

            let pageIndicator = app.descendants(matching: .any)[
                "shinagaki-lightbox-page-indicator"
            ]
            XCTAssertTrue(pageIndicator.waitForExistence(timeout: 5))
            expectation(
                for: NSPredicate(format: "value == %@", "1/2"),
                evaluatedWith: pageIndicator
            )
            waitForExpectations(timeout: 5)
            XCTAssertFalse(app.descendants(matching: .any)["circle-detail-screen"].exists)

            lightbox.swipeLeft()
            expectation(
                for: NSPredicate(format: "value == %@", "2/2"),
                evaluatedWith: pageIndicator
            )
            waitForExpectations(timeout: 5)

            let close = app.buttons["shinagaki-lightbox-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            XCTAssertTrue(lightbox.waitForNonExistence(timeout: 5))
            XCTAssertTrue(
                fixtureTitle.waitForExistence(timeout: 5),
                "The \(surface.name) long press also navigated away from Explore"
            )
            XCTAssertTrue(surfaceButton.isHittable)
        }
    }

    @MainActor
    func testExploreDetailSurvivesRemovalFromSavedOnlyResults() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-ui-testing-explore-multi-post-longpress",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()

        let fixtureTitle = app.staticTexts["explore-longpress-fixture-title"]
        XCTAssertTrue(fixtureTitle.waitForExistence(timeout: 10))
        app.buttons["explore-longpress-surface-list"].tap()

        let result = app.descendants(matching: .any)["explore-list-circle-10802055"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()

        let detail = app.staticTexts["explore-filtered-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let remove = app.buttons["explore-filtered-detail-remove-result"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()

        XCTAssertTrue(
            detail.waitForExistence(timeout: 5),
            "Filtering out the selected circle replaced its detail with an empty page"
        )
        XCTAssertTrue(detail.isHittable)
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(fixtureTitle.waitForExistence(timeout: 5))
        XCTAssertFalse(result.exists)
    }

    @MainActor
    func testDemoExploreGalleryLongPressOpensLightboxWithoutNavigating() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(exploreTab.waitForExistence(timeout: 30))
        exploreTab.tap()

        if app.descendants(matching: .any)["explore-zoom-onboarding"]
            .waitForExistence(timeout: 2)
        {
            app.buttons["Got it"].tap()
        }

        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 15))
        let firstCircle = gallery.cells.element(boundBy: 0)
        XCTAssertTrue(firstCircle.waitForExistence(timeout: 5))

        firstCircle.press(forDuration: 0.7)

        let lightbox = app.scrollViews["shinagaki-lightbox"]
        XCTAssertTrue(lightbox.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["circle-detail-screen"].exists)

        let close = app.buttons["shinagaki-lightbox-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(lightbox.waitForNonExistence(timeout: 5))

        firstCircle.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["circle-detail-screen"]
                .waitForExistence(timeout: 10)
        )
    }

    /// Popular tags come from catalog enrichment, which the demo catalog
    /// does not have. This test needs a signed-in, downloaded catalog.
    @MainActor
    func testCatalogExplorePopularTagsSupportMultipleSelection() throws {
        let app = XCUIApplication()
        app.launch()

        let eventDayBannerOnMap = app.buttons["global-event-day-banner"]
        guard eventDayBannerOnMap.waitForExistence(timeout: 20),
              !eventDayBannerOnMap.label.hasSuffix(", Demo")
        else {
            throw XCTSkip("A signed-in account and a downloaded catalog are required.")
        }

        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(exploreTab.exists)
        exploreTab.tap()

        let filterButton = app.buttons["explore-filter-button"]
        XCTAssertTrue(filterButton.waitForExistence(timeout: 5))

        let cloud = app.otherElements["explore-discovery-cloud"]
        XCTAssertTrue(cloud.waitForExistence(timeout: 20))
        let eventDayBanner = app.buttons["global-event-day-toolbar-button"]
        // The system search field of the navigation bar.
        let searchField = app.searchFields["Search circles, creators, tags"]
        XCTAssertTrue(eventDayBanner.exists)
        XCTAssertTrue(searchField.exists)
        XCTAssertEqual(
            eventDayBanner.frame.midY,
            filterButton.frame.midY,
            accuracy: 4,
            "The event/day selector should share Explore's navigation toolbar."
        )

        let terms = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "explore-discovery-term-")
        )
        let firstTerm = terms.element(boundBy: 0)
        let secondTerm = terms.element(boundBy: 1)
        XCTAssertTrue(firstTerm.waitForExistence(timeout: 20))
        XCTAssertTrue(secondTerm.exists)

        firstTerm.tap()
        secondTerm.tap()

        XCTAssertTrue(app.buttons["explore-discovery-match-mode"].waitForExistence(timeout: 5))
        expectation(
            for: NSPredicate(format: "value == %@", "2 active"),
            evaluatedWith: app.buttons["explore-filter-button"]
        )
        waitForExpectations(timeout: 5)
        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertEqual(
            firstTerm.frame.minX,
            gallery.frame.minX + 16,
            accuracy: 2,
            "The gallery header should align its discovery content with the circle-card inset."
        )
        XCTAssertEqual(gallery.frame.maxY, app.windows.firstMatch.frame.maxY, accuracy: 1)

        // The tags scroll away with the gallery; the event and day stay in
        // the navigation bar.
        gallery.swipeUp()
        expectation(
            for: NSPredicate(format: "hittable == false"),
            evaluatedWith: cloud
        )
        waitForExpectations(timeout: 5)
        XCTAssertTrue(eventDayBanner.isHittable)

        gallery.swipeDown(velocity: .fast)
        expectation(
            for: NSPredicate(format: "hittable == true"),
            evaluatedWith: cloud
        )
        waitForExpectations(timeout: 5)
        XCTAssertTrue(filterButton.isHittable)

        app.buttons["explore-view-options-button"].tap()
        let listLayout = menuItem(titled: "List", in: app)
        XCTAssertTrue(listLayout.waitForExistence(timeout: 5))
        listLayout.tap()
        let list = app.scrollViews["explore-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(list.frame.maxY, app.windows.firstMatch.frame.maxY, accuracy: 1)
        XCTAssertTrue(eventDayBanner.isHittable)
        XCTAssertTrue(cloud.isHittable, "The list keeps the selected tags above its rows")
        takeScreenshot(named: "Explore-Discovery-Cloud-Multiple-Interests")
    }

    @MainActor
    func testDemoExploreAdaptsGalleryDensityAcrossRotation() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(exploreTab.waitForExistence(timeout: 30))
        exploreTab.tap()

        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 15))
        XCTAssertEqual(
            gallery.value as? String,
            expectedInitialGalleryColumns(for: app)
        )

        XCUIDevice.shared.orientation = .landscapeLeft
        expectation(
            for: NSPredicate(
                format: "value == %@",
                expectedInitialGalleryColumns(forWidth: max(app.frame.width, app.frame.height))
            ),
            evaluatedWith: gallery
        )
        waitForExpectations(timeout: 8)

        XCTAssertTrue(app.buttons["global-event-day-toolbar-button"].isHittable)
        XCTAssertTrue(app.buttons["explore-filter-button"].isHittable)
        takeScreenshot(named: "Explore-iPad-Landscape-Adaptive")
    }

    /// The demo catalog has no tags. Explore must not show the Popular tags
    /// section or its loading skeleton for it.
    @MainActor
    func testDemoExploreWithoutTagsShowsNoPopularTags() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let exploreTab = app.buttons["Explore"].firstMatch
        XCTAssertTrue(exploreTab.waitForExistence(timeout: 30))
        exploreTab.tap()

        let gallery = app.collectionViews["explore-gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 15))
        XCTAssertTrue(gallery.cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["explore-discovery-cloud"].exists)
        XCTAssertFalse(app.otherElements["explore-discovery-loading"].exists)
        takeScreenshot(named: "Explore-Without-Tags")
    }

    @MainActor
    func testC104DemoMapSupportsSearchZoomAndSelection() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["global-event-day-banner"].exists)
        XCTAssertTrue(app.buttons["map-venue-selector"].exists)
        XCTAssertTrue(app.buttons["map-search-button"].exists)
        selectEast123(in: app)

        app.buttons["map-search-button"].tap()
        let searchField = app.textFields["map-search-field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 2))
        searchField.typeText("PALE LIGHT")
        let searchSummary = app.staticTexts["map-search-summary"]
        XCTAssertTrue(searchSummary.waitForExistence(timeout: 5))
        expectation(
            for: NSPredicate(format: "label != %@", "0 matching circles"),
            evaluatedWith: searchSummary
        )
        waitForExpectations(timeout: 15)

        app.buttons["map-genre-button"].tap()
        XCTAssertEqual(app.buttons["map-genre-button"].label, "Hide genre overlay")
        XCTAssertTrue(app.buttons["map-legend-toggle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["map-legend-items"].waitForExistence(timeout: 30))
        app.buttons["map-search-button"].tap()
        let legendToggle = app.buttons["map-legend-toggle"]
        legendToggle.tap()
        XCTAssertFalse(app.scrollViews["map-legend-items"].waitForExistence(timeout: 1))

        map.pinch(withScale: 5, velocity: 2)
        let tableOffsets = [
            CGVector(dx: 0.25, dy: 0.52),
            CGVector(dx: 0.35, dy: 0.58),
            CGVector(dx: 0.75, dy: 0.52),
            CGVector(dx: 0.65, dy: 0.58),
        ]
        for offset in tableOffsets where !app.staticTexts["Circle details"].exists {
            map.coordinate(withNormalizedOffset: offset).tap()
            _ = app.staticTexts["Circle details"].waitForExistence(timeout: 2)
        }
        XCTAssertTrue(app.staticTexts["Circle details"].waitForExistence(timeout: 5))

        XCTAssertFalse(app.buttons["map-bookmark-button"].exists)
        XCTAssertTrue(app.buttons["map-circle-artwork-a"].waitForExistence(timeout: 3))
        app.buttons["map-circle-sheet-close"].tap()

        // C104 uses the real campus-to-table scale ratio; reaching circle-cut
        // detail requires substantially more zoom than the old tiny fixture.
        for _ in 0..<2 {
            map.pinch(withScale: 5, velocity: 2)
        }
        let artworkLoaded = NSPredicate(
            format: "value MATCHES %@",
            ".*[1-9][0-9]* circle images.*"
        )
        expectation(for: artworkLoaded, evaluatedWith: map)
        waitForExpectations(timeout: 15)
    }

    @MainActor
    func testDemoMapCircleSearchUsesStructuredTableLocation() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        XCTAssertTrue(app.otherElements["unified-map-canvas"].waitForExistence(timeout: 30))
        selectEast123(in: app)

        app.buttons["map-search-button"].tap()
        let textSearchField = app.textFields["map-search-field"]
        XCTAssertTrue(textSearchField.waitForExistence(timeout: 3))
        // Search offers the Go to Space flow: day, hall, block, number.
        let goToSpace = app.buttons["map-go-to-space-button"]
        XCTAssertTrue(goToSpace.exists)
        goToSpace.tap()

        let dayPicker = app.segmentedControls["find-table-day-picker"]
        XCTAssertTrue(dayPicker.waitForExistence(timeout: 5))
        dayPicker.buttons["Day 1"].tap()

        let venue = app.buttons["find-table-venue-1"]
        XCTAssertTrue(venue.waitForExistence(timeout: 10))
        makeHittable(venue, in: app)
        venue.tap()

        let character = app.buttons["find-table-character-シ"]
        XCTAssertTrue(character.waitForExistence(timeout: 5))
        makeHittable(character, in: app)
        character.tap()

        let digit = app.buttons["find-table-digit-1"]
        XCTAssertTrue(digit.waitForExistence(timeout: 5))
        makeHittable(digit, in: app)
        digit.tap()

        let showCircle = app.buttons["find-table-show"]
        XCTAssertTrue(showCircle.isEnabled)
        showCircle.tap()

        XCTAssertTrue(app.staticTexts["Circle details"].waitForExistence(timeout: 10))
        let address = app.buttons["map-circle-address-copy"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        XCTAssertTrue(address.label.contains("シ01"))
    }

    /// C104 has no gate or cosplay data, so the menu offers two quick views
    /// and three layers. The button's value names the quick view that the
    /// visible layers match, or counts the layers of a custom mix.
    @MainActor
    func testDemoMapLayerMenuOffersBehaviorBasedViews() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        XCTAssertTrue(app.otherElements["unified-map-canvas"].waitForExistence(timeout: 30))
        let layerButton = app.buttons["map-layer-button"]
        XCTAssertTrue(layerButton.waitForExistence(timeout: 5))
        // Every layer with data is the On-site view.
        XCTAssertEqual(layerButton.value as? String, "On-site")

        layerButton.tap()
        let beforeArrival = menuItem(titled: "Before arrival", in: app)
        XCTAssertTrue(beforeArrival.waitForExistence(timeout: 5))
        XCTAssertFalse(menuItem(titled: "Arrival", in: app).exists)
        XCTAssertFalse(menuItem(titled: "Gates & Tickets", in: app).isEnabled)
        beforeArrival.tap()
        expectLayerValue("Before arrival", of: layerButton)
        takeScreenshot(named: "Map-Layers-Before-Arrival")

        layerButton.tap()
        let foodAndRestrooms = menuItem(titled: "Food & Restrooms", in: app)
        XCTAssertTrue(foodAndRestrooms.waitForExistence(timeout: 5))
        foodAndRestrooms.tap()
        expectLayerValue("1 of 3 shown", of: layerButton)

        layerButton.tap()
        let onSite = menuItem(titled: "On-site", in: app)
        XCTAssertTrue(onSite.waitForExistence(timeout: 5))
        onSite.tap()
        expectLayerValue("On-site", of: layerButton)
        takeScreenshot(named: "Map-Layers-On-Site")

        layerButton.tap()
        let hideAll = menuItem(titled: "Hide All Layers", in: app)
        XCTAssertTrue(hideAll.waitForExistence(timeout: 5))
        hideAll.tap()
        expectLayerValue("0 of 3 shown", of: layerButton)

        layerButton.tap()
        let showAll = menuItem(titled: "Show All Layers", in: app)
        XCTAssertTrue(showAll.waitForExistence(timeout: 5))
        showAll.tap()
        expectLayerValue("On-site", of: layerButton)
    }

    /// A menu item reads its title, then its caption: "On-site, Food, info,
    /// stairs, and cosplay".
    @MainActor
    private func menuItem(titled title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, "\(title), ")
        ).firstMatch
    }

    @MainActor
    private func expectLayerValue(_ value: String, of layerButton: XCUIElement) {
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: layerButton)
        waitForExpectations(timeout: 3)
    }

    @MainActor
    func testDemoEastHallServicesRemainVisibleAtDetailedZoom() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        selectEast123(in: app)

        let layerButton = app.buttons["map-layer-button"]
        XCTAssertTrue(layerButton.waitForExistence(timeout: 5))
        layerButton.tap()
        let onSite = menuItem(titled: "On-site", in: app)
        XCTAssertTrue(onSite.waitForExistence(timeout: 5))
        onSite.tap()
        expectLayerValue("On-site", of: layerButton)

        map.pinch(withScale: 4.5, velocity: 2)
        takeScreenshot(named: "East-1-Services-Detailed-Zoom")

        XCTAssertTrue(map.exists)
        XCTAssertFalse(app.staticTexts["Map unavailable"].exists)
    }

    @MainActor
    func testC104DemoGenreOverlayLoadsAtVenueScale() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launchArguments.append("-cominavi-ui-testing-rotated-camera")
        app.launch()

        XCTAssertTrue(app.otherElements["unified-map-canvas"].waitForExistence(timeout: 30))
        selectEast123(in: app)

        let genreButton = app.buttons["map-genre-button"]
        XCTAssertTrue(genreButton.waitForExistence(timeout: 5))
        genreButton.tap()

        XCTAssertEqual(genreButton.label, "Hide genre overlay")
        let legendToggle = app.buttons["map-legend-toggle"]
        let legendItems = app.scrollViews["map-legend-items"]
        let compass = app.buttons["map-compass-button"]
        let attribution = app.buttons["map-data-attribution-button"]
        let whereAmI = app.buttons["where-am-i-button"]
        XCTAssertTrue(legendToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(legendItems.waitForExistence(timeout: 30))
        XCTAssertTrue(compass.waitForExistence(timeout: 5))
        XCTAssertTrue(attribution.exists)
        XCTAssertTrue(whereAmI.exists)
        // The legend shares the trailing edge of the location button, the
        // last control of the bottom row.
        XCTAssertEqual(legendToggle.frame.maxX, whereAmI.frame.maxX, accuracy: 1)
        XCTAssertEqual(legendItems.frame.maxX, whereAmI.frame.maxX, accuracy: 1)
        XCTAssertEqual(compass.frame.midY, whereAmI.frame.midY, accuracy: 1)
        XCTAssertEqual(compass.frame.maxX, whereAmI.frame.minX - 8, accuracy: 2)
        XCTAssertEqual(attribution.frame.maxX, compass.frame.minX - 8, accuracy: 2)
        takeScreenshot(named: "C104-Genre-Overlay-Venue-Scale")
    }

    @MainActor
    func testC104DemoMapCameraCommitsPanAndZoom() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        // The canvas reports camera and heading numbers only with this.
        app.launchArguments.append("-cominavi-ui-testing-map-diagnostics")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        selectEast123(in: app)
        let compass = app.buttons["map-compass-button"]
        XCTAssertTrue(compass.waitForExistence(timeout: 3))
        XCTAssertFalse((map.value as? String)?.contains("bearing 0.0 degrees") == true)
        compass.tap()
        expectation(
            for: NSPredicate(format: "value CONTAINS %@", "bearing 0.0 degrees"),
            evaluatedWith: map
        )
        waitForExpectations(timeout: 3)

        let initialValue = try XCTUnwrap(map.value as? String)
        XCTAssertTrue(initialValue.contains("camera offset"))

        map.pinch(withScale: 2.5, velocity: 1.5)
        expectation(
            for: NSPredicate(format: "value != %@", initialValue),
            evaluatedWith: map
        )
        waitForExpectations(timeout: 5)
        let zoomedValue = try XCTUnwrap(map.value as? String)

        let dragStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.62))
        let dragEnd = map.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.38))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
        expectation(
            for: NSPredicate(format: "value != %@", zoomedValue),
            evaluatedWith: map
        )
        waitForExpectations(timeout: 5)

        let pannedValue = try XCTUnwrap(map.value as? String)
        XCTAssertNotEqual(pannedValue, zoomedValue)
        XCTAssertTrue(pannedValue.contains("bearing"))
        takeScreenshot(named: "Map-Camera-Pan-Zoom")
    }

    @MainActor
    func testComiNaviMapIconsRenderAtFacilityScale() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        app.launch()

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        selectEast123(in: app)

        let initialValue = try XCTUnwrap(map.value as? String)
        map.pinch(withScale: 4, velocity: 1.5)
        expectation(
            for: NSPredicate(format: "value != %@", initialValue),
            evaluatedWith: map
        )
        waitForExpectations(timeout: 5)

        XCTAssertFalse(app.staticTexts["Map unavailable"].exists)
        takeScreenshot(named: "ComiNavi-Map-Icons-Facility-Scale")
    }

    @MainActor
    func testC104DemoCampusLoadsAndDrillsIntoVenue() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        // The canvas reports camera and heading numbers only with this.
        app.launchArguments.append("-cominavi-ui-testing-map-diagnostics")
        app.launch()

        // `campus-map-canvas` only marks the campus scope. The canvas itself,
        // `unified-map-canvas`, reports the scene and camera as its value.
        let campus = app.otherElements["campus-map-canvas"]
        XCTAssertTrue(campus.waitForExistence(timeout: 30))
        let unifiedMap = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(unifiedMap.waitForExistence(timeout: 5))
        XCTAssertTrue((unifiedMap.value as? String)?.contains("4 venues") == true)
        XCTAssertFalse(app.buttons["map-legend-toggle"].exists)
        let attribution = app.buttons["map-data-attribution-button"]
        XCTAssertTrue(attribution.exists)
        XCTAssertTrue((attribution.value as? String)?.contains("OpenStreetMap US") == true)
        takeScreenshot(named: "C104-Campus-Corridors")

        let initialCameraValue = try XCTUnwrap(unifiedMap.value as? String)
        unifiedMap.pinch(withScale: 2, velocity: 1)
        expectation(
            for: NSPredicate(format: "value != %@", initialCameraValue),
            evaluatedWith: unifiedMap
        )
        waitForExpectations(timeout: 5)

        let zoomedCameraValue = try XCTUnwrap(unifiedMap.value as? String)
        unifiedMap.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.4))
            .press(
                forDuration: 0.05,
                thenDragTo: unifiedMap.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
            )
        expectation(
            for: NSPredicate(format: "value != %@", zoomedCameraValue),
            evaluatedWith: unifiedMap
        )
        waitForExpectations(timeout: 5)
        XCTAssertTrue(campus.exists, "Panning the campus must stay in the campus scope")
        XCTAssertTrue(app.buttons["map-venue-selector"].label.contains("Campus"))

        selectEast123(in: app)
        XCTAssertTrue(unifiedMap.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["map-venue-selector"].label, "East 1–3")
        app.buttons["map-genre-button"].tap()
        let legendToggle = app.buttons["map-legend-toggle"]
        XCTAssertTrue(legendToggle.waitForExistence(timeout: 5))
        let legendItems = app.scrollViews["map-legend-items"]
        XCTAssertTrue(legendItems.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Genre overlay"].exists)
        takeScreenshot(named: "C104-Authored-Area-Labels")
    }

    @MainActor
    func testC104DemoEast456UsesAuthoredImageRotation() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        // The canvas reports camera and heading numbers only with this.
        app.launchArguments.append("-cominavi-ui-testing-map-diagnostics")
        app.launch()

        XCTAssertTrue(app.otherElements["campus-map-canvas"].waitForExistence(timeout: 30))
        selectVenue(catalogName: "東456", hallName: "East 4–6", in: app)

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertTrue((map.value as? String)?.contains("bearing") == true)
        takeScreenshot(named: "C104-East456-Image-Orientation")
    }

    @MainActor
    func testLocationModeMenuOffersManualCompassAndWarnsBeforeGPS() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-demo-data",
            "-cominavi-ui-testing-map-diagnostics",
            "-cominavi-ui-testing-where-am-i",
            "-cominavi-ui-testing-show-gps-location-warning",
            "-cominavi-ui-testing-live-gps-update",
        ]
        app.launch()

        let entryButton = app.buttons["where-am-i-button"]
        XCTAssertTrue(entryButton.waitForExistence(timeout: 30))
        openLocationOptions(entryButton)

        XCTAssertTrue(menuItem(titled: "Manual Mode", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(menuItem(titled: "GPS Mode", in: app).exists)
        let compassToggle = menuItem(titled: "Show Compass Overlay", in: app)
        XCTAssertTrue(compassToggle.exists)
        compassToggle.tap()

        let overlay = app.otherElements["manual-compass-overlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 3))
        XCTAssertEqual(overlay.value as? String, "72°")

        openLocationOptions(entryButton)
        let gpsMode = menuItem(titled: "GPS Mode", in: app)
        XCTAssertTrue(gpsMode.waitForExistence(timeout: 3))
        gpsMode.tap()

        let warning = app.alerts["GPS works best outdoors"]
        XCTAssertTrue(warning.waitForExistence(timeout: 3))
        XCTAssertTrue(
            warning.staticTexts[
                "GPS locations may be inaccurate inside the venue, but can help you orient yourself outdoors."
            ].exists
        )
        warning.buttons["Cancel"].firstMatch.tap()

        openLocationOptions(entryButton)
        XCTAssertTrue(gpsMode.waitForExistence(timeout: 3))
        gpsMode.tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 3))
        warning.buttons["Use GPS Mode"].firstMatch.tap()

        // The simulated GPS reading moves 4 s after GPS mode starts, so read
        // the first fix before anything else.
        let map = app.otherElements["unified-map-canvas"]
        let initialHeading = NSPredicate(format: "value CONTAINS %@", "user heading 72 degrees")
        expectation(for: initialHeading, evaluatedWith: map)
        waitForExpectations(timeout: 3)
        let currentLocationButton = app.buttons["current-location-button"]
        XCTAssertTrue(currentLocationButton.exists)
        let initialLocationLabel = currentLocationButton.label
        XCTAssertTrue(initialLocationLabel.contains("You are near"))
        XCTAssertTrue((map.value as? String)?.contains("user location") == true)
        XCTAssertFalse(overlay.exists)
        let updatedHeading = NSPredicate(format: "value CONTAINS %@", "user heading 144 degrees")
        expectation(for: updatedHeading, evaluatedWith: map)
        waitForExpectations(timeout: 8)
        let updatedLocation = NSPredicate(format: "label != %@", initialLocationLabel)
        expectation(for: updatedLocation, evaluatedWith: currentLocationButton)
        waitForExpectations(timeout: 3)

        // Switching back to manual keeps the located position; the picker
        // opens only from "Set My Location…".
        openLocationOptions(currentLocationButton)
        let manualMode = menuItem(titled: "Manual Mode", in: app)
        XCTAssertTrue(manualMode.waitForExistence(timeout: 3))
        manualMode.tap()
        expectation(
            for: NSPredicate(format: "value == %@", "Manual Mode"),
            evaluatedWith: currentLocationButton
        )
        waitForExpectations(timeout: 3)

        openLocationOptions(currentLocationButton)
        XCTAssertTrue(gpsMode.waitForExistence(timeout: 3))
        gpsMode.tap()
        XCTAssertFalse(warning.waitForExistence(timeout: 1))
    }

    @MainActor
    func testDeniedGPSPermissionOffersManualRecovery() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-cominavi-demo-data",
            "-cominavi-ui-testing-location-denied",
            "-cominavi-ui-testing-show-gps-location-warning",
        ]
        app.launch()

        let entryButton = app.buttons["where-am-i-button"]
        XCTAssertTrue(entryButton.waitForExistence(timeout: 30))
        openLocationOptions(entryButton)
        let gpsMode = menuItem(titled: "GPS Mode", in: app)
        XCTAssertTrue(gpsMode.waitForExistence(timeout: 3))
        gpsMode.tap()
        let warning = app.alerts["GPS works best outdoors"]
        XCTAssertTrue(warning.waitForExistence(timeout: 3))
        warning.buttons["Use GPS Mode"].firstMatch.tap()

        let permissionTitle = app.staticTexts["Location Access Is Off"]
        let openSettings = app.buttons["gps-location-permission-settings"]
        let manualRecovery = app.buttons["gps-location-permission-manual"]
        XCTAssertTrue(permissionTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(openSettings.exists)
        XCTAssertTrue(manualRecovery.exists)
        manualRecovery.tap()
        XCTAssertTrue(app.buttons["where-am-i-venue-1"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testManualWhereAmIPlacesAUserMarkerWithoutSensorHeading() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-demo-data")
        // The canvas reports camera and heading numbers only with this.
        app.launchArguments.append("-cominavi-ui-testing-map-diagnostics")
        app.launchArguments.append("-cominavi-ui-testing-where-am-i")
        app.launch()

        // In manual mode with no position yet, a tap opens the picker.
        let entryButton = app.buttons["where-am-i-button"]
        XCTAssertTrue(entryButton.waitForExistence(timeout: 30))
        entryButton.tap()

        let eastVenue = app.buttons["where-am-i-venue-1"]
        XCTAssertTrue(eastVenue.waitForExistence(timeout: 5))
        makeHittable(eastVenue, in: app)
        takeScreenshot(named: "WhereAmI-Venue")
        eastVenue.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let characterSearchButton = app.buttons["where-am-i-character-search-button"]
        XCTAssertTrue(characterSearchButton.waitForExistence(timeout: 3))
        characterSearchButton.tap()
        let characterSearchField = app.textFields["where-am-i-character-search-field"]
        XCTAssertTrue(characterSearchField.waitForExistence(timeout: 3))
        characterSearchField.typeText("shi")

        let character = app.buttons["where-am-i-character-シ"]
        XCTAssertTrue(character.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["where-am-i-character-ア"].exists)
        makeHittable(character, in: app)
        takeScreenshot(named: "WhereAmI-Character")
        character.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let digitNine = app.buttons["where-am-i-digit-9"]
        makeHittable(digitNine, in: app)
        digitNine.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        digitNine.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["where-am-i-number-error"].waitForExistence(timeout: 2))
        takeScreenshot(named: "WhereAmI-Number-OutOfBounds")
        app.buttons["where-am-i-clear"].tap()

        let digitOne = app.buttons["where-am-i-digit-1"]
        makeHittable(digitOne, in: app)
        digitOne.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let locate = app.buttons["where-am-i-locate"]
        XCTAssertTrue(locate.isEnabled)
        takeScreenshot(named: "WhereAmI-Number")
        locate.tap()

        let spaceCode = app.staticTexts["current-location-space-code"]
        XCTAssertTrue(spaceCode.waitForExistence(timeout: 5))
        // The short address leads with the hall.
        XCTAssertEqual(spaceCode.label, "East シ01")
        XCTAssertTrue(app.buttons["current-location-update"].exists)
        XCTAssertFalse(app.buttons["current-location-share"].exists)
        takeScreenshot(named: "WhereAmI-Located")
        app.buttons["current-location-copy"].tap()
        XCTAssertEqual(app.buttons["current-location-copy"].label, "Copied")
        let close = app.buttons["current-location-close"]
        close.tap()
        expectation(
            for: NSPredicate(format: "exists == false"),
            evaluatedWith: close
        )
        waitForExpectations(timeout: 3)

        let map = app.otherElements["unified-map-canvas"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        let userPositioned = NSPredicate(format: "value CONTAINS %@", "user location シ01")
        expectation(for: userPositioned, evaluatedWith: map)
        waitForExpectations(timeout: 5)
        XCTAssertFalse((map.value as? String)?.contains("user heading") == true)
        let currentLocationButton = app.buttons["current-location-button"]
        XCTAssertTrue(currentLocationButton.exists)
        XCTAssertFalse(app.buttons["banner-update-location"].exists)
        XCTAssertEqual(
            currentLocationButton.frame.width,
            currentLocationButton.frame.height,
            accuracy: 2
        )
        takeScreenshot(named: "WhereAmI-Map-Focused")

        // The destination pin appears only after a space is pinned: Go to
        // Space opens the circle sheet, which pins it.
        let destinationEntry = app.buttons["find-table-button"]
        XCTAssertFalse(destinationEntry.exists)
        app.buttons["map-search-button"].tap()
        let goToSpace = app.buttons["map-go-to-space-button"]
        XCTAssertTrue(goToSpace.waitForExistence(timeout: 3))
        goToSpace.tap()

        let destinationVenue = app.buttons["find-table-venue-1"]
        XCTAssertTrue(destinationVenue.waitForExistence(timeout: 5))
        makeHittable(destinationVenue, in: app)
        destinationVenue.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let destinationCharacter = app.buttons["find-table-character-ア"]
        XCTAssertTrue(destinationCharacter.waitForExistence(timeout: 5))
        makeHittable(destinationCharacter, in: app)
        destinationCharacter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let destinationNumber = app.buttons["find-table-digit-2"]
        XCTAssertTrue(destinationNumber.waitForExistence(timeout: 5))
        makeHittable(destinationNumber, in: app)
        destinationNumber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let showOnMap = app.buttons["find-table-show"]
        XCTAssertTrue(showOnMap.isEnabled)
        showOnMap.tap()

        let pin = app.buttons["map-circle-pin-destination"]
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        makeHittable(pin, in: app)
        pin.tap()
        XCTAssertTrue(destinationEntry.waitForExistence(timeout: 5))

        expectation(
            for: NSPredicate(format: "label CONTAINS %@", "ア02"),
            evaluatedWith: destinationEntry
        )
        waitForExpectations(timeout: 5)
        let destinationOnMap = NSPredicate(format: "value CONTAINS %@", "destination ア02")
        expectation(for: destinationOnMap, evaluatedWith: map)
        waitForExpectations(timeout: 5)
        takeScreenshot(named: "FindTable-Pinned")

        destinationEntry.tap()
        XCTAssertTrue(app.buttons["clear-destination-button"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["copy-destination-button"].exists)
    }

    @MainActor
    func testAuthenticatedCatalogSearchBuildsDerivedIndex() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-circlems-data")
        app.launchArguments.append("-cominavi-ui-testing-map-index-probe")
        app.launch()

        let searchButton = app.buttons["map-search-button"]
        guard searchButton.waitForExistence(timeout: 12) else {
            throw XCTSkip("A saved Circle.ms login and downloaded catalog are required.")
        }

        searchButton.tap()
        let searchField = app.textFields["map-search-field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        // C108's testing catalog contains compatibility placeholders such as
        // "1日目東ア01a" rather than production circle names.
        searchField.typeText("1日目")

        let summary = app.staticTexts["map-search-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        XCTAssertNotEqual(summary.label, "0 matching circles")
    }

    @MainActor
    func testAuthenticatedCatalogPickerDiscoversAndSwitchesEvents() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-cominavi-circlems-data")
        app.launch()

        let selector = app.buttons["global-event-day-banner"]
        guard selector.waitForExistence(timeout: 20) else {
            throw XCTSkip("A saved Circle.ms login and downloaded catalog are required.")
        }

        selector.tap()
        XCTAssertTrue(app.otherElements["catalog-event-day-sheet"].waitForExistence(timeout: 3))
        app.buttons["catalog-event-selection-link"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["catalog-event-selection-page"]
                .waitForExistence(timeout: 3)
        )
        let newestEvent = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Comic Market 108")
        ).firstMatch
        let oldestEvent = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Comic Market 100")
        ).firstMatch
        XCTAssertTrue(newestEvent.exists)
        XCTAssertTrue(oldestEvent.exists)

        let originalCatalogLabel = selector.label
        let alternateEventName =
            originalCatalogLabel.contains("108")
            ? "Comic Market 104"
            : "Comic Market 108"
        let alternateEvent = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", alternateEventName)
        ).firstMatch
        XCTAssertTrue(alternateEvent.exists)
        alternateEvent.tap()

        expectation(
            for: NSPredicate(format: "selected == true"),
            evaluatedWith: alternateEvent
        )
        waitForExpectations(timeout: 30)
        XCTAssertTrue(app.buttons["global-day-1"].waitForExistence(timeout: 30))
        app.buttons["catalog-settings-done"].tap()
        XCTAssertTrue(
            selector.label.contains(
                alternateEventName.replacingOccurrences(of: "Comic Market ", with: "C")))

        // Leave the user's simulator on the newest currently supported catalog.
        if alternateEventName != "Comic Market 108" {
            selector.tap()
            app.buttons["catalog-event-selection-link"].tap()
            let event108 = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", "Comic Market 108")
            ).firstMatch
            XCTAssertTrue(event108.waitForExistence(timeout: 3))
            event108.tap()
            expectation(
                for: NSPredicate(format: "selected == true"),
                evaluatedWith: event108
            )
            waitForExpectations(timeout: 30)
            app.buttons["catalog-settings-done"].tap()
            XCTAssertTrue(selector.label.contains("C108"))
        }
    }

    @MainActor
    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    @MainActor
    private func takeScreenshot(named name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The gallery runs under the tab bar, so a pinch over its whole frame
    /// puts a finger on a tab. Pinch over the circle in its middle instead.
    @MainActor
    private func galleryCell(nearMiddleOf gallery: XCUIElement) -> XCUIElement {
        let middle = CGPoint(x: gallery.frame.midX, y: gallery.frame.midY)
        return gallery.cells.allElementsBoundByIndex.first { $0.frame.contains(middle) } ?? gallery
    }

    @MainActor
    private func expectedInitialGalleryColumns(for app: XCUIApplication) -> String {
        expectedInitialGalleryColumns(forWidth: app.frame.width)
    }

    private func expectedInitialGalleryColumns(forWidth width: CGFloat) -> String {
        let columns: Int
        if width >= 1_100 {
            columns = 5
        } else if width >= 700 {
            columns = 4
        } else {
            columns = 2
        }
        return "\(columns) columns"
    }

    private func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// The location button is a 44 pt square at the bottom trailing corner.
    /// The compass, when it shows, and the data attribution line up on its
    /// leading side with 8 pt gaps. The destination pin shows only after a
    /// space is pinned, so a fresh launch has none.
    /// A tap on the location button shows or finds the user; touch and hold
    /// opens the location options menu. Menu items do not export their
    /// accessibility identifiers, so tests find them by title.
    @MainActor
    private func openLocationOptions(_ button: XCUIElement) {
        button.press(forDuration: 1)
    }

    @MainActor
    private func assertBottomTrailingLocationActions(in app: XCUIApplication) {
        let whereAmI = app.buttons["where-am-i-button"]
        let compass = app.buttons["map-compass-button"]
        let attribution = app.buttons["map-data-attribution-button"]
        XCTAssertTrue(whereAmI.waitForExistence(timeout: 20))
        XCTAssertTrue(attribution.exists)
        XCTAssertFalse(app.buttons["find-table-button"].exists)

        XCTAssertGreaterThan(whereAmI.frame.midX, app.frame.midX)
        XCTAssertGreaterThan(whereAmI.frame.midY, app.frame.midY)
        XCTAssertEqual(whereAmI.frame.width, 44, accuracy: 1)
        XCTAssertEqual(whereAmI.frame.height, 44, accuracy: 1)
        var leadingNeighbor = whereAmI
        if compass.exists {
            XCTAssertEqual(compass.frame.midY, whereAmI.frame.midY, accuracy: 2)
            XCTAssertEqual(compass.frame.maxX, whereAmI.frame.minX - 8, accuracy: 2)
            leadingNeighbor = compass
        }
        XCTAssertEqual(attribution.frame.midY, whereAmI.frame.midY, accuracy: 2)
        XCTAssertEqual(attribution.frame.maxX, leadingNeighbor.frame.minX - 8, accuracy: 2)
    }

    @MainActor
    private func selectEast123(in app: XCUIApplication) {
        selectVenue(catalogName: "東123", hallName: "East 1–3", in: app)
    }

    /// Picks a hall from the venue menu. A menu item reads "East 1–3, 東123":
    /// the localized hall name, then the catalog name as its caption. The
    /// selector then shows the localized hall name.
    @MainActor
    private func selectVenue(catalogName: String, hallName: String, in app: XCUIApplication) {
        let selector = app.buttons["map-venue-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        selector.tap()
        let item = app.buttons.matching(
            NSPredicate(format: "label == %@", "\(hallName), \(catalogName)")
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        expectation(
            for: NSPredicate(format: "label == %@", hallName),
            evaluatedWith: selector
        )
        waitForExpectations(timeout: 5)
    }

    @MainActor
    private func makeHittable(_ element: XCUIElement, in app: XCUIApplication) {
        let viewport = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 100)
        for _ in 0..<12 {
            if element.exists {
                let frame = element.frame
                if element.isHittable, viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                    return
                }
            }
            app.swipeUp()
        }
        let frame = element.frame
        XCTAssertTrue(
            element.isHittable && viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
        )
    }
}
