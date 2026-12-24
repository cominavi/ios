import XCTest
@testable import ComiNavi

/// Today's day waits for a circle page, a search or a sheet to close.
@MainActor
final class TodaysDayGateTests: XCTestCase {
    func testAReturnToAnOpenMapOrExploreShowsTheDayAtOnce() {
        for tab in [AppTab.map, .explore] {
            let gate = TodaysDayGate()
            gate.show(tab)
            gate.returnToApp(isDue: true)
            XCTAssertEqual(gate.openings, 1)
            // Later changes on the screen do not show it again.
            gate.setShowsDetail(true, in: tab)
            gate.setShowsDetail(false, in: tab)
            XCTAssertEqual(gate.openings, 1)
        }
    }

    func testAnOpenPageHoldsTheDayUntilItCloses() {
        let gate = TodaysDayGate()
        gate.show(.explore)
        gate.setShowsDetail(true, in: .explore)
        gate.returnToApp(isDue: true)
        XCTAssertEqual(gate.openings, 0)
        gate.setShowsDetail(false, in: .explore)
        XCTAssertEqual(gate.openings, 1)
    }

    func testTheDaySheetHoldsTheDayUntilItCloses() {
        let gate = TodaysDayGate()
        gate.show(.map)
        gate.setShowsDaySheet(true)
        gate.returnToApp(isDue: true)
        XCTAssertEqual(gate.openings, 0)
        gate.setShowsDaySheet(false)
        XCTAssertEqual(gate.openings, 1)
    }

    func testOtherTabsHoldTheDayUntilMapOrExploreShows() {
        let gate = TodaysDayGate()
        gate.show(.profile)
        gate.returnToApp(isDue: true)
        gate.show(.plans)
        XCTAssertEqual(gate.openings, 0)
        gate.show(.map)
        XCTAssertEqual(gate.openings, 1)
    }

    func testAPageLeftOpenInExploreDoesNotHoldTheMap() {
        let gate = TodaysDayGate()
        gate.show(.explore)
        gate.setShowsDetail(true, in: .explore)
        gate.returnToApp(isDue: true)
        XCTAssertEqual(gate.openings, 0)
        gate.show(.map)
        XCTAssertEqual(gate.openings, 1)
    }

    func testNothingWaitsWhenTheDayIsNotDueOnTheReturn() {
        let gate = TodaysDayGate()
        gate.show(.explore)
        gate.setShowsDetail(true, in: .explore)
        gate.returnToApp(isDue: false)
        gate.setShowsDetail(false, in: .explore)
        XCTAssertEqual(gate.openings, 0)
    }
}
