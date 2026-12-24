import XCTest
@testable import ComiNavi

/// Catalog dates are Gregorian on a phone with any calendar.
@MainActor
final class CatalogDateCalendarTests: XCTestCase {
    private static let identifiers: [Calendar.Identifier] = [
        .gregorian, .japanese, .buddhist, .republicOfChina,
    ]

    private static let days = (0 ..< 3).map { offset in
        UFDSchema.Day(
            id: "109_\(offset + 1)", dayIndex: offset + 1,
            date: DateComponents(year: 2026, month: 12, day: 29 + offset), halls: []
        )
    }

    private func tokyo(_ identifier: Calendar.Identifier) throws -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        return calendar
    }

    private func moment(_ iso: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: iso), iso)
    }

    func testTheSelectedDateIsTheSameInEachCalendar() throws {
        let expected = try moment("2026-12-30T00:00:00+09:00")
        for identifier in Self.identifiers {
            let summary = CatalogEventDaySummary(
                event: CatalogEvent(id: 240, number: 109), days: Self.days, selectedDay: 2,
                isDemo: false, calendar: try tokyo(identifier)
            )
            XCTAssertEqual(summary.selectedDate, expected, "\(identifier)")
        }
    }

    func testTheEventIsPastOnlyAfterItsLastDayInEachCalendar() throws {
        for identifier in Self.identifiers {
            func statuses(at iso: String) throws -> [CatalogEventStatus] {
                CatalogEventDaySummary(
                    event: CatalogEvent(id: 240, number: 109), days: Self.days, selectedDay: 1,
                    isDemo: false, referenceDate: try moment(iso), calendar: try tokyo(identifier)
                ).statuses
            }
            XCTAssertEqual(try statuses(at: "2026-12-31T23:00:00+09:00"), [], "\(identifier)")
            XCTAssertEqual(try statuses(at: "2027-01-01T00:30:00+09:00"), [.past], "\(identifier)")
        }
    }

    func testTheScheduledRangeIsTheSameInEachCalendar() throws {
        let range = try XCTUnwrap(CatalogEvent(id: 240, number: 109).scheduledDateRange)
        for identifier in Self.identifiers {
            let dates = try XCTUnwrap(range.dates(in: tokyo(identifier)), "\(identifier)")
            XCTAssertEqual(dates.start, try moment("2026-12-29T00:00:00+09:00"), "\(identifier)")
            XCTAssertEqual(dates.end, try moment("2026-12-31T00:00:00+09:00"), "\(identifier)")
        }
    }
}
