import Foundation
import XCTest
@testable import ComiNavi

/// An installed catalog opens without the service, and the Comiket list
/// refreshes behind it (cominavi/cominavi#94).
@MainActor
final class CatalogListRefreshTests: XCTestCase {
    private let c104 = CatalogEvent(id: 104, number: 104)
    private let c108 = CatalogEvent(id: 108, number: 108)
    private let c109 = CatalogEvent(id: 109, number: 109)

    func testSelectedInstalledCatalogOpensWhileTheListRequestHangs() async throws {
        let source = try await makeSource(installed: [c108, c104])
        let library = makeLibrary(source, selected: c104)

        library.start()
        try await waitUntil("the installed catalog opens") { library.phase == .ready }

        XCTAssertEqual(library.selectedEvent, c104)
        XCTAssertEqual(library.events, [c108, c104])
        XCTAssertTrue(library.isRefreshingEvents)
        XCTAssertFalse(library.eventListRefreshFailed)
        library.reset()
    }

    func testRefreshAddsANewComiketAndKeepsTheOpenCatalog() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        library.start()
        try await waitUntil("the installed catalog opens") { library.phase == .ready }
        let open = try XCTUnwrap(library.dataSource)

        await source.answerList(.success([c109, c108]))
        try await waitUntil("the list refreshes") { library.events == [self.c109, self.c108] }

        XCTAssertTrue(library.dataSource === open)
        XCTAssertEqual(library.selectedEvent, c108)
        XCTAssertEqual(library.phase, .ready)
        XCTAssertFalse(library.isRefreshingEvents)
        XCTAssertNil(library.errorMessage)
    }

    func testFailedRefreshKeepsTheInstalledListAndCanBeTriedAgain() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        library.start()
        await source.answerList(.failure(URLError(.timedOut)))
        try await waitUntil("the failure shows") { library.eventListRefreshFailed }

        XCTAssertEqual(library.events, [c108])
        XCTAssertEqual(library.selectedEvent, c108)
        XCTAssertEqual(library.phase, .ready)
        XCTAssertNil(library.errorMessage, "The open catalog needs no error toast")

        library.refreshEvents()
        XCTAssertTrue(library.isRefreshingEvents)
        XCTAssertTrue(library.eventListRefreshFailed, "The message stays until a refresh succeeds")
        await source.answerList(.success([c109, c108]))
        try await waitUntil("the list refreshes") { library.events == [self.c109, self.c108] }
        XCTAssertFalse(library.eventListRefreshFailed)
    }

    func testAnEmptyListFromTheServiceIsAFailedRefresh() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        library.start()
        await source.answerList(.success([]))
        try await waitUntil("the failure shows") { library.eventListRefreshFailed }
        XCTAssertEqual(library.events, [c108])
    }

    func testOpenComiketStaysListedWhenTheServiceDropsIt() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        library.start()
        await source.answerList(.success([c109]))
        try await waitUntil("the list refreshes") { library.events == [self.c109, self.c108] }
        XCTAssertEqual(library.selectedEvent, c108)
    }

    func testASelectedComiketThatIsNotInstalledWaitsForTheList() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c109)
        library.start()
        try await source.waitForListRequest()
        XCTAssertEqual(library.phase, .discovering, "C108 must not replace the selected C109")

        await source.answerList(.success([c109, c108]))
        try await waitUntil("the selected Comiket opens") { library.phase == .ready }
        XCTAssertEqual(library.selectedEvent, c109)
    }

    func testAnInstalledComiketOpensWhenTheSelectedOneCannotBeFound() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c109)
        library.start()
        await source.answerList(.failure(URLError(.notConnectedToInternet)))
        try await waitUntil("an installed catalog opens") { library.phase == .ready }
        XCTAssertEqual(library.selectedEvent, c108)
        XCTAssertTrue(library.eventListRefreshFailed)
    }

    func testFirstLaunchWithoutTheListStillFails() async throws {
        let source = try await makeSource(installed: [])
        let library = makeLibrary(source, selected: nil)
        library.start()
        await source.answerList(.failure(URLError(.notConnectedToInternet)))
        try await waitUntil("the failure shows") {
            if case .failed = library.phase { true } else { false }
        }
        XCTAssertEqual(library.failureRecovery, .retry)
        XCTAssertNotNil(library.errorMessage)
        XCTAssertTrue(library.events.isEmpty)

        library.retry()
        await source.answerList(.success([c109]))
        try await waitUntil("the retry opens a catalog") { library.phase == .ready }
        XCTAssertEqual(library.selectedEvent, c109)
    }

    func testSignOutDropsARefreshThatEndsLater() async throws {
        let answers: [Result<[CatalogEvent], any Error>] = [
            .success([c109, c108]),
            .failure(URLError(.timedOut)),
        ]
        for answer in answers {
            let source = try await makeSource(installed: [c108])
            let library = makeLibrary(source, selected: c108)
            library.start()
            try await source.waitForListRequest()

            library.reset()
            await source.answerList(answer)
            try await source.waitForListAnswers(1)
            await Task.yield()

            XCTAssertEqual(library.phase, .idle)
            XCTAssertTrue(library.events.isEmpty)
            XCTAssertFalse(library.isRefreshingEvents)
            XCTAssertFalse(library.eventListRefreshFailed)
        }
    }

    func testANewerVersionInstallsBehindTheOpenCatalogOnce() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        library.start()
        try await waitUntil("the installed catalog opens") { library.phase == .ready }
        let open = try XCTUnwrap(library.dataSource)

        await source.publishNewerVersion()
        await source.answerList(.success([c108]))
        try await source.waitForConfigurations([c108, c108])
        XCTAssertTrue(library.dataSource === open)
        XCTAssertEqual(library.phase, .ready)
        try await waitUntil("the update ends") { !library.isInstallingUpdate }

        // The installer keeps only the current and the previous file. A second
        // update in one session would delete the file that is open.
        library.refreshEvents()
        await source.answerList(.success([c108]))
        try await waitUntil("the second refresh ends") { !library.isRefreshingEvents }
        XCTAssertFalse(library.isInstallingUpdate)
        let configurations = await source.configurations
        XCTAssertEqual(configurations, [c108, c108])
    }

    func testAForegroundRefreshWaitsForTheInstalledCatalogToOpen() async throws {
        let source = try await makeSource(installed: [c108])
        let library = makeLibrary(source, selected: c108)
        await source.holdConfigurations()
        library.start()
        try await source.waitForConfigurations([c108])

        library.refreshEvents()
        XCTAssertFalse(library.isRefreshingEvents, "The answer could name a version to download first")

        await source.releaseConfigurations()
        try await waitUntil("the installed catalog opens") { library.phase == .ready }
        XCTAssertTrue(library.isRefreshingEvents)
        library.reset()
    }

    func testOnlyTheComiNaviCatalogRefreshesItsList() async throws {
        let source = try await makeSource(installed: [], mode: .demo)
        let library = makeLibrary(source, selected: nil)
        library.start()
        await source.answerList(.success([c104]))
        try await waitUntil("the demo opens") { library.phase == .ready }
        library.refreshEvents()
        XCTAssertFalse(library.isRefreshingEvents)
    }

    // MARK: - Helpers

    private func makeSource(
        installed: [CatalogEvent],
        mode: CatalogDataMode = .cominavi
    ) async throws -> HeldListCatalogSource {
        let mainURL = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        let demo = DemoCatalogSource(resourceDirectory: mainURL.deletingLastPathComponent())
        return HeldListCatalogSource(
            mode: mode,
            installed: installed,
            base: try await demo.configuration(for: DemoCatalogSource.c104)
        )
    }

    private func makeLibrary(
        _ source: HeldListCatalogSource,
        selected: CatalogEvent?
    ) -> CatalogLibrary {
        let suiteName = "net.cominavi.tests.catalog-list-refresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        if let selected {
            defaults.set(
                selected.id,
                forKey: "CatalogLibrary.selectedEventID."
                    + "\(AppEnvironment.current.storageNamespace).\(source.mode.rawValue)"
            )
        }
        return CatalogLibrary(
            sources: [source.mode: source],
            defaults: defaults,
            initialMode: source.mode
        )
    }

    private func waitUntil(
        _ what: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        try await pollUntil(what, file: file, line: line) { condition() }
    }
}

@MainActor
private func pollUntil(
    _ what: String,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () async -> Bool
) async throws {
    struct TimedOut: Error {}
    let deadline = ContinuousClock.now.advanced(by: .seconds(20))
    while await !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out before \(what).", file: file, line: line)
            throw TimedOut()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// A source whose list request waits for the test to answer it, as a request
/// on a bad network does. It ignores cancellation, so a late answer reaches
/// the library.
private actor HeldListCatalogSource: CatalogSource {
    nonisolated let mode: CatalogDataMode
    private let installed: [CatalogEvent]
    private let base: CatalogDataSourceConfiguration
    private var waiting: [CheckedContinuation<[CatalogEvent], any Error>] = []
    private var answers: [Result<[CatalogEvent], any Error>] = []
    private var answerCount = 0
    private var hasNewerVersion = false
    private var holdsConfigurations = false
    private var heldConfigurations: [CheckedContinuation<Void, Never>] = []
    private(set) var configurations: [CatalogEvent] = []

    init(mode: CatalogDataMode, installed: [CatalogEvent], base: CatalogDataSourceConfiguration) {
        self.mode = mode
        self.installed = installed
        self.base = base
    }

    func installedEvents() async throws -> [CatalogEvent] { installed }

    func availableEvents() async throws -> [CatalogEvent] {
        defer { answerCount += 1 }
        if !answers.isEmpty { return try answers.removeFirst().get() }
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        configurations.append(event)
        if holdsConfigurations {
            await withCheckedContinuation { heldConfigurations.append($0) }
        }
        return CatalogDataSourceConfiguration(
            eventID: event.id,
            eventNumber: event.number,
            main: CatalogDatabaseConfiguration(
                digest: hasNewerVersion ? "newer" : base.main.digest,
                origin: base.main.origin
            ),
            image: base.image,
            allowsBookmarkSync: false
        )
    }

    func answerList(_ answer: Result<[CatalogEvent], any Error>) {
        if waiting.isEmpty {
            answers.append(answer)
        } else {
            waiting.removeFirst().resume(with: answer)
        }
    }

    func holdConfigurations() { holdsConfigurations = true }

    func releaseConfigurations() {
        holdsConfigurations = false
        heldConfigurations.forEach { $0.resume() }
        heldConfigurations = []
    }

    func publishNewerVersion() { hasNewerVersion = true }

    private var hasListRequest: Bool { !waiting.isEmpty }

    nonisolated func waitForListRequest() async throws {
        try await pollUntil("the list request starts") { await self.hasListRequest }
    }

    nonisolated func waitForListAnswers(_ count: Int) async throws {
        try await pollUntil("the list request ends") { await self.answerCount >= count }
    }

    nonisolated func waitForConfigurations(_ events: [CatalogEvent]) async throws {
        try await pollUntil("the configurations arrive") { await self.configurations == events }
    }
}
