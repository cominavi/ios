import Foundation
import XCTest
@testable import ComiNavi

/// `-cominavi-scenario-catalog opening|downloading|failed` holds the catalog
/// tabs on one loading or failure state, so the surface can be seen and
/// photographed (docs/agent-debugging.md).
@MainActor
final class ScenarioCatalogHoldTests: XCTestCase {
    func testParseReadsTheCatalogHold() {
        for hold in ScenarioCatalogHold.allCases {
            let scenario = AppScenario.parse(arguments: [
                "ComiNavi",
                AppScenario.launchArgument, "team",
                AppScenario.catalogLaunchArgument, hold.rawValue,
            ])
            XCTAssertEqual(scenario?.catalogHold, hold)
        }

        let plain = AppScenario.parse(arguments: [
            "ComiNavi", AppScenario.launchArgument, "team",
        ])
        XCTAssertNil(plain?.catalogHold)
    }

    func testOpeningHoldStaysOnOpeningTheNewestComiket() async throws {
        let library = makeLibrary(hold: .opening)

        library.start()
        try await waitUntil(library) { $0.phase == .loading(ScenarioHeldCatalogSource.events[0]) }

        XCTAssertEqual(library.events.map(\.number), [108, 107, 106])
        XCTAssertNil(library.dataSource)
    }

    func testOpeningHoldNeverDeliversAConfigurationUntilCancelled() async {
        let source = ScenarioHeldCatalogSource(hold: .opening)
        let task = Task {
            try await source.configuration(for: ScenarioHeldCatalogSource.events[0], progress: nil)
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("The held configuration returned.")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testDownloadingHoldShowsPartialProgress() async throws {
        let library = makeLibrary(hold: .downloading)

        library.start()
        try await waitUntil(library) {
            if case .downloading = $0.phase { return true }
            return false
        }

        guard case .downloading(let event, let progress) = library.phase else {
            return XCTFail("Expected the downloading phase, got \(library.phase).")
        }
        XCTAssertEqual(event.number, 108)
        XCTAssertGreaterThan(progress.fractionCompleted, 0)
        XCTAssertLessThan(progress.fractionCompleted, 1)
    }

    func testFailedHoldFailsAgainAfterTryAgain() async throws {
        let library = makeLibrary(hold: .failed)

        library.start()
        try await waitUntil(library) {
            if case .failed = $0.phase { return true }
            return false
        }
        XCTAssertEqual(library.failureRecovery, .retry)
        XCTAssertEqual(library.events.count, 3)

        library.retry()
        if case .failed = library.phase { XCTFail("Try Again did not start a new load.") }
        try await waitUntil(library) {
            if case .failed = $0.phase { return true }
            return false
        }
    }

    private func makeLibrary(hold: ScenarioCatalogHold) -> CatalogLibrary {
        let suiteName = "net.cominavi.tests.scenario-catalog-hold.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return CatalogLibrary(
            sources: [.demo: ScenarioHeldCatalogSource(hold: hold)],
            defaults: defaults,
            initialMode: .demo
        )
    }

    /// Waits for a library condition, up to a generous deadline.
    private func waitUntil(
        _ library: CatalogLibrary,
        _ condition: (CatalogLibrary) -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition(library), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(library), "Timed out in phase \(library.phase).")
    }
}
