import Foundation
import Network
import XCTest
@testable import ComiNavi

/// The sync coordinator on a bad network: a restart in the middle of a
/// session, a connect that never ends, a socket that goes quiet.
final class SharedPlanSyncRecoveryTests: XCTestCase {
    // MARK: A restart during a live session

    /// The network comes back while the store saves a friend's frame. The
    /// restart ends the session, and the run that the restart replaced must
    /// not then tell the store that the server turned edits off.
    func testRunReplacedDuringFrameCallbackPublishesNothing() async throws {
        try await verifyReplacedRunPublishesNothing(suspendedAt: .frameCallback)
    }

    func testRunReplacedDuringAcknowledgementCallbackPublishesNothing() async throws {
        try await verifyReplacedRunPublishesNothing(suspendedAt: .acknowledgementCallback)
    }

    /// The restart comes while the replaced run asks for the count of unsent
    /// edits, right before it would send them. With unsent edits and a reset
    /// session this run used to publish "connected, edits off".
    func testRunReplacedBeforeSendingUnsentEditsPublishesNothing() async throws {
        try await verifyReplacedRunPublishesNothing(suspendedAt: .pendingCountBeforeSecondSend)
    }

    private enum SuspensionPoint {
        case frameCallback
        case acknowledgementCallback
        /// The fourth count: hello status, first send, frame status, second send.
        case pendingCountBeforeSecondSend
    }

    private func verifyReplacedRunPublishesNothing(
        suspendedAt point: SuspensionPoint,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let planID = UUID().uuidString.lowercased()
        let document = try SharedPlanAutomergeDocument(
            fixturePlanID: planID,
            comiketNo: 108,
            replicaID: UUID()
        )
        let sessionID = UUID()
        let socket = ScriptedSharedPlanSyncSocket()
        await socket.enqueue(try JSONEncoder().encode(
            SharedPlanSyncHello.test(planID: planID, sessionID: sessionID)
        ))
        // Every connect after the first one fails, as on a network that
        // came back for a moment only.
        let connector = ScriptedSharedPlanSyncConnector([.socket(socket)])
        let log = SharedPlanSyncStatusLog()
        let gate = SharedPlanTestGate()
        // The replaced run reports here when it leaves the gate, as the
        // last step of its callback.
        let resumed = SharedPlanTestGate()
        await resumed.open()
        let pendingCounts = CallCounter()
        let coordinator = SharedPlanSyncCoordinator(
            planID: planID,
            authorizer: StaticSharedPlanSyncAuthorizer(),
            connector: connector,
            session: SharedPlanSyncSession(planID: planID, document: document),
            callbacks: SharedPlanSyncCoordinatorCallbacks(
                pendingOperationCount: {
                    let call = await pendingCounts.next()
                    if point == .pendingCountBeforeSecondSend, call == 4 {
                        await gate.pass()
                        await resumed.pass()
                    }
                    // One unsent edit, so a run that reads "edits off" from
                    // a reset session would hold it back and say so.
                    return 1
                },
                generateOutboundFrame: { session in
                    try await session.nextOutboundFrame()
                },
                receiveServerFrame: { _, _ in
                    if point == .frameCallback {
                        await gate.pass()
                        await resumed.pass()
                    }
                    return true
                },
                receiveAcknowledgement: { _, _ in
                    if point == .acknowledgementCallback {
                        await gate.pass()
                        await resumed.pass()
                    }
                    return []
                },
                receiveError: { _ in nil },
                updateStatus: { await log.record($0) }
            ),
            reconnectBaseDelayNanoseconds: 1_000_000
        )

        await coordinator.start()
        let sent = await socket.waitForSentFrame(count: 1)
        let negotiation = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: sent[0])
        switch point {
        case .frameCallback, .pendingCountBeforeSecondSend:
            await socket.enqueue(try JSONEncoder().encode(SharedPlanServerSyncFrame(
                v: 1,
                type: "sync",
                planID: planID,
                sessionID: sessionID,
                seq: 1,
                frameID: UUID(),
                payload: ""
            )))
        case .acknowledgementCallback:
            await socket.enqueue(try JSONEncoder().encode(SharedPlanSyncAcknowledgement(
                v: 1,
                type: "ack",
                sessionID: sessionID,
                ackSeq: negotiation.seq,
                frameID: negotiation.frameID,
                documentHeads: await document.heads()
            )))
        }
        await gate.waitForArrival()
        let statusCountBeforeRestart = await log.statuses.count

        await coordinator.restartAfterNetworkRecovery()
        await connector.waitForAttempt(count: 2)
        await log.waitFor { if case .reconnecting = $0 { true } else { false } }
        let countsBeforeResume = await pendingCounts.count
        let attemptsBeforeResume = await connector.attemptCount

        await gate.open()
        // The replaced run left the gate and is on its way back to the
        // coordinator: its callback returns next. The new run then fails
        // three more connects, each after a backoff and many steps on the
        // same coordinator. Those steps queue behind the replaced run, so
        // it has ended by then.
        await resumed.waitForArrival()
        let attemptsAfterResume = await connector.attemptCount
        await connector.waitForAttempt(count: attemptsAfterResume + 3)

        let disabled = await log.statusesWithMutationsDisabled
        XCTAssertEqual(
            disabled,
            [],
            "A replaced run must not publish the reset session's flag as the server's decision",
            file: file,
            line: line
        )
        let statusesAfterRestart = await log.statuses.dropFirst(statusCountBeforeRestart)
        XCTAssertTrue(
            statusesAfterRestart.allSatisfy {
                switch $0 {
                case .connecting, .reconnecting: true
                default: false
                }
            },
            "Only the new run publishes after a restart, got \(Array(statusesAfterRestart))",
            file: file,
            line: line
        )
        let countsAfterResume = await pendingCounts.count
        XCTAssertEqual(
            countsAfterResume,
            countsBeforeResume,
            "A replaced run must stop at its next step",
            file: file,
            line: line
        )
        let sentAfterResume = await socket.sentFrameCount
        XCTAssertEqual(sentAfterResume, 1, file: file, line: line)
        await coordinator.stop()
    }

    // MARK: A stop, or a second restart, during a restart

    /// The close of a socket takes time. A stop that comes during the close
    /// of a restart must win: the restart must not start a run after it.
    func testStopDuringARestartLeavesTheCoordinatorStopped() async throws {
        let live = try await LiveCoordinator(sockets: 2)
        await live.coordinator.start()
        _ = await live.sockets[0].waitForSentFrame(count: 1)

        let closeGate = SharedPlanTestGate()
        await live.sockets[0].suspendNextClose(at: closeGate)
        let restart = Task { await live.coordinator.restartAfterNetworkRecovery() }
        await closeGate.waitForArrival()
        await live.coordinator.stop()
        await closeGate.open()
        await restart.value

        let hasRun = await live.coordinator.hasRun
        XCTAssertFalse(hasRun, "The restart must not bring a stopped coordinator back")
        let statuses = await live.log.statuses
        XCTAssertEqual(statuses.last, .idle)
    }

    /// Two restarts at the same moment, as a network change and a return to
    /// the foreground give. Exactly one run must follow.
    func testSecondRestartDuringARestartStartsOneRun() async throws {
        let live = try await LiveCoordinator(sockets: 3)
        await live.coordinator.start()
        _ = await live.sockets[0].waitForSentFrame(count: 1)

        let closeGate = SharedPlanTestGate()
        await live.sockets[0].suspendNextClose(at: closeGate)
        let first = Task { await live.coordinator.restartAfterNetworkRecovery() }
        await closeGate.waitForArrival()
        await live.coordinator.restartAfterNetworkRecovery()
        // The second restart started its run, on the second socket.
        _ = await live.sockets[1].waitForSentFrame(count: 1)
        let statusCount = await live.log.statuses.count
        await closeGate.open()
        await first.value

        // The run of the second restart is still the current one: it takes
        // the answer to its first frame. A run that the first restart
        // started after it would publish `.connecting` here.
        try await live.acknowledgeFirstFrame(socket: 1)
        let next = await live.log.firstStatus(after: statusCount) { _ in true }
        guard case .synchronized = next else {
            return XCTFail("The first restart started a second run: \(next)")
        }
        let attempts = await live.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await live.coordinator.stop()
    }

    /// A run that lost its socket closes it. A restart during that close
    /// starts a new session. The end of the old close must not reset the
    /// new session.
    func testLateCloseOfAFailedRunKeepsTheNewSession() async throws {
        let live = try await LiveCoordinator(sockets: 2)
        await live.coordinator.start()
        _ = await live.sockets[0].waitForSentFrame(count: 1)

        let closeGate = SharedPlanTestGate()
        await live.sockets[0].suspendNextClose(at: closeGate)
        await live.sockets[0].failReceive(with: URLError(.networkConnectionLost))
        // The failed run is in the close of its socket.
        await closeGate.waitForArrival()
        await live.coordinator.restartAfterNetworkRecovery()
        _ = await live.sockets[1].waitForSentFrame(count: 1)
        let statusCount = await live.log.statuses.count

        await closeGate.open()
        await live.sockets[0].waitForClose(count: 1)
        // The close returns to the coordinator next. These calls queue
        // behind it.
        _ = await live.coordinator.hasRun
        _ = await live.coordinator.hasRun

        // The new session still knows its first frame. A session that the
        // old close reset would refuse the answer and reconnect.
        try await live.acknowledgeFirstFrame(socket: 1)
        let next = await live.log.firstStatus(after: statusCount) { _ in true }
        guard case .synchronized = next else {
            return XCTFail("The late close reset the new session: \(next)")
        }
        let attempts = await live.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await live.coordinator.stop()
    }

    /// A coordinator on scripted sockets, each with its hello ready.
    private struct LiveCoordinator {
        let planID = UUID().uuidString.lowercased()
        let document: SharedPlanAutomergeDocument
        let sockets: [ScriptedSharedPlanSyncSocket]
        let sessionIDs: [UUID]
        let connector: ScriptedSharedPlanSyncConnector
        let log = SharedPlanSyncStatusLog()
        let coordinator: SharedPlanSyncCoordinator

        init(sockets count: Int) async throws {
            document = try SharedPlanAutomergeDocument(
                fixturePlanID: planID,
                comiketNo: 108,
                replicaID: UUID()
            )
            var sockets: [ScriptedSharedPlanSyncSocket] = []
            var sessionIDs: [UUID] = []
            for _ in 0..<count {
                let socket = ScriptedSharedPlanSyncSocket()
                let sessionID = UUID()
                await socket.enqueue(try JSONEncoder().encode(
                    SharedPlanSyncHello.test(planID: planID, sessionID: sessionID)
                ))
                sockets.append(socket)
                sessionIDs.append(sessionID)
            }
            self.sockets = sockets
            self.sessionIDs = sessionIDs
            connector = ScriptedSharedPlanSyncConnector(sockets.map { .socket($0) })
            let log = log
            coordinator = SharedPlanSyncCoordinator(
                planID: planID,
                authorizer: StaticSharedPlanSyncAuthorizer(),
                connector: connector,
                session: SharedPlanSyncSession(planID: planID, document: document),
                callbacks: SharedPlanSyncCoordinatorCallbacks(
                    pendingOperationCount: { 0 },
                    generateOutboundFrame: { session in
                        try await session.nextOutboundFrame()
                    },
                    receiveServerFrame: { session, frame in
                        try await session.receiveServerFrame(frame)
                    },
                    receiveAcknowledgement: { session, acknowledgement in
                        try await session.receiveAcknowledgement(acknowledgement)
                    },
                    receiveError: { _ in nil },
                    updateStatus: { await log.record($0) }
                ),
                reconnectBaseDelayNanoseconds: 1_000_000
            )
        }

        /// The server's answer to the first frame on socket `index`.
        func acknowledgeFirstFrame(socket index: Int) async throws {
            let socket = sockets[index]
            let sent = await socket.waitForSentFrame(count: 1)
            let negotiation = try JSONDecoder().decode(
                SharedPlanClientSyncFrame.self,
                from: sent[0]
            )
            await socket.enqueue(try JSONEncoder().encode(SharedPlanSyncAcknowledgement(
                v: 1,
                type: "ack",
                sessionID: sessionIDs[index],
                ackSeq: negotiation.seq,
                frameID: negotiation.frameID,
                documentHeads: await document.heads()
            )))
        }
    }

    /// The whole path through the store: the network comes back while the
    /// store saves a friend's frame, the next connect fails, and the member
    /// has an unsent edit. The plan must stay editable offline, also after a
    /// relaunch.
    ///
    /// The recovery waits for the store's lock, so the restart and the end
    /// of the frame callback run at the same moment on two actors. The old
    /// coordinator lost the authority only when the restart won, so this
    /// test did not fail on it every time. The three tests above fix the
    /// order and did.
    @MainActor
    func testNetworkRecoveryDuringInboundFrameKeepsOfflineEditAuthority() async throws {
        let planID = UUID().uuidString.lowercased()
        let plan = Self.makePlan(id: planID)
        let persistence = GatedSharedPlanPersistence()
        let seed = try SharedPlanAutomergeDocument(
            fixturePlanID: planID,
            comiketNo: plan.comiketNo,
            replicaID: UUID()
        )
        let bootstrap = await seed.save()
        let local = try SharedPlanAutomergeDocument(
            data: bootstrap,
            replicaID: try await persistence.replicaID()
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await local.snapshot(pendingOperationIDs: []),
            removingWriteID: nil
        )
        let server = try SharedPlanAutomergeDocument(data: bootstrap, replicaID: UUID())
        _ = try await server.addCircle(
            try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 7_101)),
            operationID: UUID(),
            actorUserID: "friend",
            authoredAt: Date(timeIntervalSince1970: 2)
        )

        let sessionID = UUID()
        let socket = ScriptedSharedPlanSyncSocket()
        await socket.enqueue(try JSONEncoder().encode(
            SharedPlanSyncHello.test(planID: planID, sessionID: sessionID)
        ))
        let connector = ScriptedSharedPlanSyncConnector([.socket(socket)])
        let store = SharedPlanStore(
            persistence: persistence,
            syncRequestAuthorizer: StaticSharedPlanSyncAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()
        await store.startSync(planID: planID)
        let sent = await socket.waitForSentFrame(count: 1)
        let negotiation = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: sent[0])
        let grantedAuthority = try await persistence.loadDocument(planID: planID)?
            .offlineMutationAuthority
        XCTAssertEqual(grantedAuthority, true)

        // An unsent edit: the session waits for the server's answer to its
        // first frame, so this edit is not on the wire yet.
        let ownCircle = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 7_102))
        let added = try await store.addCircle(ownCircle, to: planID)
        XCTAssertTrue(added)

        await server.beginSyncSession(id: sessionID)
        try await server.receiveSyncMessage(
            sessionID: sessionID,
            message: try XCTUnwrap(Data(base64URLString: negotiation.payload))
        )
        let reply = try await server.generateSyncMessage(sessionID: sessionID)
        let saveGate = SharedPlanTestGate()
        await persistence.suspendNextSaveMutation(at: saveGate)
        await socket.enqueue(try JSONEncoder().encode(SharedPlanServerSyncFrame(
            v: 1,
            type: "sync",
            planID: planID,
            sessionID: sessionID,
            seq: 1,
            frameID: UUID(),
            payload: try XCTUnwrap(reply).base64URLEncodedString
        )))
        await saveGate.waitForArrival()

        // The save of the frame holds the store's lock, and the recovery
        // waits for it. So the restart lands right after the frame.
        let recovery = Task { @MainActor in await store.networkBecameReachable() }
        await Task.yield()
        await saveGate.open()
        await recovery.value
        // The second connect failed. The third comes after the first
        // backoff, long after the replaced run ended.
        await connector.waitForAttempt(count: 3)

        XCTAssertTrue(
            store.permitsContentMutations(planID: planID),
            "A failed reconnect must leave the plan editable offline"
        )
        let authorityAfterRecovery = try await persistence.loadDocument(planID: planID)?
            .offlineMutationAuthority
        XCTAssertEqual(authorityAfterRecovery, true)
        let offlineCircle = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 7_103))
        let addedOffline = try await store.addCircle(offlineCircle, to: planID)
        XCTAssertTrue(addedOffline)
        await store.stopSync(planID: planID)

        let relaunched = SharedPlanStore(persistence: persistence, actorUserID: { "user-1" })
        await relaunched.load()
        let addedAfterRelaunch = try await relaunched.addCircle(
            try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 7_104)),
            to: planID
        )
        XCTAssertTrue(addedAfterRelaunch)
    }

    // MARK: A connect that gets no answer

    /// Network.framework has no connect timeout. A handshake that gets no
    /// answer must end at the coordinator's deadline, and the backoff must
    /// then try again.
    func testConnectWithNoAnswerEndsAtTheDeadlineAndTheLateSocketIsClosed() async throws {
        let planID = UUID().uuidString.lowercased()
        let document = try SharedPlanAutomergeDocument(
            fixturePlanID: planID,
            comiketNo: 108,
            replicaID: UUID()
        )
        let hung = SharedPlanTestGate()
        let lateSocket = ScriptedSharedPlanSyncSocket()
        let socket = ScriptedSharedPlanSyncSocket()
        await socket.enqueue(try JSONEncoder().encode(
            SharedPlanSyncHello.test(planID: planID, sessionID: UUID())
        ))
        let connector = ScriptedSharedPlanSyncConnector([
            .hung(hung, then: lateSocket),
            .socket(socket),
        ])
        let clock = SharedPlanTestClock()
        let log = SharedPlanSyncStatusLog()
        let coordinator = SharedPlanSyncCoordinator(
            planID: planID,
            authorizer: StaticSharedPlanSyncAuthorizer(),
            connector: connector,
            session: SharedPlanSyncSession(planID: planID, document: document),
            callbacks: SharedPlanSyncCoordinatorCallbacks(
                pendingOperationCount: { 0 },
                generateOutboundFrame: { session in
                    try await session.nextOutboundFrame()
                },
                receiveServerFrame: { session, frame in
                    try await session.receiveServerFrame(frame)
                },
                receiveAcknowledgement: { session, acknowledgement in
                    try await session.receiveAcknowledgement(acknowledgement)
                },
                receiveError: { _ in nil },
                updateStatus: { await log.record($0) }
            ),
            sleep: clock.sleep
        )

        await coordinator.start()
        await connector.waitForAttempt(count: 1)
        // The production deadline: 20 s.
        await clock.waitForSleeper(nanoseconds: 20_000_000_000)
        let statusesBeforeDeadline = await log.statuses
        XCTAssertEqual(statusesBeforeDeadline, [.connecting])

        await clock.advance(nanoseconds: 20_000_000_000)
        await log.waitFor { if case .reconnecting = $0 { true } else { false } }
        // The first backoff.
        await clock.waitForSleeper(nanoseconds: 1_000_000_000)
        await clock.advance(nanoseconds: 1_000_000_000)
        await log.waitFor { if case .connected = $0 { true } else { false } }
        let attempts = await connector.attemptCount
        XCTAssertEqual(attempts, 2)

        // The first connect opens after all. Nothing uses its socket, so
        // the coordinator closes it and keeps the live one.
        await hung.open()
        await lateSocket.waitForClose(count: 1)
        let liveSocketCloses = await socket.closeCount
        XCTAssertEqual(liveSocketCloses, 0)
        await coordinator.stop()
    }

    func testWaitingConnectionEndsTheOpenAsAFailure() throws {
        let aborted = NWError.posix(.ECONNABORTED)
        // A rejected upgrade, a refused connect and a DNS failure all show
        // as `.waiting`, and Network.framework then waits for a path change.
        guard case .failure(let waitingError) = SharedPlanNWConnectionOpening.result(
            for: .waiting(aborted)
        ) else { return XCTFail("A waiting connection must end the open") }
        XCTAssertEqual(waitingError as? NWError, aborted)
        guard case .failure(let failedError) = SharedPlanNWConnectionOpening.result(
            for: .failed(aborted)
        ) else { return XCTFail("A failed connection must end the open") }
        XCTAssertEqual(failedError as? NWError, aborted)
        guard case .failure(let cancelledError) = SharedPlanNWConnectionOpening.result(
            for: .cancelled
        ) else { return XCTFail("A cancelled connection must end the open") }
        XCTAssertTrue(cancelledError is CancellationError)
        guard case .success = SharedPlanNWConnectionOpening.result(for: .ready) else {
            return XCTFail("A ready connection is open")
        }
        XCTAssertNil(SharedPlanNWConnectionOpening.result(for: .setup))
        XCTAssertNil(SharedPlanNWConnectionOpening.result(for: .preparing))
    }

    // MARK: Fixtures

    static func makePlan(id: String) -> SharedPlan {
        SharedPlan(
            id: id,
            name: "Sync recovery",
            comiketNo: 108,
            ownership: .owned,
            role: .owner,
            lifecycle: .active,
            revision: 1,
            circleKeys: [],
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }
}

private actor CallCounter {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
