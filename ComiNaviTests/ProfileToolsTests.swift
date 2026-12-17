@testable import ComiNavi
import UIKit
import XCTest

@MainActor
final class ProfileToolsTests: XCTestCase {
    func testChecklistTicksAreKeptPerComiket() throws {
        let suite = "checklist-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = try XCTUnwrap(ComiketChecklistCatalog.items.first)

        let summer = ComiketChecklistStore(eventNumber: 104, defaults: defaults)
        summer.setCompleted(true, for: item)

        XCTAssertTrue(ComiketChecklistStore(eventNumber: 104, defaults: defaults).isCompleted(item))
        XCTAssertFalse(ComiketChecklistStore(eventNumber: 105, defaults: defaults).isCompleted(item))
    }

    func testEveryXAccountLinkShowsTheXLogo() {
        for resource in ComiketToolboxCatalog.resources {
            // An account page, not a single post such as a bus notice.
            let isXAccount = resource.url.host() == "x.com" && resource.url.pathComponents.count == 2
            XCTAssertEqual(resource.icon == "simple-icons-x", isXAccount, resource.id)
            XCTAssertNotNil(UIImage(named: LucideIcon.assetName(for: resource.icon)), resource.id)
        }
    }

    func testAComiketIsOverOnceItsLastDayHasEndedInTokyo() throws {
        let calendar = ComiketEventReminderCatalog.tokyoCalendar
        // C104: August 11 and 12, 2024, as the catalog stores its days.
        let days = [
            DateComponents(year: 2024, month: 8, day: 11),
            DateComponents(year: 2024, month: 8, day: 12),
        ]
        func tokyo(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 8, day: day, hour: hour)))
        }

        XCTAssertFalse(ComiketToolboxEdition.hasEnded(days: days, now: try tokyo(10, 12)), "before")
        XCTAssertFalse(ComiketToolboxEdition.hasEnded(days: days, now: try tokyo(12, 23)), "the last day")
        XCTAssertTrue(ComiketToolboxEdition.hasEnded(days: days, now: try tokyo(13, 0)), "the day after")
        // Without known days, the rows that wait for notices still say so.
        XCTAssertFalse(ComiketToolboxEdition.hasEnded(days: [], now: try tokyo(13, 0)))
    }

    func testInboxSectionsAreDaysNewestFirst() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 2, hour: 14)))
        let earlierToday = now.addingTimeInterval(-3_600)
        let yesterday = now.addingTimeInterval(-86_400)
        let items = [earlierToday, yesterday, now]

        let sections = InboxDaySections.sections(items, date: { $0 }, calendar: calendar)

        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].items, [earlierToday, now])
        XCTAssertEqual(sections[1].items, [yesterday])
        XCTAssertEqual(
            InboxDaySections.title(for: sections[1].day, now: now, calendar: calendar),
            String(localized: "Yesterday", table: "Profile")
        )
    }
}
