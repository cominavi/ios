#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// The scenario fake must pass the same checks as the real service: a real
/// `SharedPlanStore` syncs against it over the real coordinator, Automerge
/// sync and validation, with no quarantine.
@MainActor
final class ScenarioSharedPlanServerTests: XCTestCase {
    private let planA = ScenarioSeed.planA.id

    func testStoreSynchronizesSeededPlanAndSeesTheSeededConflict() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)

        await store.refresh()
        XCTAssertEqual(
            Set(store.plans.map(\.id)),
            [ScenarioSeed.planA.id, ScenarioSeed.planB.id, ScenarioSeed.planC.id]
        )
        XCTAssertEqual(store.plans.first { $0.id == ScenarioSeed.planC.id }?.lifecycle, .archived)

        await store.startSync(planID: planA)
        try await waitUntil("plan A to synchronize") {
            if case .synchronized = store.syncStatuses[self.planA] { return true }
            return false
        }

        let snapshot = try await store.editorSnapshot(planID: planA)
        XCTAssertEqual(snapshot.circles.count, 8)
        XCTAssertNil(snapshot.syncIssue)
        XCTAssertTrue(store.quarantinedRESTWrites.isEmpty)
        XCTAssertTrue(snapshot.permitsContentMutations)
        XCTAssertEqual(snapshot.conflicts.count, 1, "Aoi and Sora both recorded Ren's books")
        try await store.refreshMembers(planID: planA)
        let members = try await store.editorSnapshot(planID: planA).members
        XCTAssertEqual(Set(members.map(\.userID)), Set(ScenarioCast.all.map(\.userID)))

        let smycke = try XCTUnwrap(snapshot.circles.first { $0.key.wcID == ScenarioSeed.smycke })
        XCTAssertEqual(
            Set(smycke.needs.map(\.requesterUserID)),
            [ScenarioCast.mika.userID, ScenarioCast.ren.userID, ScenarioCast.hina.userID]
        )
        let mikasSet = try XCTUnwrap(smycke.needs.first { $0.requesterUserID == ScenarioCast.mika.userID })
        XCTAssertEqual(mikasSet.buyerAllocations, [ScenarioCast.aoi.userID: 2])
        XCTAssertEqual(mikasSet.fulfilledQuantity, 1)

        try await store.refreshNotifications()
        XCTAssertEqual(store.notifications.count, 10)
        XCTAssertEqual(
            store.notifications.filter { $0.eventType == "shared_plan.conflict.v1" }.count,
            1
        )
        await store.stopSync(planID: planA)
    }

    func testTeammateWantAndReactivationReachAnotherReplica() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntil("plan A to synchronize") {
            if case .synchronized = store.syncStatuses[self.planA] { return true }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planA)
        let key = try XCTUnwrap(SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: ScenarioSeed.smycke))
        var need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: ScenarioCast.ren.userID, itemName: "Postcrd", wantedQuantity: 1
        )
        try await store.createPurchaseNeed(need, circle: key, planID: planA)
        try await store.deletePurchaseNeed(need.id, circle: key, planID: planA)
        need.itemName = "Postcard"
        need.unitPrice = 200
        try await store.createPurchaseNeed(need, circle: key, planID: planA)
        try await waitUntil("the server to acknowledge the edits") {
            store.documentSnapshots[self.planA]?.pendingOperationIDs.isEmpty == true
        }
        await store.stopSync(planID: planA)

        let reader = makeStore(server)
        await reader.refresh()
        await reader.startSync(planID: planA)
        try await waitUntil("the corrected want to reach a fresh replica") {
            try await reader.circleContent(circle: key, planID: self.planA)?.needs.contains(need) == true
        }
        await reader.stopSync(planID: planA)
    }

    func testNewWantForNonmemberDoesNotAddACircleOrQueueAnEdit() async throws {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .team, restLatency: .zero))
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntil("plan A to synchronize") {
            if case .synchronized = store.syncStatuses[self.planA] { return true }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planA)
        let key = try XCTUnwrap(SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: 19_990_001))
        let need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: "outside", itemName: "Postcard", wantedQuantity: 1
        )
        do {
            try await store.addCircles([], wanting: need, at: key, to: planA)
            XCTFail("An unknown requester must be rejected before committing the circle")
        } catch {
            XCTAssertEqual(error as? SharedPlanError, .insufficientRole)
        }
        let snapshot = try await store.editorSnapshot(planID: planA)
        XCTAssertFalse(snapshot.circles.contains { $0.key == key })
        XCTAssertEqual(store.documentSnapshots[planA]?.pendingOperationIDs, [])
        await store.stopSync(planID: planA)
    }

    func testSteppedFriendEditArrivesThroughTheSyncSession() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let peers = ScenarioPeerDirector(server: server)
        let store = makeStore(server)
        await store.refresh()
        await store.startSync(planID: planA)
        try await waitUntil("plan A to synchronize") {
            if case .synchronized = store.syncStatuses[self.planA] { return true }
            return false
        }

        // The first scripted edit: Yuki also wants the set at smycke.
        let played = await peers.step()
        XCTAssertTrue(played)

        try await waitUntil("Yuki's need to reach the app") {
            let snapshot = try await store.editorSnapshot(planID: self.planA)
            return snapshot.circles
                .first { $0.key.wcID == ScenarioSeed.smycke }?
                .needs.contains { $0.requesterUserID == ScenarioCast.yuki.userID } == true
        }
        let snapshot = try await store.editorSnapshot(planID: planA)
        XCTAssertNil(snapshot.syncIssue)
        XCTAssertTrue(store.quarantinedRESTWrites.isEmpty)

        try await store.refreshNotifications()
        XCTAssertTrue(store.notifications.contains {
            $0.eventType == "shared_plan.need.create.v1" && $0.readAt == nil
                && $0.createdAt > Date().addingTimeInterval(-60)
        })
        await store.stopSync(planID: planA)
    }

    func testAcceptedInvitationOpensAndSynchronizesThePlan() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        let planD = ScenarioSeed.planD.id
        XCTAssertFalse(store.plans.contains { $0.id == planD })

        let preview = try await server.previewInvitation(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(preview.planID, planD)
        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        try await waitUntil("the accepted plan to appear") {
            store.plans.contains { $0.id == planD }
        }

        await store.startSync(planID: planD)
        try await waitUntil("plan D to synchronize") {
            if case .synchronized = store.syncStatuses[planD] { return true }
            return false
        }
        let snapshot = try await store.editorSnapshot(planID: planD)
        XCTAssertEqual(snapshot.circles.count, 3)
        XCTAssertTrue(store.quarantinedRESTWrites.isEmpty)
        await store.stopSync(planID: planD)
    }

    /// A second Join for a plan this device already holds must not replace
    /// its document: the edits that have not reached the server live there.
    /// The plan list can lag behind (a cold start from a link), so the sheet
    /// cannot always tell that you are in the plan already.
    func testSecondAcceptForAHeldPlanKeepsUnsentEdits() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let persistence = InMemorySharedPlanPersistence()
        let store = makeStore(server, persistence: persistence)
        await store.refresh()
        let planD = ScenarioSeed.planD.id
        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        await store.drainRESTOutbox()
        XCTAssertTrue(store.plans.contains { $0.id == planD })

        await store.startSync(planID: planD)
        try await waitUntil("plan D to synchronize") {
            if case .synchronized = store.syncStatuses[planD] { return true }
            return false
        }
        await store.stopSync(planID: planD)

        // With the session closed, this edit waits on the device.
        let added = try XCTUnwrap(SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: 19_990_001))
        try await store.addCircle(added, to: planD)
        let unsent = try XCTUnwrap(store.documentSnapshots[planD]?.pendingOperationIDs)
        XCTAssertEqual(unsent.count, 1)

        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        await store.drainRESTOutbox()

        XCTAssertTrue(store.pendingRESTWrites.isEmpty, "The second request is answered and gone")
        XCTAssertEqual(store.documentSnapshots[planD]?.pendingOperationIDs, unsent)
        let stored = try await persistence.loadDocument(planID: planD)
        XCTAssertEqual(stored?.pendingOperationIDs, unsent, "The stored document keeps the unsent edit")
        let snapshot = try await store.editorSnapshot(planID: planD)
        XCTAssertTrue(snapshot.circles.contains { $0.key == added }, "The circle added offline is still in the plan")
    }

    /// A frame the backend refuses ends the session as in production: an
    /// error that is never retryable, then a closed socket. A retryable
    /// error would make the app reconnect in a loop where production
    /// quarantines the plan.
    func testRefusedFrameEndsTheSessionLikeTheBackend() async throws {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let request = try await server.sharedPlanSyncWebSocketRequest(planID: planA)
        let socket = try await server.connect(request: request)
        let hello = try JSONDecoder().decode(SharedPlanSyncHello.self, from: try await socket.receive())

        let outOfOrder = SharedPlanClientSyncFrame(
            v: 1,
            type: "sync",
            planID: planA,
            sessionID: hello.sessionID,
            replicaID: UUID(),
            actorID: "0123456789abcdef0123456789abcdef",
            seq: hello.nextClientSeq + 1,
            frameID: UUID(),
            payload: "AA"
        )
        try await socket.send(JSONEncoder().encode(outOfOrder))

        let refusal = try JSONDecoder().decode(
            SharedPlanSyncErrorFrame.self,
            from: try await socket.receive()
        )
        XCTAssertEqual(refusal.code, "sync_sequence_violation")
        XCTAssertFalse(refusal.retryable)
        do {
            _ = try await socket.receive()
            XCTFail("The server closes the socket after a refusal")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
    }

    /// The Shared Plans screen restarts its refresh task when the catalog
    /// opens, which cancels a first fetch still in flight. That is no error
    /// to show; the scenario launch surfaced it as a toast.
    func testCancelledFirstRefreshReportsNoIssue() async throws {
        let (started, startedContinuation) = AsyncStream.makeStream(of: String.self)
        // Long enough that the refresh cannot finish before the cancel.
        let server = ScenarioSharedPlanServer(
            scenario: .team,
            restLatency: .seconds(60),
            requestStarted: { startedContinuation.yield($0) }
        )
        let store = makeStore(server)
        await store.load()
        let refresh = Task {
            await store.refresh()
            startedContinuation.finish()
        }
        var fetchedPlans = false
        for await request in started where request == "fetchPlans()" {
            fetchedPlans = true
            break
        }
        XCTAssertTrue(fetchedPlans, "The refresh never asked for the plans")
        refresh.cancel()
        await refresh.value
        XCTAssertTrue(store.plans.isEmpty)
        XCTAssertNil(store.issueMessage)
        XCTAssertFalse(store.planListUnavailable)

        let offline = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            actorUserID: { ScenarioCast.mika.userID }
        )
        await offline.refresh()
        XCTAssertTrue(offline.planListUnavailable, "A real failure is still reported")
        XCTAssertNil(offline.issueMessage, "The tab says it, not a toast about a change")
    }

    func testStoredXImportMatchesTwelveDemoCircles() {
        let seed = ScenarioFollowingImportService.storedResult(
            eventNumber: 104,
            importedAt: Date(timeIntervalSince1970: 1_723_200_000)
        )
        XCTAssertEqual(seed.state.followingCount, 40)
        // Twelve circles in thirteen spaces: 柿の種一粒 has East Ｎ01a and b,
        // and a search stores and counts each space.
        XCTAssertEqual(seed.state.matchedCircleCount, 13)
        XCTAssertEqual(seed.sources.count, 13)
        XCTAssertTrue(ScenarioFollowingImportService.accounts.allSatisfy { $0.profilePicture == nil })
    }

    func testLaunchArgumentsSelectScenarioAndPeerMode() {
        XCTAssertNil(AppScenario.parse(arguments: ["ComiNavi"]))
        let team = AppScenario.parse(arguments: ["ComiNavi", "-cominavi-scenario", "team-live"])
        XCTAssertEqual(team?.name, .teamLive)
        XCTAssertEqual(team?.peerMode, .live)
        let stepped = AppScenario.parse(arguments: [
            "ComiNavi", "-cominavi-scenario", "team", "-cominavi-scenario-peers", "step",
        ])
        XCTAssertEqual(stepped?.peerMode, .step)
        XCTAssertEqual(stepped?.accountService.circlemsMode, .copies)
        let refused = AppScenario.parse(arguments: [
            "ComiNavi", "-cominavi-scenario", "team", "-cominavi-scenario-circlems", "refused",
        ])
        XCTAssertEqual(refused?.accountService.circlemsMode, .refused)
        let signIn = AppScenario.parse(arguments: [
            "ComiNavi", "-cominavi-scenario", "team", "-cominavi-scenario-circlems", "sign-in",
        ])
        XCTAssertEqual(signIn?.accountService.circlemsMode, .signIn)
        XCTAssertEqual(refused?.sharedPlanServer.restLatency, .milliseconds(120))
        let slow = AppScenario.parse(arguments: [
            "ComiNavi", "-cominavi-scenario", "team", "-cominavi-scenario-plans", "slow",
        ])
        XCTAssertEqual(slow?.sharedPlanServer.restLatency, .seconds(3))
    }

    private func makeStore(
        _ server: ScenarioSharedPlanServer,
        persistence: any SharedPlanPersisting = InMemorySharedPlanPersistence()
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: persistence,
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
