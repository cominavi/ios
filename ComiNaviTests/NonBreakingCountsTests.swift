import XCTest
@testable import ComiNavi

final class NonBreakingCountsTests: XCTestCase {
    func testJoinsTheSpacesNextToACount() {
        XCTAssertEqual(NonBreaking.counts("No buyer yet for 1 of 4"), "No buyer yet for\u{00A0}1\u{00A0}of\u{00A0}4")
        XCTAssertEqual(NonBreaking.counts("4개 중 1개 구매자 미정"), "4개 중\u{00A0}1개 구매자 미정")
    }

    func testLeavesTextWithoutCounts() {
        XCTAssertEqual(NonBreaking.counts("No buyer yet"), "No buyer yet")
    }

    @MainActor
    func testUnitJoinsEachPairOnce() {
        let once = NonBreaking.unit("新刊")
        XCTAssertEqual(once, "新\u{2060}刊")
        XCTAssertEqual(NonBreaking.unit(once), once)
        XCTAssertEqual(SharedPlanText.keepingWhole(once), once)
    }
}
