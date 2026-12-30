import Foundation
import Observation
import OSLog

/// Gets one Comiket's event layer from the service
/// (`GET /api/v2/event-layers/{comiketNo}`, cominavi/cominavi#77).
///
/// The request is built here rather than through the generated
/// `getEventLayer` operation: the app keeps the file's bytes as served, for
/// MapLibre and for the cache, and the generated client would decode them
/// into types and drop them.
struct EventLayerFetcher: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum Result: Equatable {
        case modified(Data, etag: String?)
        case notModified
        /// The service has no event layer for the Comiket.
        case notFound
    }

    struct UnexpectedStatus: Error, Equatable {
        let status: Int
    }

    let origin: URL
    let retryDelay: Duration
    let transport: Transport

    init(
        origin: URL,
        retryDelay: Duration = .milliseconds(750),
        transport: @escaping Transport
    ) {
        self.origin = origin
        self.retryDelay = retryDelay
        self.transport = transport
    }

    static func isTransientStatus(_ status: Int) -> Bool {
        (500...504).contains(status) && status != 501
    }

    static func isTransientTransportError(_ error: Error) -> Bool {
        (error as? URLError)?.code == .networkConnectionLost
    }

    static func request(origin: URL, comiketNo: Int, etag: String?) -> URLRequest {
        var request = URLRequest(
            url: origin.appending(path: "api/v2/event-layers/\(comiketNo)"),
            // The service answers `max-age=300`; the app asks it every time
            // and lets `If-None-Match` keep the answer small.
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    func fetch(comiketNo: Int, etag: String?) async throws -> Result {
        let request = Self.request(origin: origin, comiketNo: comiketNo, etag: etag)
        let (data, response): (Data, URLResponse)
        do {
            let first = try await APIObservation.send(request, retryCount: 0, transport: transport)
            let firstStatus = (first.1 as? HTTPURLResponse)?.statusCode ?? 0
            if Self.isTransientStatus(firstStatus), !Task.isCancelled {
                try await Task.sleep(for: retryDelay)
                try Task.checkCancellation()
                (data, response) = try await APIObservation.send(request, retryCount: 1, transport: transport)
            } else {
                (data, response) = first
            }
        } catch {
            guard Self.isTransientTransportError(error), !Task.isCancelled else {
                throw error
            }
            try await Task.sleep(for: retryDelay)
            try Task.checkCancellation()
            (data, response) = try await APIObservation.send(request, retryCount: 1, transport: transport)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            return .modified(data, etag: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
        case 304:
            return .notModified
        case 404:
            return .notFound
        default:
            throw UnexpectedStatus(status: status)
        }
    }
}

/// The event layer files on disk: the snapshot bundled at release
/// (`MapData/EventLayers/comiket-<N>.json`) and the last file fetched, with
/// its `ETag`, in the environment's Caches directory.
struct EventLayerFiles: Sendable {
    let cacheDirectory: URL
    let bundle: Bundle

    static let bundledSubdirectory = "MapData/EventLayers"

    static func resourceName(comiketNo: Int) -> String {
        "comiket-\(comiketNo)"
    }

    func bundledData(comiketNo: Int) -> Data? {
        BundledMapResource.url(
            named: Self.resourceName(comiketNo: comiketNo),
            extension: "json",
            subdirectory: Self.bundledSubdirectory,
            bundle: bundle
        ).flatMap { try? Data(contentsOf: $0) }
    }

    private func cachedFileURL(comiketNo: Int) -> URL {
        cacheDirectory.appending(path: "\(Self.resourceName(comiketNo: comiketNo)).json")
    }

    private func etagURL(comiketNo: Int) -> URL {
        cacheDirectory.appending(path: "\(Self.resourceName(comiketNo: comiketNo)).etag")
    }

    func cachedData(comiketNo: Int) -> Data? {
        try? Data(contentsOf: cachedFileURL(comiketNo: comiketNo))
    }

    func cachedETag(comiketNo: Int) -> String? {
        (try? String(contentsOf: etagURL(comiketNo: comiketNo), encoding: .utf8)).flatMap { $0.isEmpty ? nil : $0 }
    }

    func writeCache(_ data: Data, etag: String?, comiketNo: Int) throws {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        // The ETag goes first and is removed when unknown, so it never
        // names a file other than the one beside it.
        try? FileManager.default.removeItem(at: etagURL(comiketNo: comiketNo))
        try data.write(to: cachedFileURL(comiketNo: comiketNo), options: .atomic)
        if let etag {
            try Data(etag.utf8).write(to: etagURL(comiketNo: comiketNo), options: .atomic)
        }
    }
}

/// The event layer the map draws for each Comiket.
///
/// - The first read takes the newer (`publishedAt`) of the cached file and
///   the bundled snapshot; a file that does not decode, or has a newer
///   `schemaVersion` than the app knows, is skipped.
/// - `refresh` asks the service with the cached file's `ETag`. A new file
///   replaces the current one only when it decodes and is not older than it;
///   otherwise the current one stays. Errors and a missing network keep it.
///
/// The app refreshes at launch and on each return to the foreground
/// (`ContentView`), only for a Comiket that has a map.
@MainActor
@Observable
final class EventLayerStore {
    enum RefreshOutcome: Equatable {
        case updated
        case notModified
        case notFound
        /// The file decoded but is older than the current one.
        case kept
        case rejected(EventLayer.DecodeError)
        case failed
    }

    static let shared = EventLayerStore(
        fetcher: EventLayerFetcher(origin: AppEnvironment.current.serviceOrigin, transport: defaultTransport),
        files: EventLayerFiles(
            cacheDirectory: DirectoryManager.shared.environmentCachesDirectory.appending(
                path: "event-layers",
                directoryHint: .isDirectory
            ),
            bundle: .main
        )
    )

    private static var defaultTransport: EventLayerFetcher.Transport {
        #if DEBUG
        // A Debug scenario sends no request (`AppScenario`); the map then
        // draws what it would draw offline.
        if AppScenario.current != nil {
            return { _ in throw URLError(.notConnectedToInternet) }
        }
        #endif
        return { request in try await URLSession.shared.data(for: request, delegate: FirstPartyRedirect.shared) }
    }

    static let minimumForegroundRefreshInterval: TimeInterval = 300

    private(set) var layers: [Int: EventLayer] = [:]
    @ObservationIgnored private var loaded: Set<Int> = []
    @ObservationIgnored private var refreshedAt: [Int: Date] = [:]
    @ObservationIgnored private var refreshes: [Int: Task<RefreshOutcome, Never>] = [:]
    @ObservationIgnored private let fetcher: EventLayerFetcher
    @ObservationIgnored private let files: EventLayerFiles
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let log = Logger(subsystem: "ComiNavi", category: "EventLayer")

    @ObservationIgnored private let makeWorkflow: () -> Workflow

    init(fetcher: EventLayerFetcher, files: EventLayerFiles,
         now: @escaping () -> Date = { Date() },
         makeWorkflow: @escaping () -> Workflow = { Workflow(.layer) }) {
        self.makeWorkflow = makeWorkflow
        self.now = now
        self.fetcher = fetcher
        self.files = files
    }

    /// The layer to draw for the Comiket, after `load`.
    func layer(comiketNo: Int) -> EventLayer? {
        layers[comiketNo]
    }

    /// Reads the cached file and the bundled snapshot once and keeps the
    /// newer one that decodes.
    func load(comiketNo: Int) {
        guard loaded.insert(comiketNo).inserted else { return }
        let bundled = files.bundledData(comiketNo: comiketNo).flatMap { decoded($0, comiketNo: comiketNo, from: "bundled") }
        let cached = files.cachedData(comiketNo: comiketNo).flatMap { decoded($0, comiketNo: comiketNo, from: "cached") }
        let chosen = [cached, bundled].compactMap { $0 }.max { $0.publishedAt < $1.publishedAt }
        if let chosen, layers[comiketNo] != chosen {
            layers[comiketNo] = chosen
        }
    }

    /// Asks the service when no check has succeeded within `minimumInterval`.
    /// Offline and transient failures do not start the cooldown, so the next
    /// return to the app tries again.
    @discardableResult
    func refreshIfDue(
        comiketNo: Int,
        minimumInterval: TimeInterval = EventLayerStore.minimumForegroundRefreshInterval
    ) async -> RefreshOutcome? {
        load(comiketNo: comiketNo)
        if let running = refreshes[comiketNo] { return await running.value }
        if let last = refreshedAt[comiketNo], now().timeIntervalSince(last) < minimumInterval {
            return nil
        }
        return await refresh(comiketNo: comiketNo)
    }

    /// Asks the service for a newer file. Concurrent calls for one Comiket
    /// share one request.
    @discardableResult
    func refresh(comiketNo: Int) async -> RefreshOutcome {
        load(comiketNo: comiketNo)
        if let running = refreshes[comiketNo] { return await running.value }
        // A foreground refresh can run without any bound UI transaction.
        // Only the caller that starts the shared task owns its trace.
        let task = Task {
            let workflow = makeWorkflow()
            let result = await Workflow.$current.withValue(workflow) {
                await performRefresh(comiketNo: comiketNo)
            }
            workflow.finish(result.code)
            switch result.outcome {
            case .updated, .notModified, .kept:
                refreshedAt[comiketNo] = now()
            case .notFound, .rejected, .failed:
                break
            }
            return result.outcome
        }
        refreshes[comiketNo] = task
        let outcome = await task.value
        refreshes[comiketNo] = nil
        return outcome
    }

    private func performRefresh(comiketNo: Int) async -> (outcome: RefreshOutcome, code: ResultCode) {
        // The ETag only when its file is still readable: a lost cache must
        // get the whole file again.
        let etag = files.cachedData(comiketNo: comiketNo) == nil ? nil : files.cachedETag(comiketNo: comiketNo)
        let result: EventLayerFetcher.Result
        do {
            result = try await fetcher.fetch(comiketNo: comiketNo, etag: etag)
        } catch {
            log.notice("C\(comiketNo) event layer not refreshed: \(String(describing: error), privacy: .public)")
            return (.failed, ResultCode.failure(error))
        }
        switch result {
        case .notModified:
            return (.notModified, .unchanged)
        case .notFound:
            return (.notFound, .unavailable)
        case .modified(let data, let newETag):
            let layer: EventLayer
            do {
                layer = try EventLayer.decode(data, comiketNo: comiketNo)
            } catch let error as EventLayer.DecodeError {
                log.error("C\(comiketNo) event layer rejected: \(String(describing: error), privacy: .public)")
                return (.rejected(error), .invalid)
            } catch {
                return (.failed, .failed)
            }
            if let current = layers[comiketNo], layer.publishedAt < current.publishedAt {
                log.notice("C\(comiketNo) event layer from the service is older than the current one; kept")
                return (.kept, .unchanged)
            }
            do {
                try files.writeCache(data, etag: newETag, comiketNo: comiketNo)
            } catch {
                log.error("C\(comiketNo) event layer not cached: \(String(describing: error), privacy: .public)")
            }
            if layers[comiketNo] != layer {
                layers[comiketNo] = layer
            }
            return (.updated, .applied)
        }
    }

    private func decoded(_ data: Data, comiketNo: Int, from origin: String) -> EventLayer? {
        do {
            return try EventLayer.decode(data, comiketNo: comiketNo)
        } catch {
            log.error("C\(comiketNo) \(origin) event layer skipped: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

/// Which Comiket's event layer the map draws: the open catalog's, or
/// where `TestBuildTools.isAvailable` the one that `defaultsKey` names, so
/// the C104 demo can show the C109 layer. The launch argument
/// `-cominavi.map.eventLayerComiket 109` sets it in Debug and Staging, and
/// the Profile "Test Build" section in a TestFlight install with the tools.
/// The event layer draws only on the vector map.
enum EventLayerComiket {
    static let defaultsKey = "cominavi.map.eventLayerComiket"
    /// The Comiket whose event layer the Profile "Test Build" section can
    /// draw over any catalog, for acceptance round 2 (cominavi/cominavi#86)
    /// before that Comiket's catalog is out. It sets `defaultsKey`.
    static let previewComiket = 109
    /// The event day of `previewComiket` that the Test Build section asks
    /// for, 0 for none. `applyPreviewRequest` applies it at launch, and
    /// `EventLayerPreview.choose(day:)` at once.
    static let previewRequestKey = "cominavi.map.eventLayerPreview.requested"
    /// The event day the layer draws in place of the catalog's selected day,
    /// so a catalog with fewer days can show every day of another Comiket's
    /// layer. Set with `defaultsKey`; 0 or absent follows the catalog.
    static let dayDefaultsKey = "cominavi.map.eventLayerDay"

    /// Reads `EventLayerPreview.shared`, so a view or a state object that
    /// calls it follows a Test Build choice at once.
    @MainActor
    static func number(forCatalog eventNumber: Int) -> Int {
        _ = EventLayerPreview.shared.revision
        return number(forCatalog: eventNumber, build: AppEnvironment.current.build, defaults: .standard)
    }

    @MainActor
    static func day(forCatalogDay day: Int, catalogComiket: Int) -> Int {
        _ = EventLayerPreview.shared.revision
        return Self.day(
            forCatalogDay: day,
            catalogComiket: catalogComiket,
            build: AppEnvironment.current.build,
            defaults: .standard
        )
    }

    /// The catalog's own day, or the Test Build day of another Comiket's
    /// layer. Over that Comiket's own catalog the catalog's day picker
    /// decides: a stored Test Build day drew Day 2 under a Day 1 catalog
    /// (owner feedback 2026-12-18, W7.12+W8.1).
    static func day(
        forCatalogDay day: Int,
        catalogComiket: Int,
        build: AppBuildEnvironment,
        defaults: UserDefaults
    ) -> Int {
        guard TestBuildTools.isAvailable(in: build, distribution: AppDistribution.atLaunch),
              defaults.integer(forKey: defaultsKey) != catalogComiket
        else {
            return day
        }
        let override = defaults.integer(forKey: dayDefaultsKey)
        return override > 0 ? override : day
    }

    /// Applies the Test Build section's choice. Runs once at launch.
    static func applyPreviewRequest(defaults: UserDefaults) {
        guard defaults.object(forKey: previewRequestKey) != nil else { return }
        let day = defaults.integer(forKey: previewRequestKey)
        if day > 0 {
            defaults.set(previewComiket, forKey: defaultsKey)
            defaults.set(day, forKey: dayDefaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
            defaults.removeObject(forKey: dayDefaultsKey)
        }
    }

    static func number(forCatalog eventNumber: Int, build: AppBuildEnvironment, defaults: UserDefaults) -> Int {
        guard TestBuildTools.isAvailable(in: build, distribution: AppDistribution.atLaunch) else {
            return eventNumber
        }
        let override = defaults.integer(forKey: defaultsKey)
        return override > 0 ? override : eventNumber
    }
}

/// The Test Build section's event layer choice, applied at once: the map
/// redraws without a relaunch (owner feedback 2026-12-18, W7.12+W8.1: a
/// choice that waited for the next launch looked like it did nothing).
@MainActor
@Observable
final class EventLayerPreview {
    static let shared = EventLayerPreview()

    /// Changes with each choice; `EventLayerComiket` reads it so that its
    /// readers observe the choice.
    private(set) var revision = 0

    /// Stores `day` of `EventLayerComiket.previewComiket` (0 for Off),
    /// applies it, and fetches that Comiket's layer.
    func choose(day: Int, defaults: UserDefaults = .standard, store: EventLayerStore = .shared) {
        defaults.set(day, forKey: EventLayerComiket.previewRequestKey)
        EventLayerComiket.applyPreviewRequest(defaults: defaults)
        revision += 1
        guard day > 0 else { return }
        let comiketNo = EventLayerComiket.previewComiket
        store.load(comiketNo: comiketNo)
        Task { await store.refresh(comiketNo: comiketNo) }
    }
}
