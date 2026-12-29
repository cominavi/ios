import Foundation
import Observation
import OSLog
import UIKit
import UserNotifications

enum ComiketReminderKind: String, CaseIterable, Identifiable, Sendable {
    /// Reception for Early Entry tickets opens.
    case reception = "reception"
    case earlyEntry = "early-entry"
    case amEntry = "am-entry"
    case pmEntry = "pm-entry"
    case circleClose = "circle-close"
    case corporateClose = "corporate-close"

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .reception: LocalizedStringResource("Early Entry reception", table: "Profile")
        case .earlyEntry: "Early Entry"
        case .amEntry: "AM Entry"
        case .pmEntry: "PM Entry"
        case .circleClose: "Circle spaces close"
        case .corporateClose: LocalizedStringResource("Corporate booths close", table: "Profile")
        }
    }

    var notificationTitle: String {
        switch self {
        case .reception: String(localized: "Early Entry reception opens in 15 minutes", table: "Profile")
        case .earlyEntry: String(localized: "Early Entry starts in 15 minutes")
        case .amEntry: String(localized: "AM Entry starts in 15 minutes")
        case .pmEntry: String(localized: "PM Entry starts in 15 minutes")
        case .circleClose: String(localized: "Circle spaces close in 15 minutes")
        case .corporateClose: String(localized: "Corporate booths close in 15 minutes", table: "Profile")
        }
    }

    var notificationDetail: String {
        switch self {
        case .reception:
            String(localized: "Your ticket is exchanged for a wristband. Have your original passport or Japanese public photo ID ready.", table: "Profile")
        case .earlyEntry:
            String(localized: "Keep your ticket, wristband, and photo ID ready.")
        case .amEntry:
            String(localized: "The AM entry queue starts moving soon.")
        case .pmEntry:
            String(localized: "PM entry begins soon. Follow current staff guidance.")
        case .circleClose, .corporateClose:
            String(localized: "Finish purchases and check your remaining plan.")
        }
    }
}

struct ComiketReminderRequest: Equatable, Sendable {
    let identifier: String
    let eventNumber: Int
    let day: Int
    let kind: ComiketReminderKind
    let fireDate: Date
    let title: String
    let body: String
}

enum ComiketEventReminderCatalog {
    static let leadTime: TimeInterval = 15 * 60

    static let tokyoCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    /// One request for each selected milestone on each selected day whose
    /// alert is still ahead, in the order they fire.
    ///
    /// Where the corporate booths close with the circle spaces (the last
    /// day), one alert stands for both and names both.
    static func requests(
        schedule: ComiketEntrySchedule,
        enabledKinds: Set<ComiketReminderKind>,
        disabledDays: Set<Int> = [],
        now: Date = Date()
    ) -> [ComiketReminderRequest] {
        schedule.days.filter { !disabledDays.contains($0.day) }.flatMap { eventDay in
            schedule.milestones.compactMap { milestone -> ComiketReminderRequest? in
                let kind = milestone.kind
                guard enabledKinds.contains(kind) else { return nil }
                let time = milestone.time(onDay: eventDay.day)
                let closesWithOther: (ComiketReminderKind) -> Bool = { other in
                    enabledKinds.contains(other) && schedule.milestone(other)?.time(onDay: eventDay.day) == time
                }
                if kind == .corporateClose, closesWithOther(.circleClose) { return nil }
                let title =
                    kind == .circleClose && closesWithOther(.corporateClose)
                    ? String(localized: "Circle spaces and corporate booths close in 15 minutes", table: "Profile")
                    : kind.notificationTitle
                let components = DateComponents(
                    timeZone: tokyoCalendar.timeZone,
                    year: eventDay.year,
                    month: eventDay.month,
                    day: eventDay.date,
                    hour: time.hour,
                    minute: time.minute
                )
                guard let eventDate = tokyoCalendar.date(from: components) else { return nil }

                let fireDate = eventDate.addingTimeInterval(-leadTime)
                guard fireDate > now else { return nil }

                let dayLabel = String(localized: "\(schedule.shortName) Day \(eventDay.day)", table: "Profile")
                return ComiketReminderRequest(
                    identifier: requestIdentifier(eventNumber: schedule.eventNumber, day: eventDay.day, kind: kind),
                    eventNumber: schedule.eventNumber,
                    day: eventDay.day,
                    kind: kind,
                    fireDate: fireDate,
                    title: title,
                    body: "\(dayLabel) · \(time.label) · \(kind.notificationDetail)"
                )
            }
        }
        .sorted { $0.fireDate < $1.fireDate }
    }

    /// Whether `kind` still has at least one reminder left to fire on any event day.
    static func hasFutureFireDate(
        for kind: ComiketReminderKind,
        schedule: ComiketEntrySchedule,
        now: Date = Date()
    ) -> Bool {
        !requests(schedule: schedule, enabledKinds: [kind], now: now).isEmpty
    }

    /// Whether a reminder can still fire on event day `day`.
    static func hasFutureFireDate(onDay day: Int, schedule: ComiketEntrySchedule, now: Date = Date()) -> Bool {
        requests(schedule: schedule, enabledKinds: Set(schedule.milestones.map(\.kind)), now: now)
            .contains { $0.day == day }
    }

    /// Whether any reminder can still be scheduled. After the last milestone the
    /// toggles would save a choice that never fires, so the UI retires them.
    static func isSchedulable(schedule: ComiketEntrySchedule, now: Date = Date()) -> Bool {
        schedule.milestones.contains { hasFutureFireDate(for: $0.kind, schedule: schedule, now: now) }
    }

    /// The Comiket is part of the identifier, so the reminders of two
    /// Comikets never replace or cancel each other by name.
    static func requestIdentifier(eventNumber: Int, day: Int, kind: ComiketReminderKind) -> String {
        "\(SystemComiketNotificationScheduler.requestPrefix).c\(eventNumber).day\(day).\(kind.rawValue)"
    }
}

enum ComiketNotificationAuthorization: Equatable, Sendable {
    case notDetermined
    case denied
    case authorized(timeSensitiveEnabled: Bool)
}

protocol ComiketNotificationScheduling: Sendable {
    func authorization() async -> ComiketNotificationAuthorization
    func requestAuthorization() async throws -> Bool
    func replaceOwnedRequests(with requests: [ComiketReminderRequest]) async throws
}

struct SystemComiketNotificationScheduler: ComiketNotificationScheduling {
    static let requestPrefix = "cominavi.event-reminder"

    func authorization() async -> ComiketNotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .authorized, .provisional, .ephemeral:
            return .authorized(timeSensitiveEnabled: settings.timeSensitiveSetting == .enabled)
        @unknown default:
            return .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        // Time Sensitive delivery is granted by the target capability and remains under the
        // person's control in Settings. UNAuthorizationOptions.timeSensitive is deprecated.
        let granted = try await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]
        )
        if granted, PushDevicePreference.isEnabled {
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        return granted
    }

    func replaceOwnedRequests(with requests: [ComiketReminderRequest]) async throws {
        let center = UNUserNotificationCenter.current()
        // A request that is added again replaces the one with its identifier,
        // so only the others are removed. An alert that stays wanted is then
        // never missing, also when an add fails.
        let wanted = Set(requests.map(\.identifier))
        let obsolete = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(Self.requestPrefix) && !wanted.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)

        for reminder in requests {
            try await center.add(Self.notificationRequest(for: reminder))
        }
    }

    static func notificationRequest(for reminder: ComiketReminderRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "cominavi-c\(reminder.eventNumber)-timetable"
        content.userInfo = [
            "event": reminder.eventNumber,
            "day": reminder.day,
            "kind": reminder.kind.rawValue,
        ]

        let calendar = ComiketEventReminderCatalog.tokyoCalendar
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: reminder.fireDate
        )
        components.timeZone = calendar.timeZone
        // Without it the system reads the year in the calendar of the device.
        // With the Japanese or the Buddhist calendar, 2026 is then another
        // year and the alert never comes.
        components.calendar = calendar
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: components,
            repeats: false
        )
        return UNNotificationRequest(
            identifier: reminder.identifier,
            content: content,
            trigger: trigger
        )
    }
}

/// The reminder choices of one Comiket on this device, and their pending
/// notifications.
@MainActor
@Observable
final class ComiketReminderStore {
    enum State: Equatable {
        case checking
        case notDetermined
        case denied
        case authorized(timeSensitiveEnabled: Bool)
    }

    private(set) var state: State = .checking
    private(set) var errorMessage: String?
    private(set) var enabledKinds: Set<ComiketReminderKind>
    /// The event days without reminders. Days are on unless turned off, so
    /// a day that the official schedule adds is on.
    private(set) var disabledDays: Set<Int>

    /// The Comiket whose choices this store keeps, or nil when no edition
    /// was valid when it was made.
    let eventNumber: Int?

    @ObservationIgnored private let scheduler: any ComiketNotificationScheduling
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let currentSchedule: @MainActor () -> ComiketEntrySchedule?
    @ObservationIgnored private var updateRevision = 0

    /// The keys carry the Comiket, so the choices made for one never turn
    /// on the reminders of the next.
    static func enabledKindsKey(eventNumber: Int) -> String {
        "comiket.event-reminders.c\(eventNumber).enabled-kinds.v1"
    }

    static func disabledDaysKey(eventNumber: Int) -> String {
        "comiket.event-reminders.c\(eventNumber).disabled-days.v1"
    }

    init(
        scheduler: any ComiketNotificationScheduling = SystemComiketNotificationScheduler(),
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { EventClock.now },
        schedule: (@MainActor () -> ComiketEntrySchedule?)? = nil
    ) {
        self.scheduler = scheduler
        self.defaults = defaults
        self.now = now
        let currentSchedule: @MainActor () -> ComiketEntrySchedule? =
            schedule ?? { ComiketEntrySchedule.current(now: now()) }
        self.currentSchedule = currentSchedule
        let eventNumber = currentSchedule()?.eventNumber
        self.eventNumber = eventNumber
        let stored = Self.storedSelection(defaults: defaults, eventNumber: eventNumber)
        enabledKinds = stored.kinds
        disabledDays = stored.disabledDays
    }

    private static func storedSelection(
        defaults: UserDefaults,
        eventNumber: Int?
    ) -> (kinds: Set<ComiketReminderKind>, disabledDays: Set<Int>) {
        guard let eventNumber else { return ([], []) }
        let persisted = Set(defaults.stringArray(forKey: enabledKindsKey(eventNumber: eventNumber)) ?? [])
        return (
            Set(ComiketReminderKind.allCases.filter { persisted.contains($0.rawValue) }),
            Set((defaults.array(forKey: disabledDaysKey(eventNumber: eventNumber)) as? [Int]) ?? [])
        )
    }

    /// The schedule the reminders follow now: this store's Comiket with the
    /// event layer the app holds. A view that reads it follows the layer.
    var schedule: ComiketEntrySchedule? {
        guard let schedule = currentSchedule(), schedule.eventNumber == eventNumber else { return nil }
        return schedule
    }

    func isEnabled(_ kind: ComiketReminderKind) -> Bool {
        enabledKinds.contains(kind)
    }

    func isDayEnabled(_ day: Int) -> Bool {
        !disabledDays.contains(day)
    }

    var isSchedulable: Bool {
        schedule.map { ComiketEventReminderCatalog.isSchedulable(schedule: $0, now: now()) } ?? false
    }

    func hasFutureFireDate(for kind: ComiketReminderKind) -> Bool {
        schedule.map { ComiketEventReminderCatalog.hasFutureFireDate(for: kind, schedule: $0, now: now()) } ?? false
    }

    func hasFutureFireDate(onDay day: Int) -> Bool {
        schedule.map { ComiketEventReminderCatalog.hasFutureFireDate(onDay: day, schedule: $0, now: now()) } ?? false
    }

    /// Reads the permission and, where notifications are allowed, sets the
    /// pending notifications again from the choices and the current
    /// schedule. This is how a corrected official time reaches a reminder
    /// that was set before the correction.
    func refresh() async {
        state = state(for: await scheduler.authorization())
        guard case .authorized = state, eventNumber != nil else { return }
        await reconcile()
    }

    func setEnabled(_ enabled: Bool, for kind: ComiketReminderKind) async {
        let mutation = applyOptimisticSelection(enabled, for: kind)
        await finishSelection(mutation)
    }

    func setEnabledOptimistically(_ enabled: Bool, for kind: ComiketReminderKind) {
        let mutation = applyOptimisticSelection(enabled, for: kind)
        Task { [weak self] in
            await self?.finishSelection(mutation)
        }
    }

    func setDayEnabled(_ enabled: Bool, day: Int) async {
        let mutation = applyOptimisticDaySelection(enabled, day: day)
        await finishSelection(mutation)
    }

    func setDayEnabledOptimistically(_ enabled: Bool, day: Int) {
        let mutation = applyOptimisticDaySelection(enabled, day: day)
        Task { [weak self] in
            await self?.finishSelection(mutation)
        }
    }

    private func applyOptimisticSelection(
        _ enabled: Bool,
        for kind: ComiketReminderKind
    ) -> ReminderSelectionMutation {
        AppTrack.userIntent(
            .eventReminderChanged,
            data: [
                "event_number": eventNumber ?? 0,
                "kind": kind.rawValue,
                "enabled": enabled,
            ]
        )
        updateRevision += 1
        errorMessage = nil
        let mutation = ReminderSelectionMutation(
            revision: updateRevision,
            enabledKind: enabled ? kind : nil,
            previousEnabledKinds: enabledKinds,
            previousDisabledDays: disabledDays
        )
        if enabled {
            enabledKinds.insert(kind)
        } else {
            enabledKinds.remove(kind)
        }
        persistSelection()
        return mutation
    }

    private func applyOptimisticDaySelection(_ enabled: Bool, day: Int) -> ReminderSelectionMutation {
        updateRevision += 1
        errorMessage = nil
        let mutation = ReminderSelectionMutation(
            revision: updateRevision,
            enabledKind: nil,
            previousEnabledKinds: enabledKinds,
            previousDisabledDays: disabledDays
        )
        if enabled {
            disabledDays.remove(day)
        } else {
            disabledDays.insert(day)
        }
        persistSelection()
        return mutation
    }

    private func finishSelection(_ mutation: ReminderSelectionMutation) async {
        let trace = Workflow(.reminder)
        do {
            var authorization = await scheduler.authorization()
            // Never ask for notification permission for a milestone that already passed.
            if let kind = mutation.enabledKind, authorization == .notDetermined,
                hasFutureFireDate(for: kind)
            {
                _ = try await scheduler.requestAuthorization()
                authorization = await scheduler.authorization()
            }
            guard mutation.revision == updateRevision else { return }
            state = state(for: authorization)

            if let kind = mutation.enabledKind {
                guard case .authorized = authorization else {
                    trace.finish(.denied)
                    enabledKinds.remove(kind)
                    persistSelection()
                    return
                }
            }
            guard case .authorized = authorization else {
                // The choice is kept, but without permission nothing can be
                // delivered, so nothing stays pending either.
                try await scheduleSelection(permitted: false)
                trace.finish(.denied)
                return
            }
            try await scheduleSelection()
            trace.finish(.success)
        } catch {
            trace.finish(.failure(error))
            guard mutation.revision == updateRevision else { return }
            enabledKinds = mutation.previousEnabledKinds
            disabledDays = mutation.previousDisabledDays
            persistSelection()
            errorMessage = error.localizedDescription
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    private func reconcile() async {
        do {
            try await scheduleSelection()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The last replacement of the pending notifications by any store.
    ///
    /// Notification Settings and the launch refresher each have a store. A
    /// replacement removes and then adds, so two at once could leave the
    /// older set pending. They run one after the other, and each reads the
    /// stored choices when its turn comes, so the last one always sets what
    /// the person chose last.
    private static var lastReplacement: Task<Void, Error>?

    private func scheduleSelection(permitted: Bool = true) async throws {
        while true {
            let scheduledRevision = updateRevision
            let replacement = Task { @MainActor [self, previous = Self.lastReplacement] in
                _ = await previous?.result
                readStoredSelection()
                let requests = !permitted ? [] : schedule.map {
                    ComiketEventReminderCatalog.requests(
                        schedule: $0,
                        enabledKinds: enabledKinds,
                        disabledDays: disabledDays,
                        now: now()
                    )
                } ?? []
                try await scheduler.replaceOwnedRequests(with: requests)
            }
            Self.lastReplacement = replacement
            try await replacement.value
            guard scheduledRevision != updateRevision else { return }
        }
    }

    /// Takes the choices another store saved since this one read them.
    private func readStoredSelection() {
        let stored = Self.storedSelection(defaults: defaults, eventNumber: eventNumber)
        if stored.kinds != enabledKinds { enabledKinds = stored.kinds }
        if stored.disabledDays != disabledDays { disabledDays = stored.disabledDays }
    }

    private func persistSelection() {
        guard let eventNumber else { return }
        defaults.set(enabledKinds.map(\.rawValue).sorted(), forKey: Self.enabledKindsKey(eventNumber: eventNumber))
        defaults.set(disabledDays.sorted(), forKey: Self.disabledDaysKey(eventNumber: eventNumber))
    }

    private func state(for authorization: ComiketNotificationAuthorization) -> State {
        switch authorization {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized(let timeSensitiveEnabled):
            .authorized(timeSensitiveEnabled: timeSensitiveEnabled)
        }
    }
}

private struct ReminderSelectionMutation: Sendable {
    let revision: Int
    /// The milestone that was turned on, for which permission may be asked.
    let enabledKind: ComiketReminderKind?
    let previousEnabledKinds: Set<ComiketReminderKind>
    let previousDisabledDays: Set<Int>
}

/// Keeps the pending reminders in step with the schedule without a visit
/// to Notification Settings: once at launch, and again whenever the event
/// layer brings other days or entry times.
@MainActor
final class ComiketReminderRefresher {
    static let shared = ComiketReminderRefresher()

    private let makeStore: @MainActor () -> ComiketReminderStore
    private let log = Logger(subsystem: "ComiNavi", category: "EventReminders")
    private var isStarted = false
    private var scheduled: Signature?
    /// One refresh at a time, in order, so the notifications of an older
    /// schedule never land after those of a newer one.
    private var refresh: Task<Void, Never>?

    /// What the pending notifications depend on.
    private struct Signature: Equatable {
        let eventNumber: Int
        let days: [ComiketToolboxEventDay]
        let milestones: [ComiketReminderMilestone]
    }

    init(makeStore: @escaping @MainActor () -> ComiketReminderStore = { ComiketReminderStore() }) {
        self.makeStore = makeStore
    }

    /// Reads the layer the app holds, and asks the service for a newer one:
    /// the map asks only for the open catalog's Comiket, and a person with
    /// reminders may not open the map before the day.
    func start(store: EventLayerStore = .shared, now: Date = EventClock.now) {
        guard !isStarted else { return }
        isStarted = true
        if let edition = ComiketToolboxEdition.current(forEventNumber: nil, now: now) {
            store.load(comiketNo: edition.eventNumber)
        }
        refreshLayer(store: store, now: now)
        observe(store: store, now: now)
    }

    /// Asks the service for the layer of the Comiket that the reminders are
    /// for. Also on each return to the foreground: iOS keeps the app in memory
    /// for days, and the open catalog can be another Comiket's.
    func refreshLayer(store: EventLayerStore = .shared, now: Date = EventClock.now) {
        guard isStarted, let edition = ComiketToolboxEdition.current(forEventNumber: nil, now: now) else { return }
        Task { await store.refresh(comiketNo: edition.eventNumber) }
    }

    func refreshLayerIfDue(store: EventLayerStore = .shared, now: Date = EventClock.now) {
        guard isStarted, let edition = ComiketToolboxEdition.current(forEventNumber: nil, now: now) else { return }
        Task { await store.refreshIfDue(comiketNo: edition.eventNumber) }
    }

    /// The refresh that is running or ran last, for a test to wait for.
    func settle() async {
        await refresh?.value
    }

    private func observe(store: EventLayerStore, now: Date) {
        let signature = withObservationTracking {
            ComiketEntrySchedule.current(now: now, store: store).map {
                Signature(eventNumber: $0.eventNumber, days: $0.days, milestones: $0.milestones)
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe(store: store, now: now) }
        }
        guard signature != scheduled else { return }
        scheduled = signature
        guard signature != nil else { return }
        refresh = Task { [previous = refresh, makeStore, log] in
            await previous?.value
            let reminders = makeStore()
            await reminders.refresh()
            // Nobody is looking at a screen that could show the failure.
            if let message = reminders.errorMessage {
                log.error("Event reminders not rescheduled: \(message, privacy: .public)")
            }
        }
    }
}
