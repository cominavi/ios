#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// The store's board, batches and sync lifetime against the scenario
/// server, which runs the real coordinator, Automerge sync and validation.
@MainActor
final class SharedPlanStoreBoardTests: XCTestCase {
    private let planA = ScenarioSeed.planA.id
    private let me = ScenarioCast.mika.userID

    func testABatchTravelsOnTheOpenSocketAndShowsOnTheBoard() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntilSynchronized(store)
        try await store.refreshAllAllocationMembers(planID: planA)
        await store.loadBoard(planID: planA)
        let sessions = await server.openedSessionCount

        let board = try XCTUnwrap(store.board(planID: planA, me: me))
        let (circle, item) = try XCTUnwrap(board.circles.lazy.compactMap { circle in
            circle.isCombining || circle.soldOut != nil
                ? nil
                : circle.items.first { !$0.wantsNeedingBuyer.isEmpty && !$0.hasOpenDecision }
                    .map { (circle, $0) }
        }.first)
        let claim = try SharedPlanWritePlanner.claim(item, for: me, in: circle, board: board)
        let outcome = try await store.perform(claim, planID: planA)
        XCTAssertEqual(outcome.completedCount, claim.mutations.count)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.undo?.entries.count, claim.mutations.count)

        let soldOut = try SharedPlanWritePlanner.setEverythingSoldOut(true, in: circle)
        try await store.perform(soldOut, planID: planA)

        try await waitUntil("both edits to reach the server") {
            store.documentSnapshots[self.planA]?.pendingOperationIDs.isEmpty == true
        }
        let sessionsAfter = await server.openedSessionCount
        XCTAssertEqual(sessionsAfter, sessions, "edits must not reopen the sync session")
        try await waitUntil("the board to show both edits") {
            guard let circle = store.board(planID: self.planA, me: self.me)?.circle(circle.key.wcID),
                  let updated = circle.items.first(where: { $0.hash == item.hash })
            else { return false }
            return circle.soldOut != nil && updated.buyerUserIDs.contains(self.me)
        }
        await store.stopSync(planID: planA)
    }

    func testABatchNamingSomeoneOutsideThePlanRecordsNothing() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntilSynchronized(store)
        try await store.refreshAllAllocationMembers(planID: planA)
        await store.loadBoard(planID: planA)

        let board = try XCTUnwrap(store.board(planID: planA, me: me))
        let circle = try XCTUnwrap(board.circles.first { !$0.items.isEmpty && !$0.isCombining })
        let want = try XCTUnwrap(circle.items.first?.wants.first)
        let heads = store.boardSources[planA]?.heads
        var writes = try SharedPlanWritePlanner.claim(
            try XCTUnwrap(circle.items.first), for: me, in: circle, board: board
        )
        writes.steps.append(SharedPlanWritePlan.Step(
            mutation: .setBuyerAllocation(1, buyerUserID: "nobody", needID: want.needID, circle: circle.key),
            undo: nil
        ))
        do {
            try await store.perform(writes, planID: planA)
            XCTFail("A buyer outside the plan must refuse the whole batch")
        } catch {
            XCTAssertEqual(error as? SharedPlanError, .insufficientRole)
        }
        await store.loadBoard(planID: planA)
        XCTAssertEqual(store.boardSources[planA]?.heads, heads)
        await store.stopSync(planID: planA)
    }

    /// At a circle with no signal, after iOS ended the app (§8.1): a store
    /// that has fetched no member list in this launch still records a tick
    /// on an unclaimed want, which names you as its buyer, and still puts
    /// an item on a friend's list, from the member list kept on the device.
    func testAColdLaunchWithNoNetworkStillRecordsClaims() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let persistence = InMemorySharedPlanPersistence()
        let earlier = makeStore(server, persistence: persistence)
        await earlier.refresh()
        await earlier.startSync(planID: planA)
        try await waitUntilSynchronized(earlier)
        try await earlier.refreshAllAllocationMembers(planID: planA)
        await earlier.stopSync(planID: planA)
        XCTAssertEqual(earlier.documentSnapshots[planA]?.offlineMutationAuthority, true)

        // The next launch loads from the device only: no refresh, no sync.
        let store = makeStore(server, persistence: persistence)
        await store.load()
        await store.loadBoard(planID: planA)
        let board = try XCTUnwrap(store.board(planID: planA, me: me))
        let unclaimed = board.circles.lazy.compactMap { circle in
            circle.isCombining || circle.soldOut != nil
                ? nil
                : circle.items.filter { item in
                    !item.hasOpenDecision
                        && item.wants.contains { $0.unclaimed > 0 }
                }.map { (circle, $0) }
        }.flatMap { $0 }
        let candidates = Array(unclaimed.prefix(2))
        XCTAssertEqual(candidates.count, 2, "the team scenario has two items that need a buyer")
        let (tickCircle, tickItem) = candidates[0]
        let tick = try SharedPlanWritePlanner.markBought(
            tickItem, quantity: 1, takingOver: false, in: tickCircle, board: board, me: me
        )
        let ticked = try await store.perform(tick, planID: planA)
        XCTAssertNil(ticked.failure)
        XCTAssertEqual(ticked.completedCount, tick.mutations.count)

        let friend = try XCTUnwrap(board.members.values.first { $0.isActive && $0.userID != me }?.userID)
        await store.loadBoard(planID: planA)
        let afterTick = try XCTUnwrap(store.board(planID: planA, me: me))
        let (listCircle, listItem) = candidates[1]
        let listed = try SharedPlanWritePlanner.claim(
            try XCTUnwrap(afterTick.item(wcID: listCircle.key.wcID, hash: listItem.hash)),
            for: friend,
            in: try XCTUnwrap(afterTick.circle(listCircle.key.wcID)),
            board: afterTick
        )
        let outcome = try await store.perform(listed, planID: planA)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.completedCount, listed.mutations.count)
    }

    func testSavingANoteKeepsWhatAFriendWroteSinceItWasRead() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntilSynchronized(store)
        let plan = try XCTUnwrap(store.plans.first { $0.id == planA })
        let circle = try XCTUnwrap(SharedPlanCircleKey(
            comiketNo: plan.comiketNo,
            wcID: ScenarioSeed.smycke
        ))
        try await store.updateMemo("10時に集合\n", circle: circle, planID: planA)
        let replicaID = try XCTUnwrap(store.documentSnapshots[planA]?.replicaID)

        // Mika starts editing; meanwhile a line arrives from Ren.
        let draft = SharedPlanMemoDraft(
            planID: planA,
            replicaID: replicaID,
            circle: circle,
            text: "9時半に集合\n",
            generation: 1,
            reason: .staged,
            updatedAt: Date(),
            recoveryMessage: nil,
            baseText: "10時に集合\n"
        )
        try await store.updateMemo("10時に集合\nRenは東7\n", circle: circle, planID: planA)
        try await store.persistMemoDraft(draft)
        let committed = try await store.commitMemoDraft(draft)
        XCTAssertTrue(committed)
        let memo = try await store.memo(circle: circle, planID: planA)
        XCTAssertEqual(memo, "9時半に集合\nRenは東7\n")
        await store.stopSync(planID: planA)
    }

    func testAddingCirclesAndAFirstWantIsOneBatch() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntilSynchronized(store)
        let comiketNo = try XCTUnwrap(store.plans.first { $0.id == planA }?.comiketNo)
        let first = try XCTUnwrap(SharedPlanCircleKey(comiketNo: comiketNo, wcID: 19_100_001))
        let second = try XCTUnwrap(SharedPlanCircleKey(comiketNo: comiketNo, wcID: 19_100_002))
        let present = try XCTUnwrap(SharedPlanCircleKey(comiketNo: comiketNo, wcID: ScenarioSeed.smycke))
        let sessions = await server.openedSessionCount

        let added = try await store.addCircles([first, present, second, first], to: planA)
        XCTAssertEqual(added, 2, "a circle already in the plan or named twice is added once")

        let need = SharedPlanPurchaseNeed(
            id: UUID(),
            requesterUserID: me,
            itemName: "新刊",
            unitPrice: 500,
            wantedQuantity: 2
        )
        let third = try XCTUnwrap(SharedPlanCircleKey(comiketNo: comiketNo, wcID: 19_100_003))
        let withNeed = try await store.addCircles([], wanting: need, at: third, to: planA)
        XCTAssertEqual(withNeed, 2, "the circle and its first want commit together")

        try await waitUntil("the board to show the added circles and the want") {
            await store.loadBoard(planID: self.planA)
            guard let board = store.board(planID: self.planA, me: self.me) else { return false }
            return board.circle(first.wcID) != nil
                && board.circle(second.wcID) != nil
                && board.circle(third.wcID)?.items.map(\.name) == ["新刊"]
        }
        try await waitUntil("the adds to reach the server") {
            store.documentSnapshots[self.planA]?.pendingOperationIDs.isEmpty == true
        }
        let sessionsAfter = await server.openedSessionCount
        XCTAssertEqual(sessionsAfter, sessions, "adding circles must not reopen the sync session")
        await store.stopSync(planID: planA)
    }

    /// Count Both on the team plan's double-bought want: recorded, with no
    /// Undo to offer, so no toast can put one side's count back.
    func testCountBothOffersNoUndo() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntilSynchronized(store)
        try await store.refreshAllAllocationMembers(planID: planA)
        await store.loadBoard(planID: planA)

        let board = try XCTUnwrap(store.board(planID: planA, me: me))
        let decision = try XCTUnwrap(board.decisions.first {
            if case .boughtCount = $0.kind { return true }
            return false
        })
        guard case let .boughtCount(_, countBoth) = decision.kind else { return }
        let circle = try XCTUnwrap(board.circle(decision.wcID))
        let want = try XCTUnwrap(circle.items.flatMap(\.wants).first { $0.needID == decision.needID })
        let writes = try SharedPlanWritePlanner.settleBoughtCount(of: want, to: countBoth, in: circle)
        let outcome = try await store.perform(writes, planID: planA)
        XCTAssertEqual(outcome.completedCount, writes.mutations.count)
        XCTAssertNil(outcome.failure)
        XCTAssertNil(outcome.undo, "an answer to a disagreement offers no Undo")
        await store.stopSync(planID: planA)
    }

    func testAPlanWideHoldOutlivesTheScreenThatClosed() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()

        let hold = Task { await store.holdSync(planID: self.planA) }
        try await waitUntilSynchronized(store)
        // A screen opens the plan and closes again, as the circle purchases
        // screen does when opened from the editor.
        await store.startSync(planID: planA)
        await store.stopSync(planID: planA)
        if case .idle = store.syncStatuses[planA] {
            XCTFail("Closing one screen must not end the plan's session")
        }
        let sessions = await server.openedSessionCount
        XCTAssertEqual(sessions, 1)

        hold.cancel()
        await hold.value
        XCTAssertEqual(store.syncStatuses[planA], .idle)
    }

    func testRetryAfterRelaunchResumesTheOpenPlan() async throws {
        try await recoverAfterRelaunch(discard: false)
    }

    func testDiscardAfterRelaunchResumesTheOpenPlan() async throws {
        try await recoverAfterRelaunch(discard: true)
    }

    func testBoardRestoresDurableDraftWithoutOpeningLegacyEditor() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let persistence = InMemorySharedPlanPersistence()
        let original = makeStore(server, persistence: persistence)
        await original.refresh()
        await original.startSync(planID: planA)
        try await waitUntilSynchronized(original)
        await original.stopSync(planID: planA)
        await original.loadBoard(planID: planA)
        let circle = try XCTUnwrap(original.board(planID: planA, me: me)?.circles.first?.key)
        let replica = try XCTUnwrap(original.documentSnapshots[planA]?.replicaID)
        let draft = SharedPlanMemoDraft(
            planID: planA, replicaID: replica, circle: circle, text: "East",
            generation: 42, reason: .staged, updatedAt: Date(), recoveryMessage: nil, baseText: ""
        )
        try await persistence.saveMemoDraft(draft)
        let reopened = makeStore(server, persistence: persistence)
        await reopened.load()
        await reopened.loadBoard(planID: planA)
        XCTAssertEqual(reopened.memoDraftsByPlanID[planA]?.first?.generation, 42)
    }

    private func recoverAfterRelaunch(discard: Bool) async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let persistence = InMemorySharedPlanPersistence()
        let original = makeStore(server, persistence: persistence)
        await original.refresh()
        await original.startSync(planID: planA)
        try await waitUntilSynchronized(original)
        await original.stopSync(planID: planA)
        let key = try XCTUnwrap(SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: 12345))
        try await original.addCircle(key, to: planA)
        let issue = SharedPlanSyncIssue.rejectedLocalChanges(supportCode: "SP-OP-302")
        try await original.recordSyncIssue(issue, planID: planA)

        let reopened = makeStore(server, persistence: persistence)
        await reopened.load()
        await reopened.loadBoard(planID: planA)
        await reopened.startSync(planID: planA)
        XCTAssertEqual(reopened.syncStatuses[planA], .quarantined(issue))
        if discard {
            try await reopened.discardUnsyncedContentAndRebootstrap(planID: planA)
        } else {
            try await reopened.rebaseUnsyncedContent(planID: planA)
        }
        try await waitUntil("the recovered plan to sync and acknowledge its edits") {
            guard case .synchronized = reopened.syncStatuses[self.planA] else { return false }
            return reopened.documentSnapshots[self.planA]?.pendingOperationIDs.isEmpty == true
        }
        XCTAssertTrue(reopened.permitsContentMutations(planID: planA))
        XCTAssertEqual(reopened.documentSnapshots[planA]?.pendingOperationIDs, [])
        let shared = try await server.fetchSyncBootstrap(planID: planA)
        let document = try SharedPlanAutomergeDocument(
            data: XCTUnwrap(Data(base64URLString: shared.document)), replicaID: UUID()
        )
        let circles = try await document.circleKeys()
        XCTAssertEqual(circles.contains(key), !discard)
        await reopened.stopSync(planID: planA)
    }

    private func makeStore(
        _ server: ScenarioSharedPlanServer,
        persistence: InMemorySharedPlanPersistence = InMemorySharedPlanPersistence()
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: persistence,
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
    }

    private func waitUntilSynchronized(_ store: SharedPlanStore) async throws {
        try await waitUntil("plan A to synchronize") {
            if case .synchronized = store.syncStatuses[self.planA] { return true }
            return false
        }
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
