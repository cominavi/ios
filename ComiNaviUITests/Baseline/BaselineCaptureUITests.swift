import XCTest

/// Shoots the screenshot baseline of the Map screen, the circle details page,
/// Profile and the app's entry screens (docs/uikit-baseline.md), one test
/// method per group of states.
///
/// Opt-in: without `BASELINE_DIR` every method is skipped, and UISmoke lists
/// the class in `skippedTests`. Run it with Scripts/uikit-baseline/capture,
/// which builds once, fixes the status bar and passes the `BASELINE_*`
/// variables. It writes PNGs straight to the host directory, so it runs on a
/// simulator only.
final class BaselineCaptureUITests: XCTestCase {
    private var configuration: BaselineConfiguration!

    override func setUpWithError() throws {
        guard let configuration = try BaselineConfiguration.fromEnvironment() else {
            throw XCTSkip("BASELINE_DIR is not set; run Scripts/uikit-baseline/capture")
        }
        self.configuration = configuration
        // One failed state is written down and the rest are still shot.
        continueAfterFailure = true
    }

    @MainActor
    func testMapScope() throws { try capture(.mapScope) }

    @MainActor
    func testMapCallouts() throws { try capture(.mapCallouts) }

    @MainActor
    func testMapSearch() throws { try capture(.mapSearch) }

    @MainActor
    func testMapCircleSheet() throws { try capture(.mapCircleSheet) }

    @MainActor
    func testMapDestination() throws { try capture(.mapDestination) }

    @MainActor
    func testMapLocation() throws { try capture(.mapLocation) }

    @MainActor
    func testMapLoading() throws { try capture(.mapLoading) }

    @MainActor
    func testMapSweep() throws { try capture(.mapSweep) }

    @MainActor
    func testCircleBasics() throws { try capture(.circleBasics) }

    @MainActor
    func testCirclePlans() throws { try capture(.circlePlans) }

    @MainActor
    func testCircleFavorites() throws { try capture(.circleFavorites) }

    @MainActor
    func testCircleEnrichment() throws { try capture(.circleEnrichment) }

    @MainActor
    func testCircleLoading() throws { try capture(.circleLoading) }

    @MainActor
    func testSweepExplore() throws { try capture(.sweepExplore) }

    @MainActor
    func testSweepPlans() throws { try capture(.sweepPlans) }

    @MainActor
    func testProfileRoot() throws { try capture(.profileRoot) }

    @MainActor
    func testProfileAccount() throws { try capture(.profileAccount) }

    @MainActor
    func testProfilePages() throws { try capture(.profilePages) }

    @MainActor
    func testProfileTools() throws { try capture(.profileTools) }

    @MainActor
    func testAppEntry() throws { try capture(.appEntry) }

    @MainActor
    private func capture(_ group: BaselineGroup) throws {
        let engine = BaselineEngine(configuration: configuration)
        try engine.run(group)
        for failure in engine.failures {
            XCTFail(failure)
        }
        print("BASELINE \(group.rawValue): \(engine.shots) shots, \(engine.failures.count) failed states")
    }
}
