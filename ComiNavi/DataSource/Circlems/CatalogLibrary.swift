import Foundation
import Observation
import OSLog

enum CatalogDataMode: String, CaseIterable, Hashable, Sendable {
    case cominavi
    case circlems
    case demo

    var displayName: String {
        switch self {
        case .cominavi:
            "ComiNavi"
        case .circlems:
            "Circle.ms"
        case .demo:
            String(localized: "Demo data")
        }
    }

}

struct CatalogEvent: Identifiable, Hashable, Sendable {
    /// Circle.ms's stable event identifier used by all event-scoped API calls.
    let id: Int
    /// The public Comiket number stored in the catalog database, such as 108.
    let number: Int

    var shortName: String { "C\(number)" }
    var displayName: String { String(localized: "Comic Market \(number)") }
    var scheduledDateRange: CatalogEventDateRange? { Self.knownDateRanges[number] }

    private static let knownDateRanges: [Int: CatalogEventDateRange] = [
        100: .init(start: (2022, 8, 13), end: (2022, 8, 14)),
        101: .init(start: (2022, 12, 30), end: (2022, 12, 31)),
        102: .init(start: (2023, 8, 12), end: (2023, 8, 13)),
        103: .init(start: (2023, 12, 30), end: (2023, 12, 31)),
        104: .init(start: (2024, 8, 11), end: (2024, 8, 12)),
        105: .init(start: (2024, 12, 29), end: (2024, 12, 30)),
        106: .init(start: (2025, 8, 16), end: (2025, 8, 17)),
        107: .init(start: (2025, 12, 30), end: (2025, 12, 31)),
        108: .init(start: (2026, 8, 15), end: (2026, 8, 16)),
        109: .init(start: (2026, 12, 29), end: (2026, 12, 31)),
    ]

    static func available(from response: CirclemsAPI.EventListResponseData) -> [CatalogEvent] {
        response.list
            .filter {
                $0.eventID <= response.latestEventID
                    && $0.eventNumber <= response.latestEventNumber
            }
            .map { CatalogEvent(id: $0.eventID, number: $0.eventNumber) }
            .uniqued(on: \.id)
            .sorted {
                if $0.number != $1.number { return $0.number > $1.number }
                return $0.id > $1.id
            }
    }

    static func preferred(in events: [CatalogEvent], persistedEventID: Int?) -> CatalogEvent? {
        events.first { $0.id == persistedEventID } ?? events.first
    }
}

struct CatalogEventDateRange: Hashable, Sendable {
    let start: DateComponents
    let end: DateComponents

    init(
        start: (year: Int, month: Int, day: Int),
        end: (year: Int, month: Int, day: Int)
    ) {
        self.start = DateComponents(year: start.year, month: start.month, day: start.day)
        self.end = DateComponents(year: end.year, month: end.month, day: end.day)
    }

    func dates(in calendar: Calendar) -> (start: Date, end: Date)? {
        guard let start = CatalogDateFormatting.date(of: start, calendar: calendar),
              let end = CatalogDateFormatting.date(of: end, calendar: calendar)
        else { return nil }

        return (start, end)
    }
}

protocol CatalogEventServicing: Sendable {
    func eventList() async throws -> CirclemsAPI.EventListResponse
    func catalogBase(eventID: Int) async throws -> CirclemsAPI.CatalogBaseResponse
}

struct CirclemsCatalogEventService: CatalogEventServicing {
    func eventList() async throws -> CirclemsAPI.EventListResponse {
        try await CirclemsAPI.getEventList()
    }

    func catalogBase(eventID: Int) async throws -> CirclemsAPI.CatalogBaseResponse {
        try await CirclemsAPI.getCatalogBase(eventId: eventID)
    }
}

protocol CatalogSource: Sendable {
    var mode: CatalogDataMode { get }
    /// The Comikets that open without the network, newest first.
    func installedEvents() async throws -> [CatalogEvent]
    /// The Comikets that the source lists now, newest first.
    func availableEvents() async throws -> [CatalogEvent]
    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration
    /// Installs the listed version of `event` beside the open one, when it
    /// is another version than `openDigest`. It does not change the open
    /// files. Returns whether another version is now installed.
    func installUpdate(for event: CatalogEvent, openDigest: String) async throws -> Bool
    func recoveryConfiguration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration
}

extension CatalogSource {
    func installedEvents() async throws -> [CatalogEvent] { [] }

    func installUpdate(for event: CatalogEvent, openDigest: String) async throws -> Bool { false }

    func configuration(for event: CatalogEvent) async throws -> CatalogDataSourceConfiguration {
        try await configuration(for: event, progress: nil)
    }

    func recoveryConfiguration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        try await configuration(for: event, progress: progress)
    }
}

struct CirclemsCatalogSource: CatalogSource {
    let mode = CatalogDataMode.circlems
    private let service: any CatalogEventServicing

    init(service: any CatalogEventServicing = CirclemsCatalogEventService()) {
        self.service = service
    }

    func availableEvents() async throws -> [CatalogEvent] {
        let response = try await service.eventList()
        let events = CatalogEvent.available(from: response.response)

        return events
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        let response = try await service.catalogBase(eventID: event.id)
        guard let mainURL = URL(string: response.response.url.textdbSqlite3UrlSsl),
              let imageURL = URL(string: response.response.url.imagedb1UrlSsl)
        else {
            throw CatalogLibraryError.invalidDatabaseURL
        }

        return CatalogDataSourceConfiguration(
            eventID: event.id,
            eventNumber: event.number,
            main: .init(
                digest: response.response.md5.textdbSqlite3UrlSsl,
                origin: .remote(mainURL)
            ),
            image: .init(
                digest: response.response.md5.imagedb1UrlSsl,
                origin: .remote(imageURL)
            ),
            enrichment: CatalogEnrichmentConfiguration.bundled(eventNumber: event.number),
            allowsBookmarkSync: true,
            allowsRemoteMetadata: true,
            // Provider mirroring remains opt-in after an explicit import/link
            // confirmation; merely selecting the debug source is not consent.
            allowsCirclemsFavoriteMirror: false
        )
    }
}

struct DemoCatalogSource: CatalogSource {
    static let c104 = CatalogEvent(id: 190, number: 104)
    static var remoteBaseURL: URL {
        AppEnvironment.current.serviceOrigin
            .appending(path: "api/v2/review-demo/catalogs/c104/v2")
    }

    let mode = CatalogDataMode.demo
    private let resourceDirectory: URL?
    private let remoteBaseURL: URL

    init(
        resourceDirectory: URL? = nil,
        remoteBaseURL: URL = Self.remoteBaseURL
    ) {
        self.resourceDirectory = resourceDirectory
        self.remoteBaseURL = remoteBaseURL
    }

    /// The app bundle, when it carries both demo databases. Debug builds
    /// bundle them (Git LFS), so demo data opens offline from the bundle
    /// instead of downloading the same files from the service. TestFlight
    /// excludes the files and keeps the download.
    static var bundledResourceDirectory: URL? {
        #if DEBUG
        // `-cominavi-scenario-fictional-catalog`: invented circles for App
        // Store screenshots, read from the Mac's disk.
        if let fictional = ScenarioFictionalCatalog.current {
            return fictional.directory
        }
        guard let directory = Bundle.main.resourceURL,
              ["demo-c104-main.sqlite", "demo-c104-images.sqlite"].allSatisfy({
                  FileManager.default.fileExists(
                      atPath: directory.appendingPathComponent($0).path
                  )
              })
        else { return nil }
        return directory
        #else
        return nil
        #endif
    }

    func availableEvents() async throws -> [CatalogEvent] {
        [Self.c104]
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        guard event == Self.c104 else {
            throw CatalogLibraryError.demoEventUnavailable
        }

        let main = try databaseConfiguration(
            localName: "demo-c104-main.sqlite",
            remoteName: "main.sqlite.gz",
            localDigest: Self.localDigests.main,
            remoteDigest: "caf7b90c8afa825db4c432bf74d243f5"
        )
        let image = try databaseConfiguration(
            localName: "demo-c104-images.sqlite",
            remoteName: "images.sqlite.gz",
            localDigest: Self.localDigests.image,
            remoteDigest: "4f346666881db2656b3b60b099440d95"
        )
        return CatalogDataSourceConfiguration(
            eventID: event.id,
            eventNumber: event.number,
            main: main,
            image: image,
            enrichment: nil,
            allowsBookmarkSync: false,
            allowsRemoteMetadata: false
        )
    }

    /// The SHA-256 digests of the local databases. They key the map index.
    private static var localDigests: (main: String, image: String) {
        #if DEBUG
        if let fictional = ScenarioFictionalCatalog.current {
            return (fictional.mainDigest, fictional.imageDigest)
        }
        #endif
        return (
            "b30db58d09de7095fbeba0e6132565928327388975c4c0940e6f3ed63219f146",
            "98c3a14c99d01a63c82200b3f5c59c702c4ee4782f5f886cd050f85bb04229c8"
        )
    }

    private func databaseConfiguration(
        localName: String,
        remoteName: String,
        localDigest: String,
        remoteDigest: String
    ) throws -> CatalogDatabaseConfiguration {
        guard resourceDirectory != nil else {
            return CatalogDatabaseConfiguration(
                digest: remoteDigest,
                origin: .remote(remoteBaseURL.appendingPathComponent(remoteName))
            )
        }
        return CatalogDatabaseConfiguration(
            digest: localDigest,
            origin: .local(try resourceURL(named: localName))
        )
    }

    private func resourceURL(named name: String) throws -> URL {
        guard let url = CatalogResourceLocator.url(
            named: name,
            resourceDirectory: resourceDirectory
        ) else {
            throw CatalogLibraryError.missingDemoDatabase(name)
        }
        return url
    }
}

enum CatalogResourceLocator {
    static func url(
        named name: String,
        resourceDirectory: URL? = nil
    ) -> URL? {
        if let resourceDirectory {
            let url = resourceDirectory.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }

        guard let resources = Bundle.main.resourceURL,
              let enumerator = FileManager.default.enumerator(
                at: resources,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              )
        else { return nil }

        for case let url as URL in enumerator where url.lastPathComponent == name {
            return url
        }
        return nil
    }
}

@MainActor
@Observable
final class CatalogLibrary {
    enum Phase: Equatable {
        case idle
        case discovering
        case loading(CatalogEvent)
        case downloading(CatalogEvent, Readiness.Progress)
        case ready
        case failed(String)
    }

    enum FailureRecovery: Equatable {
        case retry
        case redownload
    }

    private(set) var mode: CatalogDataMode
    private(set) var events: [CatalogEvent] = []
    private(set) var selectedEvent: CatalogEvent?
    private(set) var dataSource: CirclemsDataSource?
    private(set) var phase: Phase = .idle
    private(set) var errorMessage: String?
    private(set) var failureRecovery: FailureRecovery = .retry
    /// The Comiket list is being requested while a catalog is open.
    private(set) var isRefreshingEvents = false
    /// The last request for the Comiket list failed, so `events` may miss a
    /// newer Comiket. It stays until a request succeeds.
    private(set) var eventListRefreshFailed = false
    /// A newer version of the open catalog is being installed beside it.
    private(set) var isInstallingUpdate = false
    /// The list has not been requested yet, because an installed catalog is
    /// opening first.
    private var owesListRefresh = false

    /// No request for the Comiket list runs or is still owed, so `events` is
    /// the best answer for now.
    var isEventListSettled: Bool { !isRefreshingEvents && !owesListRefresh }

    @ObservationIgnored private let sources: [CatalogDataMode: any CatalogSource]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// The moment that decides which event day is today. `EventClock` in the
    /// app, so a Debug launch can set it.
    @ObservationIgnored private let eventNow: () -> Date
    @ObservationIgnored private var operationTask: Task<Void, Never>?
    @ObservationIgnored private var pendingDataSource: CirclemsDataSource?
    @ObservationIgnored private var recoveryEvent: CatalogEvent?
    /// The account that the catalog opened for, also while it still loads.
    @ObservationIgnored private var accountID: String?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var eventsRefreshedAt: Date?
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    /// The newest update of each Comiket, kept after a cancellation: it may
    /// still write its partial file until its task ends.
    @ObservationIgnored private var updateTasks: [CatalogEvent: Task<Void, Never>] = [:]
    /// The list was refreshed, or an update was cut short, and the open
    /// catalog has not been compared with the listed version since.
    @ObservationIgnored private var owesUpdateCheck = false
    @ObservationIgnored private var failedUpdate: (event: CatalogEvent, at: Date)?
    /// The version of the open catalog, or nil once a newer one is installed
    /// beside it.
    @ObservationIgnored private var openDigest: String?

    /// A return to the foreground asks for the list again after this time.
    private static let eventListLifetime: TimeInterval = 5 * 60
    private static let updateRetryDelay: TimeInterval = 30 * 60

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "llc.mikunet.cominavi",
        category: "CatalogLibrary"
    )

    init(
        service: any CatalogEventServicing = CirclemsCatalogEventService(),
        defaults: UserDefaults = .standard,
        initialMode: CatalogDataMode? = nil
    ) {
        var sources: [CatalogDataMode: any CatalogSource] = [
            .cominavi: CominaviCatalogSource(),
            .demo: DemoCatalogSource(resourceDirectory: DemoCatalogSource.bundledResourceDirectory),
        ]
        #if DEBUG || COMINAVI_STAGING
        sources[.circlems] = CirclemsCatalogSource(service: service)
        #endif
        #if DEBUG
        // `-cominavi-scenario-catalog`: the held source stands in for the
        // demo catalog that a scenario opens, or, for `failed-download`, for
        // the ComiNavi catalog, which the scenario then opens instead.
        var heldMode: CatalogDataMode?
        if let hold = AppScenario.current?.catalogHold {
            sources[hold.catalogMode] = ScenarioHeldCatalogSource(hold: hold)
            heldMode = hold.catalogMode
        }
        #else
        let heldMode: CatalogDataMode? = nil
        #endif
        self.sources = sources
        self.defaults = defaults
        now = Date.init
        eventNow = { EventClock.now }
        mode = Self.initialMode(
            explicit: initialMode ?? heldMode,
            defaults: defaults,
            availableModes: Set(sources.keys)
        )
    }

    init(
        sources: [CatalogDataMode: any CatalogSource],
        defaults: UserDefaults,
        initialMode: CatalogDataMode,
        now: @escaping () -> Date = Date.init,
        eventNow: @escaping () -> Date = { EventClock.now }
    ) {
        precondition(sources[initialMode] != nil, "The initial catalog mode needs a source adapter.")
        self.sources = sources
        self.defaults = defaults
        mode = initialMode
        self.now = now
        self.eventNow = eventNow
    }

    var availableModes: [CatalogDataMode] {
        CatalogDataMode.allCases.filter { sources[$0] != nil }
    }

    var isSwitching: Bool {
        switch phase {
        case .loading, .downloading:
            return dataSource?.readiness == .ready
        default:
            break
        }
        return false
    }

    /// The Comiket that is loading while the current catalog stays open.
    var switchTarget: CatalogEvent? {
        guard isSwitching else { return nil }
        switch phase {
        case .loading(let event), .downloading(let event, _):
            return event
        default:
            return nil
        }
    }

    func start() {
        guard phase == .idle || dataSource == nil,
              let source = sources[mode]
        else { return }

        operationTask?.cancel()
        let trace = Workflow(.discovery)
        phase = .discovering
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = nil
        operationTask = Task { [weak self, source] in
            do {
                trace.phase("catalog.installed")
                // An installed catalog opens without the service. Its list
                // request starts after it opens, because the answer may name
                // a newer version, and opening that one needs a download.
                let installed = await Self.installedEvents(of: source)
                try Task.checkCancellation()
                guard let self else { return }
                if let selected = installed.first(where: { $0.id == self.persistedEventID }) {
                    self.events = installed
                    self.owesListRefresh = true
                    trace.finish(.ready, [.installed: 1])
                    self.load(selected)
                    return
                }

                var availableEvents: [CatalogEvent]
                do {
                    trace.phase("catalog.list")
                    availableEvents = try await Workflow.$current.withValue(trace) { try await Self.listedEvents(of: source) }
                    try Task.checkCancellation()
                    self.eventListRefreshFailed = false
                    self.eventsRefreshedAt = self.now()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    Self.logListFailure(error)
                    // Ask again: the account may be verified only now.
                    let installed = await Self.installedEvents(of: source)
                    try Task.checkCancellation()
                    guard !installed.isEmpty else { throw error }
                    availableEvents = installed
                    self.eventListRefreshFailed = true
                }

                self.events = availableEvents
                let preferredEvent = CatalogEvent.preferred(
                    in: availableEvents,
                    persistedEventID: self.persistedEventID
                ) ?? availableEvents[0]
                trace.finish(self.eventListRefreshFailed ? .degraded : .ready, [.installed: 0])
                self.load(preferredEvent)
            } catch is CancellationError {
                trace.finish(.cancelled)
                return
            } catch {
                trace.finish(.failure(error))
                guard let self else { return }
                if self.fallbackToCominaviCatalogIfNeeded(for: error) {
                    return
                }
                self.phase = .failed(error.localizedDescription)
                self.errorMessage = error.localizedDescription
                self.failureRecovery = .retry
            }
        }
    }

    /// Asks the service for the Comiket list again and keeps the open
    /// catalog. A failure keeps the current list and sets
    /// `eventListRefreshFailed`. Only the ComiNavi catalog has installed
    /// files that can open before the list is known.
    func refreshEvents() {
        guard mode == .cominavi,
              refreshTask == nil,
              !events.isEmpty,
              let source = sources[mode]
        else { return }
        // The refresh that waits for the installed catalog covers this one.
        switch phase {
        case .loading, .downloading:
            if owesListRefresh { return }
        default:
            break
        }

        owesListRefresh = false
        isRefreshingEvents = true
        refreshTask = Task { [weak self, source] in
            let result: Result<[CatalogEvent], any Error>
            do {
                result = .success(try await Self.listedEvents(of: source))
            } catch {
                result = .failure(error)
            }
            // A cancelled refresh belongs to an earlier session.
            guard !Task.isCancelled, let self else { return }
            self.refreshTask = nil
            self.isRefreshingEvents = false
            switch result {
            case .success(let listed):
                // The open Comiket, and one that is opening, stay listed
                // even when the service no longer names them.
                let inUse = [self.selectedEvent, self.currentEvent].compactMap { $0 }
                self.events = (listed + inUse)
                    .uniqued(on: \.id)
                    .sorted { $0.number > $1.number }
                self.eventListRefreshFailed = false
                self.eventsRefreshedAt = self.now()
                self.owesUpdateCheck = true
                self.installUpdateForOpenCatalog()
            case .failure(let error):
                Self.logListFailure(error)
                self.eventListRefreshFailed = true
                self.eventsRefreshedAt = nil
            }
        }
    }

    /// Installs a newer version of the open catalog beside it. The open file
    /// does not change; the next time this Comiket opens, the new one is
    /// used. It runs at most once for each refreshed list, one at a time.
    private func installUpdateForOpenCatalog() {
        guard owesUpdateCheck,
              phase == .ready,
              !isInstallingUpdate,
              let openDigest,
              let event = selectedEvent,
              let source = sources[mode]
        else { return }

        owesUpdateCheck = false
        if let failedUpdate,
           failedUpdate.event == event,
           isRecent(failedUpdate.at, within: Self.updateRetryDelay)
        { return }

        isInstallingUpdate = true
        let previousUpdate = updateTasks[event]
        let task = Task { [weak self, source] in
            await previousUpdate?.value
            guard !Task.isCancelled else { return }
            var isInstalled = false
            var hasFailed = false
            do {
                isInstalled = try await source.installUpdate(for: event, openDigest: openDigest)
            } catch {
                hasFailed = true
                if !Task.isCancelled {
                    Self.logger.error(
                        "Catalog update failed: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.failedUpdate = hasFailed ? (event, self.now()) : nil
            self.isInstallingUpdate = false
            if isInstalled { self.openDigest = nil }
        }
        updateTask = task
        updateTasks[event] = task
    }

    /// For a return to the foreground: asks for the list unless the last
    /// request succeeded in the last few minutes.
    func refreshEventsIfStale() {
        if let eventsRefreshedAt,
           isRecent(eventsRefreshedAt, within: Self.eventListLifetime)
        { return }
        refreshEvents()
    }

    private func isRecent(_ date: Date, within interval: TimeInterval) -> Bool {
        // A clock that moved back makes the age unknown, not recent.
        (0 ..< interval).contains(now().timeIntervalSince(date))
    }

    /// Starts the work that waited while a catalog was opening.
    private func resumeBackgroundWork() {
        if owesListRefresh { refreshEvents() } else { installUpdateForOpenCatalog() }
    }

    private func cancelUpdate() {
        guard isInstallingUpdate else { return }
        updateTask?.cancel()
        isInstallingUpdate = false
        owesUpdateCheck = true
    }

    /// Ends the work that runs behind an open catalog, for a sign-out or a
    /// change of source.
    private func cancelBackgroundWork() {
        refreshTask?.cancel()
        refreshTask = nil
        owesListRefresh = false
        isRefreshingEvents = false
        eventListRefreshFailed = false
        eventsRefreshedAt = nil
        openDigest = nil
        cancelUpdate()
        owesUpdateCheck = false
        failedUpdate = nil
    }

    private static func installedEvents(of source: any CatalogSource) async -> [CatalogEvent] {
        do {
            return try await source.installedEvents()
        } catch {
            logger.error(
                "Installed catalogs could not be read: \(error.localizedDescription, privacy: .public)"
            )
            return []
        }
    }

    private static func listedEvents(of source: any CatalogSource) async throws -> [CatalogEvent] {
        let events = try await source.availableEvents()
        guard !events.isEmpty else { throw CatalogLibraryError.noAvailableCatalogs }
        return events
    }

    private static func logListFailure(_ error: any Error) {
        logger.error(
            "Comiket list request failed: \(error.localizedDescription, privacy: .public)"
        )
    }

    /// The Comiket that the catalog tabs show or are working on: the one
    /// being opened or downloaded, the one that failed, or else the open
    /// one. `selectedEvent` is set only once a catalog opens, so during a
    /// first load it is still `nil`.
    var currentEvent: CatalogEvent? {
        switch phase {
        case .loading(let event), .downloading(let event, _):
            event
        case .failed:
            recoveryEvent ?? selectedEvent
        case .idle, .discovering, .ready:
            selectedEvent
        }
    }

    func select(_ event: CatalogEvent) {
        guard events.contains(event), event != selectedEvent else { return }
        // Choosing the Comiket that is already opening keeps its load.
        if case .loading(let loading) = phase, loading == event { return }
        if case .downloading(let loading, _) = phase, loading == event { return }
        load(event)
    }

    func preferredDay(
        forEventNumber eventNumber: Int,
        availableDayIndices: [Int]
    ) -> Int? {
        guard let firstDay = availableDayIndices.first else { return nil }

        let storedDay = defaults.object(
            forKey: selectedDayDefaultsKey(eventNumber: eventNumber)
        ) as? Int
        guard let storedDay, availableDayIndices.contains(storedDay) else {
            return firstDay
        }
        return storedDay
    }

    func rememberSelectedDay(
        _ day: Int,
        forEventNumber eventNumber: Int,
        availableDayIndices: [Int]
    ) {
        guard availableDayIndices.contains(day) else { return }
        defaults.set(day, forKey: selectedDayDefaultsKey(eventNumber: eventNumber))
    }

    /// The day that a catalog opens on: today's day when `takeTodaysDay`
    /// gives it, else the day that the person last viewed, else the first.
    func dayToOpen(forEventNumber eventNumber: Int, days: [UFDSchema.Day]) -> Int? {
        takeTodaysDay(forEventNumber: eventNumber, days: days)
            ?? preferredDay(
                forEventNumber: eventNumber,
                availableDayIndices: days.map(\.dayIndex)
            )
    }

    /// Today's day of the Comiket, once on each of its dates. The first call
    /// on an event date, from 05:00 at the venue, returns that day and makes
    /// it the remembered day. Every later call returns nil, so a day that the
    /// person then chooses stays until 05:00 on the next date. Nil on every
    /// other date.
    ///
    /// Without this the app opened on the day last viewed, which on Day 2
    /// and Day 3 is the wrong hall plan and circle list for most people.
    func takeTodaysDay(forEventNumber eventNumber: Int, days: [UFDSchema.Day]) -> Int? {
        guard let today = dueDay(forEventNumber: eventNumber, days: days) else { return nil }
        defaults.set(today, forKey: todaysDayTakenDefaultsKey(eventNumber: eventNumber))
        // The view reports no change when today's day is already on screen,
        // so the remembered day is set here, not left to that report.
        defaults.set(today, forKey: selectedDayDefaultsKey(eventNumber: eventNumber))
        return today
    }

    /// Whether `takeTodaysDay` would give a day now. It uses up nothing.
    func isTodaysDayDue(forEventNumber eventNumber: Int, days: [UFDSchema.Day]) -> Bool {
        dueDay(forEventNumber: eventNumber, days: days) != nil
    }

    private func dueDay(forEventNumber eventNumber: Int, days: [UFDSchema.Day]) -> Int? {
        guard let today = todaysDay(in: days) else { return nil }
        let key = todaysDayTakenDefaultsKey(eventNumber: eventNumber)
        return defaults.object(forKey: key) as? Int == today ? nil : today
    }

    /// Remembers `day` and uses up today's day without choosing it. The
    /// person chose the day, or a shared location link shows it; a return to
    /// the app must not then replace that day with today's. Before 05:00
    /// nothing is used up, and the morning still shows today's day. A day
    /// that the catalog does not have, from a damaged link, does nothing.
    func keepDayToday(_ day: Int, forEventNumber eventNumber: Int, days: [UFDSchema.Day]) {
        guard days.contains(where: { $0.dayIndex == day }) else { return }
        rememberSelectedDay(
            day,
            forEventNumber: eventNumber,
            availableDayIndices: days.map(\.dayIndex)
        )
        guard let today = todaysDay(in: days) else { return }
        defaults.set(today, forKey: todaysDayTakenDefaultsKey(eventNumber: eventNumber))
    }

    /// The index of the catalog day that is today at the venue, wherever
    /// the device is: one rule with the plan's event-day sync.
    ///
    /// Nil between midnight and 05:00. A person who looks at the next days
    /// late at night must still open on the correct day in the morning, so
    /// those hours neither show nor use up the day that starts.
    private func todaysDay(in days: [UFDSchema.Day]) -> Int? {
        let now = eventNow()
        let day = SharedPlanEventDaySyncHold.eventDay(days, at: now)
        let dayBeforeTheNight = SharedPlanEventDaySyncHold.eventDay(
            days, at: now.addingTimeInterval(-Self.nightAfterMidnight))
        return day == dayBeforeTheNight ? day : nil
    }

    private static let nightAfterMidnight: TimeInterval = 5 * 60 * 60

    func selectMode(_ newMode: CatalogDataMode) {
        guard newMode != mode, sources[newMode] != nil else { return }

        cancelBackgroundWork()
        operationTask?.cancel()
        pendingDataSource?.cancelPreparation()
        pendingDataSource = nil
        dataSource?.cancelPreparation()
        dataSource = nil
        events = []
        selectedEvent = nil
        phase = .idle
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = nil
        mode = newMode
        defaults.set(newMode.rawValue, forKey: modeDefaultsKey)
    }

    func retry() {
        if failureRecovery == .redownload, let recoveryEvent {
            load(recoveryEvent, recoversFailedDownload: true)
        } else if let selectedEvent {
            load(selectedEvent)
        } else {
            phase = .idle
            start()
        }
    }

    /// Abandons a switch to another Comiket and keeps the open catalog. A
    /// first load has nothing to fall back to, so the loading surface owns
    /// its recovery instead.
    func cancelPendingLoad() {
        guard isSwitching, let selectedEvent else { return }

        operationTask?.cancel()
        operationTask = nil
        pendingDataSource?.cancelPreparation()
        pendingDataSource = nil
        // A late progress callback checks for `.ready` and stays quiet.
        phase = .ready
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = selectedEvent
        resumeBackgroundWork()
    }

    func dismissError() {
        errorMessage = nil
    }

    /// Opens the catalog for the account that signed in. An expired session
    /// leaves the catalog open, with the favorites of its account. When a
    /// different account signs in, the catalog closes and opens again with
    /// the favorites of that account. Returns whether it closed.
    @discardableResult
    func open(forAccount publicUserID: String) -> Bool {
        let openedAccounts = [
            accountID,
            dataSource?.userDataAccountID,
            pendingDataSource?.userDataAccountID,
        ].compactMap { $0 }
        accountID = publicUserID
        let belongsToAnotherAccount = openedAccounts.contains { $0 != publicUserID }
        if belongsToAnotherAccount { reset() }
        if phase == .idle { start() }
        return belongsToAnotherAccount
    }

    func reset() {
        cancelBackgroundWork()
        operationTask?.cancel()
        operationTask = nil
        pendingDataSource?.cancelPreparation()
        pendingDataSource = nil
        dataSource?.cancelPreparation()
        dataSource = nil
        events = []
        selectedEvent = nil
        phase = .idle
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = nil
    }

    private func load(_ event: CatalogEvent, recoversFailedDownload: Bool = false) {
        guard let source = sources[mode] else { return }

        operationTask?.cancel()
        pendingDataSource?.cancelPreparation()
        pendingDataSource = nil
        if dataSource?.readiness != .ready {
            dataSource?.cancelPreparation()
            dataSource = nil
            selectedEvent = nil
        }
        phase = .loading(event)
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = event
        cancelUpdate()
        // Two installs of one Comiket would write the same partial file.
        let previousUpdate = updateTasks[event]

        operationTask = Task { [weak self, source] in
            let trace = Workflow(.catalog, [.cached: self?.dataSource?.readiness == .ready ? 1 : 0])
            trace.phase("catalog.wait")
            var candidate: CirclemsDataSource?
            do {
                await previousUpdate?.value
                try Task.checkCancellation()
                let progress: @MainActor @Sendable (Readiness.Progress) -> Void = {
                    [weak self] progress in
                    guard let self, self.phase != .ready else { return }
                    self.phase = .downloading(event, progress)
                }
                trace.phase("catalog.configuration")
                let configuration = try await Workflow.$current.withValue(trace) {
                    if recoversFailedDownload {
                        try await source.recoveryConfiguration(for: event, progress: progress)
                    } else {
                        try await source.configuration(for: event, progress: progress)
                    }
                }
                try Task.checkCancellation()
                guard let self else { return }

                self.phase = .loading(event)

                let nextDataSource = CirclemsDataSource(configuration: configuration)
                candidate = nextDataSource
                self.pendingDataSource = nextDataSource

                if self.dataSource?.readiness != .ready {
                    self.dataSource = nextDataSource
                    self.selectedEvent = event
                    self.openDigest = configuration.main.digest
                }

                trace.phase("catalog.prepare")
                try await nextDataSource.waitUntilReady()
                try Task.checkCancellation()
                guard self.pendingDataSource === nextDataSource else {
                    throw CancellationError()
                }

                if let currentDataSource = self.dataSource,
                   currentDataSource !== nextDataSource
                {
                    currentDataSource.cancelPreparation()
                }
                self.dataSource = nextDataSource
                self.pendingDataSource = nil
                self.selectedEvent = event
                self.defaults.set(event.id, forKey: self.selectedEventDefaultsKey)
                self.openDigest = configuration.main.digest
                self.phase = .ready
                self.failureRecovery = .retry
                trace.finish(.ready)
                self.resumeBackgroundWork()
            } catch is CancellationError {
                trace.finish(.cancelled)
                candidate?.cancelPreparation()
                if let self, self.pendingDataSource === candidate {
                    self.pendingDataSource = nil
                }
                return
            } catch {
                guard let self else { return }
                candidate?.cancelPreparation()
                if self.pendingDataSource === candidate {
                    self.pendingDataSource = nil
                }
                let usable = self.dataSource?.readiness == .ready
                trace.finish(Task.isCancelled ? .cancelled : .failure(error), [.fallback: usable ? 1 : 0])
                // A cancelled request can end with its own error.
                guard !Task.isCancelled else { return }
                if self.fallbackToCominaviCatalogIfNeeded(for: error) {
                    return
                }
                self.errorMessage = String(
                    localized: "Could not load \(event.shortName): \(error.localizedDescription)"
                )
                self.failureRecovery = self.failureRecovery(for: error)
                self.phase = self.dataSource?.readiness != .ready
                    ? .failed(error.localizedDescription)
                    : .ready
                self.resumeBackgroundWork()
            }
        }
    }

    @discardableResult
    private func fallbackToCominaviCatalogIfNeeded(for error: Error) -> Bool {
        guard mode == .circlems,
              error as? CirclemsAPIAuthorizationError == .accessTokenRequired,
              sources[.cominavi] != nil
        else { return false }

        cancelBackgroundWork()
        pendingDataSource?.cancelPreparation()
        pendingDataSource = nil
        dataSource?.cancelPreparation()
        dataSource = nil
        events = []
        selectedEvent = nil
        phase = .idle
        errorMessage = nil
        failureRecovery = .retry
        recoveryEvent = nil
        mode = .cominavi
        defaults.set(CatalogDataMode.cominavi.rawValue, forKey: modeDefaultsKey)
        operationTask = nil
        start()
        return true
    }

    private func failureRecovery(for error: Error) -> FailureRecovery {
        guard mode == .cominavi,
              let error = error as? CominaviCatalogError,
              error.allowsFreshDownloadRecovery
        else { return .retry }

        return .redownload
    }

    private var modeDefaultsKey: String {
        "CatalogLibrary.mode.\(AppEnvironment.current.storageNamespace)"
    }

    private var persistedEventID: Int? {
        defaults.object(forKey: selectedEventDefaultsKey) as? Int
    }

    private var selectedEventDefaultsKey: String {
        "CatalogLibrary.selectedEventID.\(AppEnvironment.current.storageNamespace).\(mode.rawValue)"
    }

    private func selectedDayDefaultsKey(eventNumber: Int) -> String {
        "CatalogLibrary.selectedDay.\(AppEnvironment.current.storageNamespace).C\(eventNumber)"
    }

    /// Holds the index of the last event day that `takeTodaysDay` gave or
    /// `keepDayToday` used up.
    private func todaysDayTakenDefaultsKey(eventNumber: Int) -> String {
        "CatalogLibrary.todaysDayTaken.\(AppEnvironment.current.storageNamespace).C\(eventNumber)"
    }

    private static func initialMode(
        explicit: CatalogDataMode?,
        defaults: UserDefaults,
        availableModes: Set<CatalogDataMode>
    ) -> CatalogDataMode {
        if let explicit, availableModes.contains(explicit) {
            return explicit
        }

        #if DEBUG || COMINAVI_STAGING
        if ProcessInfo.processInfo.arguments.contains("-cominavi-circlems-data"),
           availableModes.contains(.circlems)
        {
            return .circlems
        }
        #endif

        #if DEBUG || COMINAVI_STAGING
        if ScenarioLaunch.usesDemoData,
           availableModes.contains(.demo)
        {
            return .demo
        }
        #endif

        let key = "CatalogLibrary.mode.\(AppEnvironment.current.storageNamespace)"
        if let rawValue = defaults.string(forKey: key),
           let persisted = CatalogDataMode(rawValue: rawValue),
           availableModes.contains(persisted)
        {
            return persisted
        }
        return availableModes.contains(.cominavi) ? .cominavi : .circlems
    }
}

enum CatalogLibraryError: LocalizedError {
    case noAvailableCatalogs
    case invalidDatabaseURL
    case demoEventUnavailable
    case missingDemoDatabase(String)

    var errorDescription: String? {
        switch self {
        case .noAvailableCatalogs:
            String(localized: "Circle.ms did not return any currently viewable Comiket catalogs.")
        case .invalidDatabaseURL:
            String(localized: "Circle.ms returned an invalid catalog link.")
        case .demoEventUnavailable:
            String(localized: "This event is not included in the demo catalog.")
        case .missingDemoDatabase:
            String(
                localized: "The demo catalog is unavailable. Please choose another catalog."
            )
        }
    }
}

private extension Sequence {
    func uniqued<Key: Hashable>(on key: (Element) -> Key) -> [Element] {
        var seen: Set<Key> = []
        return filter { seen.insert(key($0)).inserted }
    }
}
