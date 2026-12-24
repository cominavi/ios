import Foundation
import OSLog

/// The item lists read from the circles' item list posts, from the service
/// and kept on the device for a venue without a network.
///
/// - One small file for each event and post holds the answer's bytes with
///   its `ETag`. The answer names its import (`revision`), and a new import
///   replaces the file. The oldest files go when there are more than
///   `fileLimit`.
/// - An answer is asked for again after `freshInterval`, with the `ETag`.
///   After a failure the post is left alone for `retryInterval`, and the
///   stored list stays.
/// - `storeAhead` gets the lists of the favorites on Wi-Fi, one request at a
///   time (`FavoriteItemLists`).
/// - A valid answer without a list (no analysis, or one that is not usable)
///   removes the stored one: the service withdrew it.
///
/// The request is built here rather than through the generated client, as
/// `EventLayerFetcher` does: the store keeps the bytes as served, so a later
/// version of the app can read more of them, and an unknown value cannot
/// fail the whole answer.
actor ShinagakiAnalysisStore {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let shared = ShinagakiAnalysisStore(
        origin: AppEnvironment.current.serviceOrigin,
        directory: defaultDirectory,
        transport: defaultTransport
    )

    /// As the service's `max-age`.
    static let freshInterval: TimeInterval = 300
    static let retryInterval: TimeInterval = 60
    /// How old a stored answer may be before `storeAhead` asks again.
    static let aheadInterval: TimeInterval = 6 * 3_600
    static let defaultFileLimit = 1_000
    /// The longest C108 answer has about 16 kB; more than this is not one.
    static let maximumResponseBytes = 128 * 1_024

    private struct Key: Hashable {
        let eventNumber: Int
        let postID: String

        /// Nil when the values cannot name a post, so neither reaches a URL
        /// or a file name.
        init?(eventNumber: Int, postID: String) {
            guard (1...10_000).contains(eventNumber),
                  (1...24).contains(postID.utf8.count),
                  postID.utf8.allSatisfy({ (48...57).contains($0) }),
                  postID.first != "0"
            else { return nil }
            self.eventNumber = eventNumber
            self.postID = postID
        }
    }

    private struct StoredAnswer: Codable {
        let etag: String?
        let checkedAt: Date
        let body: Data
    }

    private struct Entry {
        var list: ShinagakiItemList?
        /// Present while the file it came with is on disk.
        var stored: StoredAnswer?
        /// When the service may be asked again.
        var nextRequest: Date
    }

    /// How one request ended.
    private enum Outcome {
        case answered
        /// The event has no import yet, so no post of it has a list.
        case noImport
        case failed
    }

    private enum Failure: Error {
        case status(Int)
        case unexpectedAnswer
    }

    private let origin: URL
    private let directory: URL
    private let transport: Transport
    private let fileLimit: Int
    private let now: @Sendable () -> Date
    private var entries: [Key: Entry] = [:]
    private var requests: [Key: (task: Task<Outcome, Never>, isAhead: Bool)] = [:]
    private let log = Logger(subsystem: "ComiNavi", category: "ShinagakiAnalysis")

    init(
        origin: URL,
        directory: URL,
        transport: @escaping Transport,
        fileLimit: Int = ShinagakiAnalysisStore.defaultFileLimit,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.origin = origin
        self.directory = directory
        self.transport = transport
        self.fileLimit = fileLimit
        self.now = now
    }

    private static var defaultDirectory: URL {
        #if DEBUG
        // Each launch of a scenario starts without stored lists.
        if AppScenario.current != nil {
            return FileManager.default.temporaryDirectory
                .appending(path: "ShinagakiAnalyses-\(UUID().uuidString)", directoryHint: .isDirectory)
        }
        #endif
        return DirectoryManager.shared.environmentApplicationSupportDirectory
            .appending(path: "ShinagakiAnalyses", directoryHint: .isDirectory)
    }

    private static var defaultTransport: Transport {
        #if DEBUG
        // A Debug scenario sends no request (`AppScenario`).
        if AppScenario.current != nil {
            return { request in try ScenarioEnrichment.analysisResponse(to: request) }
        }
        #endif
        return { request in try await URLSession.shared.data(for: request) }
    }

    // MARK: Lists

    /// The lists on the device, by post, without a request.
    func storedLists(eventNumber: Int, postIDs: [String]) -> [String: ShinagakiItemList] {
        postIDs.reduce(into: [:]) { lists, postID in
            guard let key = Key(eventNumber: eventNumber, postID: postID) else { return }
            lists[postID] = entry(for: key).list
        }
    }

    /// The post's list, asked for when the stored answer is not fresh. A
    /// failure returns the stored list. Callers of one post share a request,
    /// which finishes and is stored even when a caller goes away.
    func currentList(eventNumber: Int, postID: String) async -> ShinagakiItemList? {
        guard let key = Key(eventNumber: eventNumber, postID: postID) else { return nil }
        // An ahead request can fail where this one would not: it refuses
        // mobile data.
        if let running = requests[key], running.isAhead, await running.task.value != .failed {
            return entries[key]?.list
        }
        if requests[key] == nil {
            let entry = entry(for: key)
            guard entry.nextRequest <= now(), !Task.isCancelled else { return entry.list }
        }
        _ = await sharedRequest(key, isAhead: false)
        return entries[key]?.list
    }

    /// Asks for the lists that are not on the device, or were last checked
    /// before `aheadInterval`: one at a time, at most `limit`. Stops at the
    /// first failure, at an event without an import, and when cancelled. The
    /// requests do not use mobile data or a network in Low Data Mode. False
    /// when it stopped at a failure or was cancelled.
    @discardableResult
    func storeAhead(eventNumber: Int, postIDs: [String], limit: Int) async -> Bool {
        var remaining = limit
        for postID in postIDs {
            if Task.isCancelled { return false }
            guard remaining > 0 else { return true }
            guard let key = Key(eventNumber: eventNumber, postID: postID) else { continue }
            let entry = entry(for: key)
            if entry.nextRequest > now() { continue }
            if let stored = entry.stored, (0 ..< Self.aheadInterval).contains(now().timeIntervalSince(stored.checkedAt)) {
                continue
            }
            remaining -= 1
            switch await sharedRequest(key, isAhead: true) {
            case .answered: continue
            case .noImport: return true
            case .failed: return false
            }
        }
        return true
    }

    private func sharedRequest(_ key: Key, isAhead: Bool) async -> Outcome {
        if let running = requests[key] { return await running.task.value }
        let task = Task { await self.request(key, isAhead: isAhead) }
        requests[key] = (task, isAhead)
        return await task.value
    }

    private func request(_ key: Key, isAhead: Bool) async -> Outcome {
        defer { requests[key] = nil }
        do {
            return try await update(key, isAhead: isAhead)
        } catch {
            if !isAhead { entries[key]?.nextRequest = now().addingTimeInterval(Self.retryInterval) }
            log.notice("C\(key.eventNumber) item list \(key.postID, privacy: .public) not refreshed: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    private func update(_ key: Key, isAhead: Bool) async throws -> Outcome {
        let stored = entry(for: key).stored
        var request = URLRequest(
            url: origin.appending(path: "api/v2/events/\(key.eventNumber)/posts/\(key.postID)/shinagaki-analysis"),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        request.allowsExpensiveNetworkAccess = !isAhead
        request.allowsConstrainedNetworkAccess = !isAhead
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag = stored?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await transport(request)
        let checkedAt = now()
        let http = response as? HTTPURLResponse
        switch http?.statusCode {
        case 200:
            guard data.count <= Self.maximumResponseBytes else { throw Failure.unexpectedAnswer }
            let (list, revision) = try Self.read(data, for: key)
            let answer = StoredAnswer(
                etag: http?.value(forHTTPHeaderField: "ETag"),
                checkedAt: checkedAt,
                body: data
            )
            if list == nil {
                try? FileManager.default.removeItem(at: fileURL(for: key))
            } else {
                write(answer, for: key)
            }
            entries[key] = Entry(
                list: list,
                stored: list == nil ? nil : answer,
                nextRequest: checkedAt.addingTimeInterval(Self.freshInterval)
            )
            return revision == "none" ? .noImport : .answered
        case 304:
            guard let stored else { throw Failure.unexpectedAnswer }
            let answer = StoredAnswer(etag: stored.etag, checkedAt: checkedAt, body: stored.body)
            write(answer, for: key)
            entries[key]?.stored = answer
            entries[key]?.nextRequest = checkedAt.addingTimeInterval(Self.freshInterval)
            return .answered
        default:
            throw Failure.status(http?.statusCode ?? 0)
        }
    }

    /// The list in an answer, nil when it has none that can be shown, and
    /// the import it is from. Throws when the bytes are not the answer for
    /// this post.
    private static func read(_ body: Data, for key: Key) throws -> (list: ShinagakiItemList?, revision: String) {
        let response = try JSONDecoder().decode(ShinagakiAnalysisResponse.self, from: body)
        guard response.eventNumber == key.eventNumber, response.postID == key.postID else {
            throw Failure.unexpectedAnswer
        }
        return (response.analysis.flatMap(ShinagakiItemList.init), response.revision)
    }

    // MARK: Files

    /// What is known about the post; the first time, from its file.
    private func entry(for key: Key) -> Entry {
        if let entry = entries[key] { return entry }
        var entry = Entry(list: nil, stored: nil, nextRequest: .distantPast)
        if let data = try? Data(contentsOf: fileURL(for: key)) {
            do {
                let stored = try JSONDecoder().decode(StoredAnswer.self, from: data)
                entry.list = try Self.read(stored.body, for: key).list
                entry.stored = stored
                // A clock that was set back must not keep the answer fresh.
                if stored.checkedAt <= now() {
                    entry.nextRequest = stored.checkedAt.addingTimeInterval(Self.freshInterval)
                }
            } catch {
                log.error("Stored item list \(key.postID, privacy: .public) removed: \(String(describing: error), privacy: .public)")
                try? FileManager.default.removeItem(at: fileURL(for: key))
            }
        }
        entries[key] = entry
        return entry
    }

    private func fileURL(for key: Key) -> URL {
        directory.appending(path: "\(key.eventNumber)-\(key.postID).json")
    }

    private func write(_ answer: StoredAnswer, for key: Key) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // The service has every answer.
            try CatalogDataStorage.excludeFromBackup(directory)
            try JSONEncoder().encode(answer).write(to: fileURL(for: key), options: .atomic)
            try removeOldestFiles()
        } catch {
            log.error("Item list \(key.postID, privacy: .public) not stored: \(String(describing: error), privacy: .public)")
        }
    }

    private func removeOldestFiles() throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        )
        guard files.count > fileLimit else { return }
        let dated = files.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - fileLimit) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
