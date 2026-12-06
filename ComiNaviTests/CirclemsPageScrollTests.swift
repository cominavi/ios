@testable import ComiNavi
import XCTest

/// Where the Circle.ms page scrolls when a tap changes what it says: the
/// buttons stay under the finger while a copy runs, and the result is
/// brought on screen when it would land out of sight (profile-v2 decision 64).
final class CirclemsPageScrollTests: XCTestCase {
    private typealias Span = CirclemsPageScroll.Span

    /// About an iPhone 17 Pro screen at AX5: the status card fills the
    /// first screen, and Copy Now sits near the bottom of the second.
    private let visible = Span(top: 600, bottom: 1300)
    private let statusTop: CGFloat = 8
    private let copyNow = Span(top: 1180, bottom: 1240)

    func testACopyThatStartsKeepsCopyNowUnderTheFinger() {
        // The card gains a line for "Copying to Circle.ms…": Copy Now moves
        // down 40 pt, and the page follows it.
        let move = CirclemsPageScroll.move(
            actionsFrom: copyNow,
            to: Span(top: 1220, bottom: 1280),
            statusTop: statusTop,
            showsNewResult: false,
            visible: visible
        )
        XCTAssertEqual(move, .follow(640))
    }

    func testAResultAboveTheScreenIsScrolledIntoView() {
        // The copy ended; the headline that says so is 600 pt above the
        // screen, so the page scrolls to the top of the status card.
        let move = CirclemsPageScroll.move(
            actionsFrom: copyNow,
            to: Span(top: 1150, bottom: 1210),
            statusTop: statusTop,
            showsNewResult: true,
            visible: visible
        )
        XCTAssertEqual(move, .reveal(0))
    }

    func testAResultOfTheSameHeightIsStillScrolledIntoView() {
        let move = CirclemsPageScroll.move(
            actionsFrom: copyNow,
            to: copyNow,
            statusTop: statusTop,
            showsNewResult: true,
            visible: visible
        )
        XCTAssertEqual(move, .reveal(0))
    }

    func testTheStatusCardLeavesAMarginUnderTheBar() {
        let move = CirclemsPageScroll.move(
            actionsFrom: Span(top: 2180, bottom: 2240),
            to: Span(top: 2180, bottom: 2240),
            statusTop: 1000,
            showsNewResult: true,
            visible: Span(top: 1600, bottom: 2300)
        )
        XCTAssertEqual(move, .reveal(1000 - CirclemsPageScroll.margin))
    }

    func testAResultAlreadyOnScreenOnlyKeepsTheButtonsInPlace() {
        // Below accessibility sizes the card and the buttons share a screen.
        let atTop = Span(top: 0, bottom: 700)
        XCTAssertNil(CirclemsPageScroll.move(
            actionsFrom: Span(top: 360, bottom: 410),
            to: Span(top: 360, bottom: 410),
            statusTop: statusTop,
            showsNewResult: true,
            visible: atTop
        ))
        // The card grew a line; Copy Now stays put and the headline stays
        // on screen.
        XCTAssertEqual(CirclemsPageScroll.move(
            actionsFrom: Span(top: 360, bottom: 410),
            to: Span(top: 380, bottom: 430),
            statusTop: 100,
            showsNewResult: true,
            visible: Span(top: 50, bottom: 750)
        ), .follow(70))
    }

    func testKeepingTheButtonsInPlaceNeverHidesANewResult() {
        // Following Copy Now down 40 pt would push the headline, 20 pt
        // under the top of the screen, out of sight; the page follows it
        // only as far as the headline allows.
        let move = CirclemsPageScroll.move(
            actionsFrom: Span(top: 600, bottom: 660),
            to: Span(top: 640, bottom: 700),
            statusTop: 520,
            showsNewResult: true,
            visible: Span(top: 500, bottom: 1200)
        )
        XCTAssertEqual(move, .reveal(520 - CirclemsPageScroll.margin))
    }

    func testThePageStaysPutWhenThePersonScrolledAwayFromTheCard() {
        // Reading the facts further down: neither the card nor the buttons
        // are on screen, so a copy that ends in the background moves nothing.
        XCTAssertNil(CirclemsPageScroll.move(
            actionsFrom: copyNow,
            to: Span(top: 1150, bottom: 1210),
            statusTop: statusTop,
            showsNewResult: true,
            visible: Span(top: 1400, bottom: 2100)
        ))
    }

    func testARevealOnlyScrollsAsFarAsItNeeds() {
        let screen = Span(top: 500, bottom: 1200)
        XCTAssertNil(CirclemsPageScroll.offset(revealing: Span(top: 600, bottom: 700), visible: screen))
        // Above the screen: its top comes under the bar.
        XCTAssertEqual(
            CirclemsPageScroll.offset(revealing: Span(top: 200, bottom: 280), visible: screen),
            200 - CirclemsPageScroll.margin
        )
        // Below the screen: its bottom comes over the bottom edge.
        XCTAssertEqual(
            CirclemsPageScroll.offset(revealing: Span(top: 1180, bottom: 1260), visible: screen),
            1260 + CirclemsPageScroll.margin - 700
        )
        // Taller than the screen: its top wins.
        XCTAssertEqual(
            CirclemsPageScroll.offset(revealing: Span(top: 1100, bottom: 2000), visible: screen),
            1100 - CirclemsPageScroll.margin
        )
        // Never above the top of the page.
        XCTAssertEqual(CirclemsPageScroll.offset(revealing: Span(top: 4, bottom: 80), visible: screen), 0)
    }
}
