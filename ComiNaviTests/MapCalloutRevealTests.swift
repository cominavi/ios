import XCTest

@testable import ComiNavi

/// Where the map moves a tapped place that the callout covers
/// (cominavi/cominavi#106 W2.1).
final class MapCalloutRevealTests: XCTestCase {
    private let topChrome: CGFloat = 170

    func testAPlaceUnderTheWideCardMovesToTheMiddleOfTheRoomAboveIt() throws {
        let card = CGRect(x: 16, y: 600, width: 370, height: 200)
        let target = try XCTUnwrap(
            UnifiedBigSightScene.revealTarget(for: CGPoint(x: 70, y: 640), under: card, topChrome: topChrome))
        XCTAssertEqual(target, (600 + topChrome) / 2)
    }

    func testAPlaceBesideTheCornerCardStays() {
        // An iPad: a 360 pt card at the bottom-leading corner.
        let card = CGRect(x: 24, y: 900, width: 360, height: 260)
        XCTAssertNil(UnifiedBigSightScene.revealTarget(for: CGPoint(x: 700, y: 1000), under: card, topChrome: topChrome))
        XCTAssertNotNil(UnifiedBigSightScene.revealTarget(for: CGPoint(x: 200, y: 1000), under: card, topChrome: topChrome))
    }

    func testAPlaceAboveTheCardStays() {
        let card = CGRect(x: 16, y: 600, width: 370, height: 200)
        XCTAssertNil(UnifiedBigSightScene.revealTarget(for: CGPoint(x: 70, y: 500), under: card, topChrome: topChrome))
        // Within the margin over the card's edge, the place still moves.
        XCTAssertNotNil(UnifiedBigSightScene.revealTarget(for: CGPoint(x: 70, y: 590), under: card, topChrome: topChrome))
    }

    func testALowCardMovesThePlaceAtLeastTheMarginAboveIt() throws {
        // Little room above the card: the place stands the margin above it.
        let card = CGRect(x: 16, y: 230, width: 370, height: 400)
        let target = try XCTUnwrap(
            UnifiedBigSightScene.revealTarget(for: CGPoint(x: 70, y: 300), under: card, topChrome: topChrome))
        XCTAssertEqual(target, 230 - 56)
    }
}
