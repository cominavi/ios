import XCTest

/// The tool cards on the Profile root are buttons that one
/// `navigationDestination` pushes from, not `NavigationLink`s; each card must
/// still open its own page, and Back must return to the cards.
final class ProfileToolCardsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEveryToolCardOpensItsPage() throws {
        let app = XCUIApplication.cominavi(
            ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger"],
            initialTab: .profile
        )
        app.launch()
        XCTAssertTrue(app.buttons["profile-account"].waitForExistence(timeout: 30))

        for id in ["profile-checklist", "profile-getting-there", "profile-official-links", "profile-favorite-map"] {
            let card = app.buttons[id]
            XCTAssertTrue(card.waitForExistence(timeout: 10), id)
            var swipes = 0
            while !card.isHittable, swipes < 6 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(card.isHittable, id)
            card.tap()

            let back = app.navigationBars.buttons["BackButton"]
            XCTAssertTrue(back.waitForExistence(timeout: 10), "\(id) did not open a page")
            back.tap()
            let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: card)
            XCTAssertEqual(XCTWaiter().wait(for: [returned], timeout: 10), .completed, "\(id): Back did not return")
        }
    }
}
