import Foundation
import SwiftUI
import XCTest
@testable import ComiNavi

/// On an event day the catalog opens on today's day once, then the day
/// that the person chooses stays (`CatalogLibrary.takeTodaysDay`).
@MainActor
final class CatalogTodaysDayTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var clock: TestClock!
    private var deviceTimeZone: TimeZone!

    override func setUp() async throws {
        suiteName = "net.cominavi.tests.catalog-todays-day.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        clock = TestClock()
        deviceTimeZone = NSTimeZone.default
    }

    override func tearDown() async throws {
        NSTimeZone.default = deviceTimeZone
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: The three days of C109

    func testEachDayOfC109OpensOnItsOwnDay() throws {
        let library = makeLibrary()
        // The person last looked at Day 1.
        library.rememberSelectedDay(1, forEventNumber: 109, availableDayIndices: [1, 2, 3])

        try clock.set("2026-12-29T08:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)
        try clock.set("2026-12-30T08:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)
        try clock.set("2026-12-31T08:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 3)
    }

    func testACatalogOpensOnTodaysDayInsteadOfTheRememberedDay() throws {
        let library = makeLibrary()
        library.rememberSelectedDay(1, forEventNumber: 109, availableDayIndices: [1, 2, 3])

        try clock.set("2026-12-30T09:30:00+09:00")
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 2)
        try clock.set("2026-12-31T09:30:00+09:00")
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 3)
    }

    // MARK: Outside the event's days

    func testTheDayBeforeAndTheDayAfterChangeNothing() throws {
        let library = makeLibrary()
        library.rememberSelectedDay(3, forEventNumber: 109, availableDayIndices: [1, 2, 3])

        for moment in [
            "2026-12-24T12:00:00+09:00", "2026-12-28T23:59:59+09:00",
            "2026-12-29T00:00:00+09:00", "2026-12-29T04:59:59+09:00",
            "2027-01-01T00:00:00+09:00",
        ] {
            try clock.set(moment)
            XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), moment)
            XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 3, moment)
        }
        XCTAssertNil(
            defaults.object(forKey: Self.takenKey(109)),
            "A time outside the event's days writes nothing"
        )

        // The day before did not use up Day 1.
        try clock.set("2026-12-29T05:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)
    }

    func testADayWithoutADateIsNeverToday() throws {
        let library = makeLibrary()
        let undated = [1, 2].map {
            UFDSchema.Day(id: "109_\($0)", dayIndex: $0, date: DateComponents(), halls: [])
        }
        try clock.set("2026-12-30T09:00:00+09:00")
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: undated))
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: undated), 1)
        XCTAssertNil(library.dayToOpen(forEventNumber: 109, days: []))
    }

    // MARK: The venue's calendar

    func testTheDayFollowsJapanWhenTheDeviceIsInAnotherTimeZone() throws {
        // 05:30 on 30 December in Japan is 12:30 on 29 December in Los Angeles.
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let library = makeLibrary()

        try clock.set("2026-12-29T14:59:59Z") // 23:59:59 on Day 1 in Japan
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)
        try clock.set("2026-12-29T19:59:59Z") // 04:59:59 on Day 2 in Japan
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        try clock.set("2026-12-29T20:30:00Z") // 05:30 on Day 2 in Japan
        XCTAssertEqual(
            Calendar.current.component(.day, from: clock.now), 29,
            "The device still shows 29 December"
        )
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)

        // 21:00 on 28 December in Japan is already 29 December on Kiritimati.
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
        let early = makeLibrary(freshDefaults: true)
        try clock.set("2026-12-28T12:00:00Z")
        XCTAssertEqual(Calendar.current.component(.day, from: clock.now), 29)
        XCTAssertNil(early.takeTodaysDay(forEventNumber: 109, days: Self.c109))
    }

    func testADayWithItsOwnTimeZoneIsCountedInThatZone() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let days = [29, 30].map { day in
            UFDSchema.Day(
                id: "109_\(day - 28)",
                dayIndex: day - 28,
                date: DateComponents(timeZone: utc, year: 2026, month: 12, day: day),
                halls: []
            )
        }
        let library = makeLibrary()
        // 08:30 on 30 December in Japan is still 29 December in UTC.
        try clock.set("2026-12-30T08:30:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: days), 1)
    }

    // MARK: Once per date, then the person's choice

    func testTodaysDayIsTakenOnceAndAManualChoiceStaysForTheRestOfTheDate() throws {
        let library = makeLibrary()
        try clock.set("2026-12-30T07:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)

        // The person looks at Day 3. Every later return to the app that
        // date, and a relaunch, keep Day 3.
        library.rememberSelectedDay(3, forEventNumber: 109, availableDayIndices: [1, 2, 3])
        try clock.set("2026-12-30T12:00:00+09:00")
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        try clock.set("2026-12-30T23:59:59+09:00")
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 3)

        // Back on Day 1 in the evening; the next date opens on Day 3 once.
        library.rememberSelectedDay(1, forEventNumber: 109, availableDayIndices: [1, 2, 3])
        try clock.set("2026-12-31T05:00:00+09:00")
        XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 3)
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
    }

    func testARelaunchOnTheSameDateKeepsTodaysDay() throws {
        // The day on screen already was today's day, so the view reported
        // no change; the remembered day must still become today's.
        let library = makeLibrary()
        library.rememberSelectedDay(3, forEventNumber: 109, availableDayIndices: [1, 2, 3])
        try clock.set("2026-12-29T09:00:00+09:00")
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 1)

        let relaunched = makeLibrary()
        XCTAssertEqual(relaunched.dayToOpen(forEventNumber: 109, days: Self.c109), 1)
        XCTAssertEqual(
            relaunched.preferredDay(forEventNumber: 109, availableDayIndices: [1, 2, 3]), 1
        )
    }

    // MARK: A shared location link

    func testASharedLocationShownBeforeTheSceneIsActiveKeepsItsDay() throws {
        let library = makeLibrary()
        library.rememberSelectedDay(1, forEventNumber: 109, availableDayIndices: [1, 2, 3])
        try clock.set("2026-12-30T10:00:00+09:00")

        // The link showed Day 3, and then the scene became active.
        library.keepDayToday(3, forEventNumber: 109, days: Self.c109)
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 3)

        // The next date opens on its own day again.
        try clock.set("2026-12-31T10:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 3)
    }

    func testASharedLocationShownAfterTodaysDayKeepsItsDay() throws {
        let library = makeLibrary()
        try clock.set("2026-12-30T10:00:00+09:00")

        // A cold launch from the link: the catalog opens on today's day,
        // then the link shows Day 1. The view reports no day change then
        // (it started on Day 1), so the link's day is remembered without it.
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 2)
        library.keepDayToday(1, forEventNumber: 109, days: Self.c109)
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 1)
    }

    func testASharedLocationOutsideTheEventDoesNotUseUpADay() throws {
        let library = makeLibrary()
        try clock.set("2026-12-28T20:00:00+09:00")
        library.keepDayToday(3, forEventNumber: 109, days: Self.c109)
        XCTAssertNil(defaults.object(forKey: Self.takenKey(109)))
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 3)
        // A day that the catalog does not have is not remembered.
        library.keepDayToday(4, forEventNumber: 109, days: Self.c109)
        XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 3)

        try clock.set("2026-12-29T07:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)
    }

    func testADayThatTheCatalogDoesNotHaveUsesUpNothing() throws {
        let library = makeLibrary()
        library.rememberSelectedDay(1, forEventNumber: 109, availableDayIndices: [1, 2, 3])
        try clock.set("2026-12-30T10:00:00+09:00")
        library.keepDayToday(7, forEventNumber: 109, days: Self.c109)
        XCTAssertNil(defaults.object(forKey: Self.takenKey(109)))
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)
    }

    // MARK: The night

    func testAChoiceAtNightStaysUntilTheMorning() throws {
        let library = makeLibrary()
        try clock.set("2026-12-29T23:55:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)

        // After midnight the person chooses Day 3, in the open app.
        try clock.set("2026-12-30T00:10:00+09:00")
        library.keepDayToday(3, forEventNumber: 109, days: Self.c109)

        // Returns and a relaunch at night keep Day 3.
        for moment in ["2026-12-30T00:20:00+09:00", "2026-12-30T04:59:59+09:00"] {
            try clock.set(moment)
            XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), moment)
            XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 3, moment)
        }

        // In the morning the app shows Day 2, once.
        try clock.set("2026-12-30T05:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)
        library.keepDayToday(3, forEventNumber: 109, days: Self.c109)
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
    }

    func testAnAppLeftOpenOverTheNightIsDueOnceInTheMorning() throws {
        let library = makeLibrary()
        try clock.set("2026-12-29T23:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 1)
        try clock.set("2026-12-30T04:59:59+09:00")
        XCTAssertFalse(library.isTodaysDayDue(forEventNumber: 109, days: Self.c109))

        try clock.set("2026-12-30T09:00:00+09:00")
        XCTAssertTrue(library.isTodaysDayDue(forEventNumber: 109, days: Self.c109))
        XCTAssertTrue(
            library.isTodaysDayDue(forEventNumber: 109, days: Self.c109),
            "The question alone uses up nothing"
        )
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 2)
        XCTAssertFalse(library.isTodaysDayDue(forEventNumber: 109, days: Self.c109))
    }

    func testAChoiceInTheMorningStaysOnALaterReturn() throws {
        // The app was open over 05:00, so today's day was still due when the
        // person chose Day 3.
        let library = makeLibrary()
        try clock.set("2026-12-30T08:00:00+09:00")
        library.keepDayToday(3, forEventNumber: 109, days: Self.c109)

        try clock.set("2026-12-30T10:00:00+09:00")
        XCTAssertFalse(library.isTodaysDayDue(forEventNumber: 109, days: Self.c109))
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 109, days: Self.c109))
        XCTAssertEqual(makeLibrary().dayToOpen(forEventNumber: 109, days: Self.c109), 3)
    }

    func testANightNeverShowsTheDayThatEnded() throws {
        // The first use since the event started is before 05:00: the app
        // must not go to Day 1 on Day 2, or to Day 3 after the event.
        for moment in ["2026-12-30T04:30:00+09:00", "2027-01-01T01:00:00+09:00"] {
            let library = makeLibrary(freshDefaults: true)
            library.rememberSelectedDay(2, forEventNumber: 109, availableDayIndices: [1, 2, 3])
            try clock.set(moment)
            XCTAssertEqual(library.dayToOpen(forEventNumber: 109, days: Self.c109), 2, moment)
            XCTAssertNil(defaults.object(forKey: Self.takenKey(109)), moment)
        }
    }

    // MARK: A return to the app

    func testOnlyALeaveToTheBackgroundMakesAReturn() {
        var phases = ForegroundReturn()
        // Launch, then Control Centre.
        XCTAssertFalse(phases.isReturn(from: .inactive, to: .active))
        XCTAssertFalse(phases.isReturn(from: .active, to: .inactive))
        XCTAssertFalse(phases.isReturn(from: .inactive, to: .active))
        // Home, then the app again. SwiftUI reports the phase between.
        XCTAssertFalse(phases.isReturn(from: .active, to: .inactive))
        XCTAssertFalse(phases.isReturn(from: .inactive, to: .background))
        XCTAssertFalse(phases.isReturn(from: .background, to: .inactive))
        XCTAssertTrue(phases.isReturn(from: .inactive, to: .active))
        // Control Centre after the return.
        XCTAssertFalse(phases.isReturn(from: .active, to: .inactive))
        XCTAssertFalse(phases.isReturn(from: .inactive, to: .active))
        // A report that joins the two changes.
        XCTAssertTrue(phases.isReturn(from: .background, to: .active))
    }

    // MARK: Another Comiket

    func testC108IsUnchangedDuringC109() throws {
        let library = makeLibrary()
        library.rememberSelectedDay(2, forEventNumber: 108, availableDayIndices: [1, 2])
        let before = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("CatalogLibrary.") }

        for moment in ["2026-12-29T09:00:00+09:00", "2026-12-30T09:00:00+09:00", "2026-12-31T09:00:00+09:00"] {
            try clock.set(moment)
            XCTAssertNil(library.takeTodaysDay(forEventNumber: 108, days: Self.c108), moment)
            XCTAssertEqual(library.dayToOpen(forEventNumber: 108, days: Self.c108), 2, moment)
            library.keepDayToday(2, forEventNumber: 108, days: Self.c108)
        }
        let after = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("CatalogLibrary.") }
        XCTAssertEqual(
            before.mapValues { "\($0)" }, after.mapValues { "\($0)" },
            "The C108 catalog stores nothing new on a C109 day"
        )

        // C109 takes its day by itself, and that leaves C108 alone.
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 109, days: Self.c109), 3)
        XCTAssertEqual(library.dayToOpen(forEventNumber: 108, days: Self.c108), 2)
    }

    func testATwoDayComiketOpensOnItsOwnDays() throws {
        let library = makeLibrary()
        try clock.set("2026-08-15T08:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 108, days: Self.c108), 1)
        try clock.set("2026-08-16T08:00:00+09:00")
        XCTAssertEqual(library.takeTodaysDay(forEventNumber: 108, days: Self.c108), 2)
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 108, days: Self.c108))
        try clock.set("2026-08-17T08:00:00+09:00")
        XCTAssertNil(library.takeTodaysDay(forEventNumber: 108, days: Self.c108))
    }

    // MARK: Fixtures

    /// The days as `ComiketDateWC` gives them: a year, a month and a day,
    /// and no time zone.
    private static let c109 = days(of: 109, year: 2026, month: 12, first: 29, count: 3)
    private static let c108 = days(of: 108, year: 2026, month: 8, first: 15, count: 2)

    private static func days(
        of number: Int, year: Int, month: Int, first: Int, count: Int
    ) -> [UFDSchema.Day] {
        (0 ..< count).map { offset in
            UFDSchema.Day(
                id: "\(number)_\(offset + 1)",
                dayIndex: offset + 1,
                date: DateComponents(year: year, month: month, day: first + offset),
                halls: []
            )
        }
    }

    private static func takenKey(_ number: Int) -> String {
        "CatalogLibrary.todaysDayTaken.\(AppEnvironment.current.storageNamespace).C\(number)"
    }

    /// A library on the test's defaults, as a relaunch makes one.
    private func makeLibrary(freshDefaults: Bool = false) -> CatalogLibrary {
        if freshDefaults { defaults.removePersistentDomain(forName: suiteName) }
        let clock = clock!
        return CatalogLibrary(
            sources: [.demo: DemoCatalogSource()],
            defaults: defaults,
            initialMode: .demo,
            eventNow: { clock.now }
        )
    }
}

@MainActor
private final class TestClock {
    var now = Date(timeIntervalSince1970: 0)

    func set(_ iso: String) throws {
        now = try XCTUnwrap(ISO8601DateFormatter().date(from: iso), iso)
    }
}
