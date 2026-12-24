import Foundation
import UserNotifications
import XCTest

@testable import ComiNavi

@MainActor
final class ComiketEventReminderTests: XCTestCase {
    private var c108: ComiketEntrySchedule { .resolve(edition: .c108, layer: nil) }
    private var c109: ComiketEntrySchedule { .resolve(edition: .c109, layer: nil) }

    // MARK: C108, as 1.0.1 scheduled it

    func testC108PlanCreatesTwoTimeSensitiveCandidatesPerMilestone() throws {
        let now = try date("2026-08-09T00:00:00Z")
        let requests = ComiketEventReminderCatalog.requests(
            schedule: c108,
            enabledKinds: Set(ComiketReminderKind.allCases),
            now: now
        )

        XCTAssertEqual(requests.count, 8)
        XCTAssertEqual(requests.first?.identifier, "cominavi.event-reminder.c108.day1.early-entry")
        XCTAssertEqual(requests.first?.fireDate, try date("2026-08-15T01:15:00Z"))
        XCTAssertEqual(requests.first?.kind, .earlyEntry)
        XCTAssertEqual(requests.first?.day, 1)
        XCTAssertEqual(requests.last?.identifier, "cominavi.event-reminder.c108.day2.circle-close")
        XCTAssertEqual(requests.last?.fireDate, try date("2026-08-16T06:45:00Z"))
    }

    func testPlanNeverSchedulesMilestonesThatAlreadyPassed() throws {
        let afterDayTwoAMEntryReminder = try date("2026-08-16T02:00:00Z")
        let requests = ComiketEventReminderCatalog.requests(
            schedule: c108,
            enabledKinds: Set(ComiketReminderKind.allCases),
            now: afterDayTwoAMEntryReminder
        )

        XCTAssertEqual(requests.map(\.kind), [.pmEntry, .circleClose])
        XCTAssertTrue(requests.allSatisfy { $0.day == 2 })
    }

    // MARK: C109

    /// Three days, each milestone 15 minutes ahead, in Japan time whatever
    /// the device's time zone: 08:00 JST is 23:00 UTC of the day before.
    func testC109PlanCoversThreeDaysAndEveryTicketTypeInJapanTime() throws {
        let requests = ComiketEventReminderCatalog.requests(
            schedule: c109,
            enabledKinds: Set(ComiketReminderKind.allCases),
            now: try date("2026-12-24T00:00:00Z")
        )

        func fireDates(_ kind: ComiketReminderKind) -> [Date] {
            requests.filter { $0.kind == kind }.map(\.fireDate)
        }
        XCTAssertEqual(
            fireDates(.reception),
            try ["2026-12-28T22:45:00Z", "2026-12-29T22:45:00Z", "2026-12-30T22:45:00Z"].map(date)
        )
        XCTAssertEqual(
            fireDates(.earlyEntry),
            try ["2026-12-29T01:15:00Z", "2026-12-30T01:15:00Z", "2026-12-31T01:15:00Z"].map(date)
        )
        XCTAssertEqual(
            fireDates(.amEntry),
            try ["2026-12-29T01:45:00Z", "2026-12-30T01:45:00Z", "2026-12-31T01:45:00Z"].map(date)
        )
        XCTAssertEqual(
            fireDates(.pmEntry),
            try ["2026-12-29T03:15:00Z", "2026-12-30T03:15:00Z", "2026-12-31T03:15:00Z"].map(date)
        )
        XCTAssertEqual(
            fireDates(.circleClose),
            try ["2026-12-29T06:45:00Z", "2026-12-30T06:45:00Z", "2026-12-31T06:45:00Z"].map(date)
        )
        // Corporate booths close at 17:00 on the first two days. On the last
        // day they close with the circle spaces, and one alert stands for both.
        XCTAssertEqual(fireDates(.corporateClose), try ["2026-12-29T07:45:00Z", "2026-12-30T07:45:00Z"].map(date))
        XCTAssertEqual(requests.count, 17)
        // That one alert names both; on the other days each has its own.
        let closing = requests.filter { $0.kind == .circleClose }.map(\.title)
        XCTAssertEqual(closing[0], ComiketReminderKind.circleClose.notificationTitle)
        XCTAssertEqual(closing[1], ComiketReminderKind.circleClose.notificationTitle)
        XCTAssertEqual(
            closing[2],
            String(localized: "Circle spaces and corporate booths close in 15 minutes", table: "Profile")
        )
        XCTAssertNotEqual(closing[2], closing[0])
        XCTAssertEqual(requests.map(\.fireDate), requests.map(\.fireDate).sorted())
        XCTAssertTrue(requests.allSatisfy { $0.eventNumber == 109 })
    }

    func testCorporateCloseAloneStillFiresOnTheLastDayAtItsEarlierTime() throws {
        let requests = ComiketEventReminderCatalog.requests(
            schedule: c109,
            enabledKinds: [.corporateClose],
            now: try date("2026-12-24T00:00:00Z")
        )

        XCTAssertEqual(
            requests.map(\.fireDate),
            try ["2026-12-29T07:45:00Z", "2026-12-30T07:45:00Z", "2026-12-31T06:45:00Z"].map(date)
        )
        XCTAssertTrue(try XCTUnwrap(requests.last).body.contains("16:00"))
        XCTAssertEqual(requests.last?.title, ComiketReminderKind.corporateClose.notificationTitle)
    }

    func testADayThatIsTurnedOffGetsNoReminder() throws {
        let requests = ComiketEventReminderCatalog.requests(
            schedule: c109,
            enabledKinds: [.amEntry, .pmEntry],
            disabledDays: [2],
            now: try date("2026-12-24T00:00:00Z")
        )

        XCTAssertEqual(requests.map(\.day), [1, 1, 3, 3])
    }

    /// The identifiers are what iOS keys a pending notification by. They
    /// must not change between releases, and the Comiket in them keeps C109
    /// apart from C108.
    func testC109IdentifiersAreStableAndNeverCollideWithC108() throws {
        let c109Requests = ComiketEventReminderCatalog.requests(
            schedule: c109,
            enabledKinds: Set(ComiketReminderKind.allCases),
            now: try date("2026-12-24T00:00:00Z")
        )
        let c108Requests = ComiketEventReminderCatalog.requests(
            schedule: c108,
            enabledKinds: Set(ComiketReminderKind.allCases),
            now: try date("2026-08-09T00:00:00Z")
        )

        XCTAssertEqual(
            c109Requests.filter { $0.day == 1 }.map(\.identifier),
            [
                "cominavi.event-reminder.c109.day1.reception",
                "cominavi.event-reminder.c109.day1.early-entry",
                "cominavi.event-reminder.c109.day1.am-entry",
                "cominavi.event-reminder.c109.day1.pm-entry",
                "cominavi.event-reminder.c109.day1.circle-close",
                "cominavi.event-reminder.c109.day1.corporate-close",
            ]
        )
        XCTAssertEqual(c109Requests.last?.identifier, "cominavi.event-reminder.c109.day3.circle-close")
        let identifiers = c109Requests.map(\.identifier)
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertTrue(Set(identifiers).isDisjoint(with: c108Requests.map(\.identifier)))
        XCTAssertTrue(
            (c109Requests + c108Requests).allSatisfy {
                $0.identifier.hasPrefix(SystemComiketNotificationScheduler.requestPrefix)
            }
        )
        // The stored choices are apart as well; C108's key is the one 1.0.1 wrote.
        XCTAssertEqual(
            ComiketReminderStore.enabledKindsKey(eventNumber: 108),
            "comiket.event-reminders.c108.enabled-kinds.v1"
        )
        XCTAssertEqual(
            ComiketReminderStore.enabledKindsKey(eventNumber: 109),
            "comiket.event-reminders.c109.enabled-kinds.v1"
        )
    }

    func testAC108ChoiceDoesNotTurnOnC109Reminders() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["early-entry", "am-entry"], forKey: "comiket.event-reminders.c108.enabled-kinds.v1")
        let scheduler = ReminderSchedulerSpy(authorization: .authorized(timeSensitiveEnabled: true))
        let now = try date("2026-12-24T00:00:00Z")
        let schedule = c109

        let store = ComiketReminderStore(scheduler: scheduler, defaults: defaults, now: { now }, schedule: { schedule })
        await store.refresh()

        XCTAssertEqual(store.eventNumber, 109)
        XCTAssertTrue(store.enabledKinds.isEmpty)
        let replacements = await scheduler.allReplacements()
        XCTAssertEqual(replacements, [[]], "one replacement, with nothing in it")
    }

    // MARK: The event layer

    func testEventLayerDaysAndEntryTimesReplaceTheBundledOnes() throws {
        let layer = try layer(
            days: [(1, "2026-12-28"), (2, "2026-12-29"), (3, "2026-12-30"), (4, "2026-12-31")],
            entryTimes: ["early-east": "10:40", "early-ws": "10:35", "am": "11:15", "pm": "13:00"]
        )
        let schedule = ComiketEntrySchedule.resolve(edition: .c109, layer: layer)

        XCTAssertEqual(schedule.days.map(\.day), [1, 2, 3, 4])
        XCTAssertEqual(schedule.days.first, ComiketToolboxEventDay(day: 1, year: 2026, month: 12, date: 28))
        // Both Early Entry tickets share one reminder, at the earlier time.
        XCTAssertEqual(schedule.milestone(.earlyEntry)?.time, ComiketClockTime(10, 35))
        XCTAssertEqual(schedule.milestone(.amEntry)?.time, ComiketClockTime(11, 15))
        XCTAssertEqual(schedule.milestone(.pmEntry)?.time, ComiketClockTime(13))
        // The layer has no reception or closing times; the edition's stand.
        XCTAssertEqual(schedule.milestone(.reception)?.time, ComiketClockTime(8))
        XCTAssertEqual(schedule.milestone(.circleClose)?.time, ComiketClockTime(16))
        XCTAssertEqual(schedule.layerInformationAsOf, "2026-12-26")

        let pm = ComiketEventReminderCatalog.requests(
            schedule: schedule,
            enabledKinds: [.pmEntry],
            now: try date("2026-12-24T00:00:00Z")
        )
        XCTAssertEqual(pm.count, 4)
        XCTAssertEqual(pm.first?.fireDate, try date("2026-12-28T03:45:00Z"))
        XCTAssertEqual(pm.first?.identifier, "cominavi.event-reminder.c109.day1.pm-entry")
    }

    func testALayerOfAnotherComiketOrWithUnusableDaysKeepsTheBundledSchedule() throws {
        let other = try layer(comiketNo: 110, days: [(1, "2027-08-14")], entryTimes: ["am": "09:00"])
        let fromOther = ComiketEntrySchedule.resolve(edition: .c109, layer: other)
        XCTAssertEqual(fromOther.days, ComiketToolboxEdition.c109.days)
        XCTAssertEqual(fromOther.milestone(.amEntry)?.time, ComiketClockTime(11))
        XCTAssertNil(fromOther.layerInformationAsOf)

        // Two days with one number: the days are not usable, the times are.
        let repeated = try layer(days: [(1, "2026-12-29"), (1, "2026-12-30")], entryTimes: ["am": "11:30"])
        let fromRepeated = ComiketEntrySchedule.resolve(edition: .c109, layer: repeated)
        XCTAssertEqual(fromRepeated.days, ComiketToolboxEdition.c109.days)
        XCTAssertEqual(fromRepeated.milestone(.amEntry)?.time, ComiketClockTime(11, 30))

        let noDays = try layer(days: [], entryTimes: [:])
        XCTAssertEqual(ComiketEntrySchedule.resolve(edition: .c109, layer: noDays).days, ComiketToolboxEdition.c109.days)

        // A year typed wrong would make every reminder a past one, and a day
        // after the edition ends could never show: neither is used.
        let lastYear = try layer(days: [(1, "2025-12-29"), (2, "2025-12-30"), (3, "2025-12-31")], entryTimes: [:])
        XCTAssertEqual(ComiketEntrySchedule.resolve(edition: .c109, layer: lastYear).days, ComiketToolboxEdition.c109.days)
        let tooLate = try layer(
            days: [(1, "2026-12-29"), (2, "2026-12-30"), (3, "2026-12-31"), (4, "2027-01-01")],
            entryTimes: [:]
        )
        XCTAssertEqual(ComiketEntrySchedule.resolve(edition: .c109, layer: tooLate).days, ComiketToolboxEdition.c109.days)
    }

    func testBundledEventLayerAgreesWithTheBundledEdition() throws {
        let files = EventLayerFiles(cacheDirectory: FileManager.default.temporaryDirectory, bundle: .main)
        let data = try XCTUnwrap(files.bundledData(comiketNo: 109), "comiket-109.json is not bundled")
        let layer = try EventLayer.decode(data, comiketNo: 109)
        let fromLayer = ComiketEntrySchedule.resolve(edition: .c109, layer: layer)

        XCTAssertEqual(fromLayer.days, ComiketToolboxEdition.c109.days)
        XCTAssertEqual(fromLayer.milestones, ComiketToolboxEdition.c109.milestones)
        XCTAssertEqual(fromLayer.tickets.map(\.id), ComiketToolboxEdition.c109.tickets.map(\.id))
        XCTAssertEqual(
            fromLayer.tickets.map(\.entryTime),
            ComiketToolboxEdition.c109.tickets.map { Optional($0.entryTime) }
        )
    }

    func testAStoredReminderMovesWhenTheLayerMovesItsTime() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .authorized(timeSensitiveEnabled: true))
        let now = try date("2026-12-24T00:00:00Z")
        let bundled = c109
        let store = ComiketReminderStore(scheduler: scheduler, defaults: defaults, now: { now }, schedule: { bundled })
        await store.setEnabled(true, for: .pmEntry)
        let before = await scheduler.latestRequests()
        XCTAssertEqual(before.first?.fireDate, try date("2026-12-29T03:15:00Z"))

        // The next launch reads a layer with PM Entry at 13:00.
        let moved = ComiketEntrySchedule.resolve(
            edition: .c109,
            layer: try layer(days: [(1, "2026-12-29"), (2, "2026-12-30"), (3, "2026-12-31")], entryTimes: ["pm": "13:00"])
        )
        let relaunched = ComiketReminderStore(scheduler: scheduler, defaults: defaults, now: { now }, schedule: { moved })
        await relaunched.refresh()

        let after = await scheduler.latestRequests()
        XCTAssertEqual(after.map(\.identifier), before.map(\.identifier))
        XCTAssertEqual(after.first?.fireDate, try date("2026-12-29T03:45:00Z"))
    }

    // MARK: The system request and the store

    func testSystemRequestUsesTimeSensitiveContentAndTokyoCalendarTrigger() throws {
        let reminder = try XCTUnwrap(
            ComiketEventReminderCatalog.requests(
                schedule: c109,
                enabledKinds: [.earlyEntry],
                now: date("2026-12-24T00:00:00Z")
            ).first
        )

        let request = SystemComiketNotificationScheduler.notificationRequest(for: reminder)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)

        XCTAssertEqual(request.identifier, "cominavi.event-reminder.c109.day1.early-entry")
        XCTAssertEqual(request.content.threadIdentifier, "cominavi-c109-timetable")
        XCTAssertEqual(trigger.dateComponents.month, 12)
        XCTAssertEqual(trigger.dateComponents.day, 29)
        XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
        XCTAssertEqual(request.content.sound, .default)
        XCTAssertEqual(trigger.dateComponents.timeZone?.identifier, "Asia/Tokyo")
        // A device with the Japanese or the Buddhist calendar reads the year
        // in its own calendar when the trigger names none.
        XCTAssertEqual(trigger.dateComponents.calendar?.identifier, .gregorian)
        XCTAssertEqual(trigger.dateComponents.year, 2026)
        XCTAssertEqual(trigger.dateComponents.hour, 10)
        XCTAssertEqual(trigger.dateComponents.minute, 15)
        XCTAssertFalse(trigger.repeats)
    }

    func testFirstToggleRequestsPermissionSchedulesEveryDayAndPersists() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .notDetermined)
        let now = try date("2026-12-24T00:00:00Z")
        let schedule = c109
        let store = ComiketReminderStore(
            scheduler: scheduler,
            defaults: defaults,
            now: { now },
            schedule: { schedule }
        )

        await store.setEnabled(true, for: .earlyEntry)

        let authorizationRequestCount = await scheduler.authorizationRequestCount()
        let scheduled = await scheduler.latestRequests()
        XCTAssertTrue(store.isEnabled(.earlyEntry))
        XCTAssertEqual(store.state, .authorized(timeSensitiveEnabled: true))
        XCTAssertEqual(authorizationRequestCount, 1)
        XCTAssertEqual(scheduled.count, 3)
        XCTAssertEqual(scheduled.map(\.day), [1, 2, 3])

        await store.setDayEnabled(false, day: 2)
        let withoutDayTwo = await scheduler.latestRequests()
        XCTAssertEqual(withoutDayTwo.map(\.day), [1, 3])
        XCTAssertFalse(store.isDayEnabled(2))

        let reopened = ComiketReminderStore(
            scheduler: scheduler,
            defaults: defaults,
            now: { now },
            schedule: { schedule }
        )
        XCTAssertTrue(reopened.isEnabled(.earlyEntry))
        XCTAssertFalse(reopened.isDayEnabled(2))
        XCTAssertTrue(reopened.isDayEnabled(3))
    }

    func testADayChoiceWithoutPermissionIsKeptAndSchedulesNothing() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .notDetermined)
        let store = makeStore(scheduler, defaults)

        await store.setDayEnabled(false, day: 3)

        XCTAssertFalse(store.isDayEnabled(3))
        XCTAssertNil(store.errorMessage)
        let authorizationRequestCount = await scheduler.authorizationRequestCount()
        XCTAssertEqual(authorizationRequestCount, 0, "a day choice never asks for permission")
        // Nothing can be delivered, so the store clears what was pending.
        let replacements = await scheduler.allReplacements()
        XCTAssertEqual(replacements, [[]])
    }

    // MARK: Two stores

    /// Notification Settings and the launch refresher each have a store.
    /// A refresher that computed its set before the person turned a
    /// reminder off must not land that set last.
    func testAnOlderReplacementOfAnotherStoreNeverLandsLast() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .authorized(timeSensitiveEnabled: true))
        let settings = makeStore(scheduler, defaults)
        await settings.setEnabled(true, for: .pmEntry)
        let refresher = makeStore(scheduler, defaults)

        // The refresher's replacement, with PM Entry in it, is under way.
        await scheduler.holdNextReplacement()
        let refreshing = Task { await refresher.refresh() }
        await scheduler.waitUntilHeld()
        // The person turns PM Entry off meanwhile. That change goes as far
        // as it can before the refresher's replacement lands: it has read
        // the permission, and then waits its turn.
        settings.setEnabledOptimistically(false, for: .pmEntry)
        await scheduler.waitForAuthorizationReads(3)
        for _ in 0..<50 { await Task.yield() }
        await scheduler.release()
        await refreshing.value
        await scheduler.waitForReplacements(3)

        let replacements = await scheduler.allReplacements()
        XCTAssertEqual(replacements.map(\.count), [3, 3, 0], "the refresher's set, then the person's choice")
        XCTAssertFalse(settings.isEnabled(.pmEntry))
    }

    func testAStoreSchedulesWhatAnotherStoreSavedAfterItWasMade() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .authorized(timeSensitiveEnabled: true))
        let settings = makeStore(scheduler, defaults)
        await settings.setEnabled(true, for: .pmEntry)
        let refresher = makeStore(scheduler, defaults)
        XCTAssertTrue(refresher.isEnabled(.pmEntry))

        await settings.setEnabled(false, for: .pmEntry)
        await settings.setDayEnabled(false, day: 2)
        await refresher.refresh()

        let scheduled = await scheduler.latestRequests()
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertFalse(refresher.isEnabled(.pmEntry))
        XCTAssertFalse(refresher.isDayEnabled(2))
    }

    // MARK: The launch refresher

    /// A reminder set for 12:30 moves when the service sends a layer with
    /// PM Entry at 13:00, without a visit to Notification Settings.
    func testRefresherMovesASetReminderWhenTheServiceSendsANewTime() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["pm-entry"], forKey: ComiketReminderStore.enabledKindsKey(eventNumber: 109))
        let cache = FileManager.default.temporaryDirectory.appending(path: "reminder-refresher-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        let served = try ToolboxEventLayerFixture.data(entryTimes: ["pm": "13:00"])
        let service = ServiceGate()
        let layers = EventLayerStore(
            fetcher: EventLayerFetcher(origin: URL(string: "https://cominavi.test")!) { request in
                await service.waitUntilOpen()
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (await service.served ?? served, response)
            },
            files: EventLayerFiles(cacheDirectory: cache, bundle: .main)
        )
        let scheduler = ReminderSchedulerSpy(authorization: .authorized(timeSensitiveEnabled: true))
        let now = try date("2026-12-24T00:00:00Z")
        let refresher = ComiketReminderRefresher {
            ComiketReminderStore(scheduler: scheduler, defaults: defaults, now: { now }) {
                ComiketEntrySchedule.current(now: now, store: layers)
            }
        }

        // At launch: the bundled layer, PM Entry at 12:30.
        refresher.start(store: layers, now: now)
        await scheduler.waitForReplacements(1)
        let atLaunch = await scheduler.latestRequests()
        XCTAssertEqual(atLaunch.map(\.fireDate).first, try date("2026-12-29T03:15:00Z"))
        XCTAssertEqual(atLaunch.count, 3)

        // The service answers with the new time.
        await service.open()
        await scheduler.waitForReplacements(2)
        let moved = await scheduler.latestRequests()
        XCTAssertEqual(moved.map(\.fireDate).first, try date("2026-12-29T03:45:00Z"))
        XCTAssertEqual(moved.map(\.identifier), atLaunch.map(\.identifier))
        XCTAssertEqual(layers.layer(comiketNo: 109)?.ticket(id: "pm")?.entryTime, "13:00")

        // The app stays in memory. On a return to the foreground the service
        // has another time.
        await refresher.settle()
        await service.serve(try ToolboxEventLayerFixture.data(entryTimes: ["pm": "13:30"]))
        refresher.refreshLayer(store: layers, now: now)
        await scheduler.waitForReplacements(3)
        let movedAgain = await scheduler.latestRequests()
        XCTAssertEqual(movedAgain.map(\.fireDate).first, try date("2026-12-29T04:15:00Z"))
        XCTAssertEqual(movedAgain.map(\.identifier), atLaunch.map(\.identifier))
    }

    func testDeniedPermissionDoesNotEnableReminder() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(authorization: .denied)
        let store = makeStore(scheduler, defaults)

        await store.setEnabled(true, for: .pmEntry)

        let scheduled = await scheduler.latestRequests()
        XCTAssertFalse(store.isEnabled(.pmEntry))
        XCTAssertEqual(store.state, .denied)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testToggleUpdatesImmediatelyBeforeSchedulingCompletes() throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(
            authorization: .authorized(timeSensitiveEnabled: true)
        )
        let store = makeStore(scheduler, defaults)

        store.setEnabledOptimistically(true, for: .pmEntry)

        XCTAssertTrue(store.isEnabled(.pmEntry))
    }

    func testSchedulingFailureRollsBackOptimisticSelection() async throws {
        let suiteName = "ComiketEventReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scheduler = ReminderSchedulerSpy(
            authorization: .authorized(timeSensitiveEnabled: true),
            replacementError: ReminderSchedulerTestError.replacementFailed
        )
        let store = makeStore(scheduler, defaults)

        await store.setEnabled(true, for: .circleClose)

        XCTAssertFalse(store.isEnabled(.circleClose))
        XCTAssertNotNil(store.errorMessage)

        let reopened = makeStore(scheduler, defaults)
        XCTAssertFalse(reopened.isEnabled(.circleClose))
    }

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }

    /// A store for C109, five days before it.
    private func makeStore(_ scheduler: ReminderSchedulerSpy, _ defaults: UserDefaults) -> ComiketReminderStore {
        let schedule = c109
        let now = ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z")!
        return ComiketReminderStore(scheduler: scheduler, defaults: defaults, now: { now }, schedule: { schedule })
    }

    private func layer(
        comiketNo: Int = 109,
        days: [(Int, String)],
        entryTimes: [String: String]
    ) throws -> EventLayer {
        try EventLayer.decode(ToolboxEventLayerFixture.data(comiketNo: comiketNo, days: days, entryTimes: entryTimes))
    }
}

/// A small event layer file: the members the Toolbox reads, and no features.
enum ToolboxEventLayerFixture {
    static func data(
        comiketNo: Int = 109,
        days: [(Int, String)] = [(1, "2026-12-29"), (2, "2026-12-30"), (3, "2026-12-31")],
        entryTimes: [String: String] = [:],
        names: [String: [String: String]] = [:],
        ticketOrder: [String]? = nil,
        notices: [[String: Any]]? = nil
    ) throws -> Data {
        let source: [String: Any] = ["kind": "official", "url": "https://www.comiket.co.jp/info-a/C109/C109CtlgNotes.pdf", "page": 18]
        let ids = ticketOrder ?? ["early-east", "early-ws", "cos-early", "am", "pm"].filter { entryTimes[$0] != nil || names[$0] != nil }
        var object: [String: Any] = [
            "type": "FeatureCollection",
            "schema": "cominavi.event-layer",
            "schemaVersion": 1,
            "comiketNo": comiketNo,
            "publishedAt": "2027-12-26T09:00:00+09:00",
            "informationAsOf": "2026-12-26",
            "days": days.map { ["day": $0.0, "date": $0.1] as [String: Any] },
            "tickets": ids.map { id -> [String: Any] in
                var ticket: [String: Any] = ["id": id, "source": source, "checkedOn": "2026-12-26"]
                if let time = entryTimes[id] { ticket["entryTime"] = time }
                if let name = names[id] { ticket["name"] = name }
                return ticket
            },
            "features": [[String: Any]](),
        ]
        if let notices { object["notices"] = notices }
        return try JSONSerialization.data(withJSONObject: object)
    }
}

private actor ReminderSchedulerSpy: ComiketNotificationScheduling {
    private var currentAuthorization: ComiketNotificationAuthorization
    private let replacementError: ReminderSchedulerTestError?
    private var requestCount = 0
    private var replacements: [[ComiketReminderRequest]] = []
    private var authorizationReads = 0
    private var readWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var holdsNext = false
    private var held: CheckedContinuation<Void, Never>?
    private var heldWaiters: [CheckedContinuation<Void, Never>] = []
    private var countWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(
        authorization: ComiketNotificationAuthorization,
        replacementError: ReminderSchedulerTestError? = nil
    ) {
        currentAuthorization = authorization
        self.replacementError = replacementError
    }

    func authorization() async -> ComiketNotificationAuthorization {
        authorizationReads += 1
        let reached = readWaiters.filter { $0.count <= authorizationReads }
        readWaiters.removeAll { $0.count <= authorizationReads }
        reached.forEach { $0.continuation.resume() }
        return currentAuthorization
    }

    /// Returns once the permission was read `count` times.
    func waitForAuthorizationReads(_ count: Int) async {
        guard authorizationReads < count else { return }
        await withCheckedContinuation { readWaiters.append((count, $0)) }
    }

    func requestAuthorization() async throws -> Bool {
        requestCount += 1
        currentAuthorization = .authorized(timeSensitiveEnabled: true)
        return true
    }

    func replaceOwnedRequests(with requests: [ComiketReminderRequest]) async throws {
        if let replacementError { throw replacementError }
        if holdsNext {
            holdsNext = false
            await withCheckedContinuation { continuation in
                held = continuation
                heldWaiters.forEach { $0.resume() }
                heldWaiters = []
            }
        }
        replacements.append(requests)
        let reached = countWaiters.filter { $0.count <= replacements.count }
        countWaiters.removeAll { $0.count <= replacements.count }
        reached.forEach { $0.continuation.resume() }
    }

    /// The next replacement stops before it lands, until `release`.
    func holdNextReplacement() {
        holdsNext = true
    }

    func waitUntilHeld() async {
        guard held == nil else { return }
        await withCheckedContinuation { heldWaiters.append($0) }
    }

    func release() {
        held?.resume()
        held = nil
    }

    /// Returns once `count` replacements have landed.
    func waitForReplacements(_ count: Int) async {
        guard replacements.count < count else { return }
        await withCheckedContinuation { countWaiters.append((count, $0)) }
    }

    func allReplacements() -> [[ComiketReminderRequest]] {
        replacements
    }

    func authorizationRequestCount() -> Int {
        requestCount
    }

    func latestRequests() -> [ComiketReminderRequest] {
        replacements.last ?? []
    }
}

/// Holds the event layer service's answer until the test opens it.
private actor ServiceGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// What the service sends in place of its first answer.
    private(set) var served: Data?

    func serve(_ data: Data) {
        served = data
    }

    func waitUntilOpen() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private enum ReminderSchedulerTestError: Error {
    case replacementFailed
}
