@testable import ComiNavi
import XCTest

/// The event-day hold follows the venue's calendar, not the device's.
final class SharedPlanEventDaySyncHoldTests: XCTestCase {
    func testEventDaysAreCountedInTheVenuesTimeZone() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let days = [11, 12].map { day in
            UFDSchema.Day(
                id: "104_\(day - 10)",
                dayIndex: day - 10,
                date: DateComponents(timeZone: tokyo, year: 2026, month: 8, day: day),
                halls: []
            )
        }
        func date(_ iso: String) throws -> Date {
            try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
        }
        // 23:30 UTC on 10 August is 08:30 on 11 August at Big Sight.
        XCTAssertTrue(SharedPlanEventDaySyncHold.isEventDay(days, at: try date("2026-08-10T23:30:00Z")))
        XCTAssertTrue(SharedPlanEventDaySyncHold.isEventDay(days, at: try date("2026-08-12T14:59:00Z")))
        // Midnight after the last day in Tokyo.
        XCTAssertFalse(SharedPlanEventDaySyncHold.isEventDay(days, at: try date("2026-08-12T15:00:00Z")))
        XCTAssertFalse(SharedPlanEventDaySyncHold.isEventDay(days, at: try date("2026-08-10T14:00:00Z")))
    }
}
