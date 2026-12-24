import Foundation
import XCTest

@testable import ComiNavi

/// The Toolbox edition of each Comiket: which one applies, and what the
/// C109 edition holds (notices, links, tickets, the December checklist).
@MainActor
final class ComiketToolboxEditionTests: XCTestCase {
    // MARK: Lookup

    func testC109IsTheEditionOfItsCatalogUntilTheDayAfterItsLastDay() throws {
        let before = try tokyo("2026-12-24T12:00")
        XCTAssertEqual(ComiketToolboxEdition.current(forEventNumber: 109, now: before)?.eventNumber, 109)
        // No catalog open: the newest edition that is still ahead.
        XCTAssertEqual(ComiketToolboxEdition.current(forEventNumber: nil, now: before)?.eventNumber, 109)
        // C108 ended in August; its notices and reminders are gone.
        XCTAssertNil(ComiketToolboxEdition.current(forEventNumber: 108, now: before))
        XCTAssertNil(ComiketToolboxEdition.current(forEventNumber: 110, now: before))

        let lastEvening = try tokyo("2026-12-31T23:59")
        XCTAssertEqual(ComiketToolboxEdition.current(forEventNumber: 109, now: lastEvening)?.eventNumber, 109)
        let newYear = try tokyo("2027-01-01T00:00")
        XCTAssertNil(ComiketToolboxEdition.current(forEventNumber: 109, now: newYear))
        XCTAssertNil(ComiketToolboxEdition.current(forEventNumber: nil, now: newYear))
    }

    func testC109HasThreeDaysInDecember() {
        let edition = ComiketToolboxEdition.c109
        XCTAssertEqual(
            edition.days,
            [
                ComiketToolboxEventDay(day: 1, year: 2026, month: 12, date: 29),
                ComiketToolboxEventDay(day: 2, year: 2026, month: 12, date: 30),
                ComiketToolboxEventDay(day: 3, year: 2026, month: 12, date: 31),
            ]
        )
        XCTAssertEqual(edition.season, .winter)
        XCTAssertEqual(ComiketToolboxEdition.c108.season, .summer)
        XCTAssertEqual(ComiketToolboxEdition.c108.days.count, 2)
        XCTAssertEqual(ComiketToolboxEdition.all.map(\.eventNumber), [109, 108])
    }

    func testC109MilestonesAreTheOfficialTimes() {
        let times = Dictionary(
            uniqueKeysWithValues: ComiketToolboxEdition.c109.milestones.map { ($0.kind, $0.time.label) }
        )
        XCTAssertEqual(
            times,
            [
                .reception: "08:00", .earlyEntry: "10:30", .amEntry: "11:00", .pmEntry: "12:30",
                .circleClose: "16:00", .corporateClose: "17:00",
            ]
        )
        let corporate = ComiketToolboxEdition.c109.milestones.first { $0.kind == .corporateClose }
        XCTAssertEqual(corporate?.time(onDay: 2).label, "17:00")
        XCTAssertEqual(corporate?.time(onDay: 3).label, "16:00")
        // C108 keeps the four milestones that 1.0.1 offered.
        XCTAssertEqual(
            ComiketToolboxEdition.c108.milestones.map(\.kind),
            [.earlyEntry, .amEntry, .pmEntry, .circleClose]
        )
    }

    func testClockTimeReadsOnlyRealTimes() {
        XCTAssertEqual(ComiketClockTime("08:05"), ComiketClockTime(8, 5))
        XCTAssertEqual(ComiketClockTime("12:30")?.label, "12:30")
        XCTAssertNil(ComiketClockTime("24:00"))
        XCTAssertNil(ComiketClockTime("8:00"))
        XCTAssertNil(ComiketClockTime("noon"))
        XCTAssertLessThan(ComiketClockTime(10, 30), ComiketClockTime(11))
    }

    // MARK: Links

    func testC109LinksReplaceTheC108LinksAndLeaveOutTheSummerOnes() {
        let ids = Set(ComiketToolboxCatalog.sections(for: .c109).flatMap(\.resources).map(\.id))

        for id in [
            "c109-overview", "c109-entry", "c109-notes", "c109-circle-maps", "c109-food",
            "c109-international", "c109-tickets-english", "c109-international-map",
        ] {
            XCTAssertTrue(ids.contains(id), id)
        }
        XCTAssertFalse(ids.contains { $0.hasPrefix("c108-") || $0.hasSuffix("-c108") })
        XCTAssertFalse(ids.contains("comiket-heatstroke"))
        XCTAssertFalse(ids.contains("environment-wbgt"))
        // Evergreen links stay.
        XCTAssertTrue(ids.contains("comiket-x"))
        XCTAssertTrue(ids.contains("jma-tokyo-weather"))

        let summer = Set(ComiketToolboxCatalog.sections(for: .c108).flatMap(\.resources).map(\.id))
        XCTAssertTrue(summer.contains("comiket-heatstroke"))
        XCTAssertFalse(summer.contains { $0.hasPrefix("c109-") })
        // Without an edition, nothing seasonal is hidden and nothing of one event shows.
        let none = Set(ComiketToolboxCatalog.sections(for: nil).flatMap(\.resources).map(\.id))
        XCTAssertTrue(none.contains("comiket-heatstroke"))
        XCTAssertFalse(none.contains { $0.hasPrefix("c109-") })
    }

    func testEveryC109LinkIsAnOfficialC109Page() {
        let resources = ComiketToolboxCatalog.resources.filter { $0.eventNumber == 109 }
        XCTAssertEqual(resources.count, 8)
        for resource in resources {
            XCTAssertEqual(resource.url.host(), "www.comiket.co.jp", resource.id)
            XCTAssertTrue(resource.url.path().contains("C109"), resource.id)
            XCTAssertEqual(resource.authority, .comiket, resource.id)
        }
        XCTAssertEqual(
            ComiketToolboxCatalog.resources(ids: ComiketToolboxEdition.c109.entryResourceIDs).map(\.id),
            ComiketToolboxEdition.c109.entryResourceIDs
        )
        XCTAssertEqual(
            ComiketToolboxEdition.c109.reminderScheduleURL.absoluteString,
            "https://www.comiket.co.jp/info-a/C109/C109EntryTicket2.html"
        )
    }

    // MARK: Checklist

    func testTheDecemberChecklistPacksForTheColdNotTheHeat() throws {
        let winter = ComiketChecklistCatalog.items(eventNumber: 109).map(\.id)
        let summer = ComiketChecklistCatalog.items(eventNumber: 108).map(\.id)

        XCTAssertTrue(winter.contains("cold"))
        XCTAssertFalse(winter.contains("heat"))
        XCTAssertTrue(summer.contains("heat"))
        XCTAssertFalse(summer.contains("cold"))
        XCTAssertEqual(winter.count, summer.count)
        // The cold item stands where the heat item stood.
        XCTAssertEqual(winter.firstIndex(of: "cold"), summer.firstIndex(of: "heat"))

        let suite = "checklist-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ComiketChecklistStore(eventNumber: 109, defaults: defaults)
        store.setCompleted(true, for: ComiketChecklistCatalog.cold)
        XCTAssertEqual(ComiketChecklistStore(eventNumber: 109, defaults: defaults).completedCount, 1)
        XCTAssertEqual(store.totalCount, winter.count)
    }

    // MARK: Notices

    func testC109NoticesAreTheEditionsUntilTheEventLayerCarriesSome() throws {
        let edition = ComiketToolboxEdition.c109
        let bundledIDs = edition.notices.map(\.id)
        XCTAssertEqual(bundledIDs.first, "three-days")
        XCTAssertEqual(Set(bundledIDs).count, bundledIDs.count)
        XCTAssertFalse(bundledIDs.contains("station-crowding"), "a C108 notice that C109 has no source for")

        XCTAssertEqual(edition.resolvedNotices(layer: nil).map(\.id), bundledIDs)
        let plain = try EventLayer.decode(ToolboxEventLayerFixture.data(entryTimes: ["am": "11:00"]))
        XCTAssertNil(edition.servedNotices(layer: plain, language: "en"))
        XCTAssertEqual(edition.resolvedNotices(layer: plain, language: "en").map(\.id), bundledIDs)

        let served = try EventLayer.decode(
            ToolboxEventLayerFixture.data(
                entryTimes: ["am": "11:00"],
                notices: [
                    ["id": "east-entry-moved", "text": ["ja": "東地区受付が移動しました", "en": "The East Entry has moved"]],
                    ["id": "ja-only", "text": ["ja": "日本語のみ"]],
                    ["id": "east-entry-moved", "text": ["en": "A repeated id"]],
                    ["id": "empty", "text": [String: String]()],
                    // Not a notice at all: the others still show.
                    ["id": 7, "text": "soon"],
                ]
            )
        )
        func texts(_ language: String) -> [String] {
            edition.resolvedNotices(layer: served, language: language).map { notice in
                if case .verbatim(let text) = notice.text { return text }
                return "localized"
            }
        }
        XCTAssertEqual(texts("ja"), ["東地区受付が移動しました", "日本語のみ"])
        // Korean has no text: English, then Japanese.
        XCTAssertEqual(texts("ko"), ["The East Entry has moved", "日本語のみ"])
        // Another Comiket's layer says nothing about this one.
        XCTAssertEqual(ComiketToolboxEdition.c108.resolvedNotices(layer: served).count, ComiketToolboxEdition.c108.notices.count)
    }

    func testNoticesMemberThatIsNotAListOfNoticesIsIgnored() throws {
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: ToolboxEventLayerFixture.data(entryTimes: ["am": "11:00"])) as? [String: Any]
        )
        object["notices"] = "soon"
        let layer = try EventLayer.decode(JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(ComiketLayerNotices.decode(layer.data, language: "en"))
        object["notices"] = [[String: Any]]()
        XCTAssertNil(ComiketLayerNotices.decode(try JSONSerialization.data(withJSONObject: object), language: "en"))
    }

    // MARK: Tickets

    func testTicketsComeFromTheEditionWithoutALayer() {
        let schedule = ComiketEntrySchedule.resolve(edition: .c109, layer: nil, language: "en")

        XCTAssertEqual(schedule.tickets.map(\.id), ["early-east", "early-ws", "cos-early", "am", "pm"])
        XCTAssertEqual(schedule.tickets.map(\.entryTime?.label), ["10:30", "10:30", "11:00", "11:00", "12:30"])
        XCTAssertEqual(schedule.tickets.map(\.isApproximate), [false, false, false, false, true])
        XCTAssertTrue(schedule.tickets.allSatisfy { $0.detail?.isEmpty == false && !$0.name.isEmpty })
        XCTAssertNil(schedule.layerInformationAsOf)
    }

    func testTicketsFollowTheLayersOrderTimesAndNamesInThePersonsLanguage() throws {
        let layer = try EventLayer.decode(
            ToolboxEventLayerFixture.data(
                entryTimes: ["pm": "13:00", "am": "11:15", "late": "14:00"],
                names: [
                    "am": ["ja": "午前入場", "en": "Morning (layer)", "zh-Hans": "上午入场（图层）"],
                    "pm": ["ja": "午後入場", "en": "Afternoon (layer)"],
                    "late": ["ja": "夕方入場", "en": "Evening Entry"],
                ],
                ticketOrder: ["pm", "am", "late", "am"]
            )
        )
        let schedule = ComiketEntrySchedule.resolve(edition: .c109, layer: layer, language: "zh-Hans")

        XCTAssertEqual(schedule.tickets.map(\.id), ["pm", "am", "late"], "the layer's order, each ticket once")
        XCTAssertEqual(schedule.tickets.map(\.entryTime?.label), ["13:00", "11:15", "14:00"])
        // The layer's name in the person's language wins.
        XCTAssertEqual(schedule.tickets[1].name, "上午入场（图层）")
        // Without one, the app's own translation stands, not the layer's English.
        XCTAssertEqual(schedule.tickets[0].name, String(localized: "PM Entry", table: "Profile"))
        XCTAssertTrue(schedule.tickets[0].isApproximate)
        XCTAssertNotNil(schedule.tickets[0].detail)
        // A ticket the app does not know shows with what the layer says.
        XCTAssertEqual(schedule.tickets[2].name, "Evening Entry")
        XCTAssertNil(schedule.tickets[2].detail)
        XCTAssertFalse(schedule.tickets[2].isApproximate)
    }

    func testDayTextIsTheDateInJapan() {
        let day = ComiketToolboxEventDay(day: 1, year: 2026, month: 12, date: 29)
        let text = ComiketToolboxDayText.date(day, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(text.replacingOccurrences(of: String(NonBreaking.space), with: " "), "Tue, Dec 29")
    }

    func testTheCheckedDateIsTheDayInJapan() throws {
        // 01:00 on December 24 in Japan is still December 23 in New York.
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-23T16:00:00Z"))
        let text = ComiketToolboxDayText.checked(date, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(text.replacingOccurrences(of: String(NonBreaking.space), with: " "), "Dec 24, 2026")
    }

    private func tokyo(_ text: String) throws -> Date {
        try XCTUnwrap(EventClock.parse(text))
    }
}
