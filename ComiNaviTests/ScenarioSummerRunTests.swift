#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// `summer-run` seeds every item status and decision of the Shared Plans
/// design (§3.3, §3.6) through the real store, sync session and board, and
/// `summer-run-no-lease` shows the plan with editing disabled (§8.1).
@MainActor
final class ScenarioSummerRunTests: XCTestCase {
    private let plan = ScenarioSeed.summerRun.id
    private let me = ScenarioCast.mika.userID

    func testEveryItemStatusAndDecisionIsSeeded() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRun, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: plan)
        try await waitUntil("Summer Run to synchronize") {
            if case .synchronized(let mutationsEnabled, _) = store.syncStatuses[self.plan] {
                return mutationsEnabled
            }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: plan)
        await store.loadBoard(planID: plan)
        let board = try XCTUnwrap(store.board(planID: plan, me: me))
        XCTAssertEqual(board.circles.count, 12, "Eight Day 1 circles and four Day 2 circles")

        func status(_ wcID: Int, _ item: String) throws -> SharedPlanBoard.Status {
            let circle = try XCTUnwrap(board.circle(wcID), "circle \(wcID)")
            let key = SharedPlanItemKey.key(for: item)
            return try XCTUnwrap(circle.items.first { $0.key == key }, "\(item) at \(wcID)").status
        }
        let (aoi, ren, hina, sora, yuki, kai) = (
            ScenarioCast.aoi.userID, ScenarioCast.ren.userID, ScenarioCast.hina.userID,
            ScenarioCast.sora.userID, ScenarioCast.yuki.userID, ScenarioCast.kai.userID
        )
        XCTAssertEqual(try status(ScenarioSeed.sakuraDream, "色紙"), .needsDecision(overClaimedBuyers: [ren, sora]))
        XCTAssertEqual(try status(ScenarioSeed.credensCredit, "新刊"), .needsDecision(overClaimedBuyers: []))
        XCTAssertEqual(
            try status(ScenarioSeed.noukouchi, "新刊"),
            .soldOut(reporterUserID: hina, bought: 0, wanted: 1, wholeCircle: true)
        )
        XCTAssertEqual(
            try status(ScenarioSeed.purinNoFuta, "既刊セット"),
            .soldOut(reporterUserID: ren, bought: 1, wanted: 2, wholeCircle: false)
        )
        XCTAssertEqual(try status(ScenarioSeed.gloomySunday, "アクスタ"), .bought(byUserIDs: [me]))
        XCTAssertEqual(try status(ScenarioSeed.ichigoUraraka, "新刊"), .bought(byUserIDs: [aoi]))
        XCTAssertEqual(try status(ScenarioSeed.smycke, "アクスタ"), .buying(buyerUserIDs: [me], bought: 0, wanted: 1))
        XCTAssertEqual(try status(ScenarioSeed.studioA, "グッズセット"), .buying(buyerUserIDs: [ren], bought: 1, wanted: 2))
        XCTAssertEqual(try status(ScenarioSeed.kensouOgawa, "新刊"), .buying(buyerUserIDs: [hina], bought: 0, wanted: 2))
        XCTAssertEqual(try status(ScenarioSeed.sabotagest, "既刊セット"), .needsBuyer(.nobody))
        XCTAssertEqual(try status(ScenarioSeed.smycke, "新刊セット"), .needsBuyer(.forRequesters([ren])))
        XCTAssertEqual(try status(ScenarioSeed.gloomySunday, "グッズセット"), .needsBuyer(.buyerLeft(kai)))

        // A row names what there is to decide, never only "Needs a decision".
        func words(_ wcID: Int, _ item: String) throws -> String {
            let circle = try XCTUnwrap(board.circle(wcID), "circle \(wcID)")
            let key = SharedPlanItemKey.key(for: item)
            let found = try XCTUnwrap(circle.items.first { $0.key == key }, "\(item) at \(wcID)")
            return SharedPlanText.status(of: found, wcID: wcID, in: board)
        }
        XCTAssertEqual(
            try words(ScenarioSeed.credensCredit, "新刊"),
            String(localized: "Bought count differs", table: "SharedPlans")
        )
        let vague = String(localized: "Friends' changes differ", table: "SharedPlans")
        for circle in board.circles {
            for item in circle.items {
                XCTAssertNotEqual(SharedPlanText.status(of: item, wcID: circle.key.wcID, in: board), vague, item.name)
            }
        }

        XCTAssertTrue(board.decisions.contains {
            if case .boughtCount(base: 0, countBoth: 2) = $0.kind { return true }
            return false
        }, "Aoi and Sora both bought Yuki's copy")
        XCTAssertTrue(board.decisions.contains {
            if case .overClaimed = $0.kind { return true }
            return false
        })
        let yanada = try XCTUnwrap(board.circle(ScenarioSeed.yanadaCyberspace))
        XCTAssertTrue(yanada.isCombining, "Hina and Yuki added the circle at once")
        XCTAssertEqual(Set(yanada.items.flatMap(\.wants).map(\.requesterUserID)), [hina, yuki])
        XCTAssertTrue(board.automaticResolutions.contains { $0.kind == .combine })
        await store.stopSync(planID: plan)
    }

    func testWithoutALeaseThePlanShowsAndEditingIsDisabled() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRunNoLease, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: plan)
        try await waitUntil("the refused connection") {
            if case .reconnecting = store.syncStatuses[self.plan] { return true }
            return false
        }
        let snapshot = try await store.editorSnapshot(planID: plan)
        XCTAssertEqual(snapshot.circles.count, 12)
        XCTAssertFalse(snapshot.permitsContentMutations)
        let sessions = await server.openedSessionCount
        XCTAssertEqual(sessions, 0)
        await store.stopSync(planID: plan)
    }

    private func makeStore(_ server: ScenarioSharedPlanServer) -> SharedPlanStore {
        SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(30),
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out waiting for \(description)")
        throw CancellationError()
    }
}
#endif
