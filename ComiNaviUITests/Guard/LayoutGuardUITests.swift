import XCTest

/// The layout guard (cominavi/cominavi#110): walks the states of the
/// screenshot baseline and the guard's own states of Explore, Shared Plans
/// and Profile in every language, and fails on what a person would point out
/// on a screenshot: overlapping elements, text outside the window or the safe
/// area, truncated text, a raw format placeholder, an untranslated string.
/// Groups run in catalog order, each in every language. The rules are in
/// LayoutAudit.swift; LayoutAuditTests checks each one.
///
/// Opt-in: without `GUARD_DIR` every method is skipped, and UISmoke lists the
/// class in `skippedTests`. Run it with Scripts/guard, which builds once and
/// passes the `GUARD_*` variables. It writes a report, the tree and a
/// screenshot of each state to the host folder, so it runs on a simulator only.
final class LayoutGuardUITests: XCTestCase {
    private var configuration: LayoutGuardConfiguration!

    override func setUpWithError() throws {
        guard let configuration = try LayoutGuardConfiguration.fromEnvironment() else {
            throw XCTSkip("GUARD_DIR is not set; run Scripts/guard")
        }
        self.configuration = configuration
        continueAfterFailure = true
    }

    /// Every state the filters select, group by group in catalog order.
    @MainActor
    func testEveryState() throws {
        let inspector = try LayoutGuardInspector(configuration: configuration)
        var groups: [BaselineGroup] = []
        for state in LayoutGuardStates.catalog
        where configuration.engine.selects(state) && !groups.contains(state.group) {
            groups.append(state.group)
        }
        guard !groups.isEmpty else {
            throw XCTSkip("GUARD_STATES selects no state")
        }
        for group in groups {
            try check(group, inspector: inspector)
        }
        print("GUARD: \(inspector.checked) states checked, \(inspector.failures.count) findings")
    }

    @MainActor
    private func check(_ group: BaselineGroup, inspector: LayoutGuardInspector) throws {
        let engine = BaselineEngine(
            configuration: configuration.engine,
            catalog: LayoutGuardStates.catalog,
            inspector: { state, app, language in
                try inspector.inspect(state, app: app, language: language)
            }
        )
        try engine.run(group)
        for failure in engine.failures {
            XCTFail("could not reach: \(failure)")
        }
        for failure in inspector.takeFailures() {
            XCTFail(failure)
        }
    }
}
