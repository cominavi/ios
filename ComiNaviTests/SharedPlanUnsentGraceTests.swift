@testable import ComiNavi
import Foundation
import XCTest

/// The clock glyph waits 5 seconds online and shows at once offline (§5.3.3).
final class SharedPlanUnsentGraceTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)
    private let first = UUID()
    private let second = UUID()

    func testAChangeSentAtOnceNeverDrawsTheClock() {
        var grace = SharedPlanUnsentGrace()
        grace.update(pending: [first], now: start)
        XCTAssertFalse(grace.isLate(first, offline: false, now: start.addingTimeInterval(4.9)))
        grace.update(pending: [], now: start.addingTimeInterval(1))
        XCTAssertTrue(grace.since.isEmpty)
        XCTAssertNil(grace.nextDeadline(now: start.addingTimeInterval(1)))
    }

    func testAChangeTurnsLateAfterFiveSeconds() {
        var grace = SharedPlanUnsentGrace()
        grace.update(pending: [first], now: start)
        XCTAssertEqual(grace.nextDeadline(now: start), start.addingTimeInterval(5))
        // A later update keeps the first time it was seen.
        grace.update(pending: [first], now: start.addingTimeInterval(3))
        XCTAssertTrue(grace.isLate(first, offline: false, now: start.addingTimeInterval(5)))
        XCTAssertNil(grace.nextDeadline(now: start.addingTimeInterval(5)))
    }

    func testOfflineShowsTheClockAtOnce() {
        var grace = SharedPlanUnsentGrace()
        grace.update(pending: [first], now: start)
        XCTAssertTrue(grace.isLate(first, offline: true, now: start))
    }

    func testTheNextDeadlineIsTheEarliestEarlyChange() {
        var grace = SharedPlanUnsentGrace()
        grace.update(pending: [first], now: start)
        grace.update(pending: [first, second], now: start.addingTimeInterval(2))
        XCTAssertEqual(grace.nextDeadline(now: start.addingTimeInterval(2)), start.addingTimeInterval(5))
        XCTAssertEqual(grace.nextDeadline(now: start.addingTimeInterval(5)), start.addingTimeInterval(7))
        XCTAssertFalse(grace.isLate(second, offline: false, now: start.addingTimeInterval(6)))
    }
}
