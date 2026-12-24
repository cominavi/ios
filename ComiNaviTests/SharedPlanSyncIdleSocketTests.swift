import Foundation
import UserNotifications
import XCTest
@testable import ComiNavi

/// A quiet socket that the network dropped without a close, and the return
/// of the app to the foreground. The clock is moved by hand: the production
/// intervals are 25 s of quiet before a ping and 10 s for its pong.
final class SharedPlanSyncIdleSocketTests: XCTestCase {
    private static let idleInterval: UInt64 = 25_000_000_000
    private static let pongDeadline: UInt64 = 10_000_000_000
    private static let firstBackoff: UInt64 = 1_000_000_000

    // MARK: The idle ping

    /// The audit's case: a member only watches the plan, and the socket is
    /// dead with no close. Before the ping the session stayed
    /// "synchronized" on it for ever.
    func testQuietSocketWithNoPongIsReplacedAtThePongDeadline() async throws {
        let fixture = try await Fixture(sessions: 2, failedConnectsFirst: 2)
        let dead = fixture.sockets[0]
        await dead.stopAnsweringPings()
        await fixture.coordinator.start()
        await fixture.passTwoFailedConnects()
        try await fixture.synchronize(session: 0)

        await fixture.clock.waitForSleeper(nanoseconds: Self.idleInterval)
        await fixture.clock.advance(nanoseconds: Self.idleInterval)
        await dead.waitForPing(count: 1)
        await fixture.clock.waitForSleeper(nanoseconds: Self.pongDeadline)
        // The pong can still come: the session is not given up yet.
        let attemptsBeforeDeadline = await fixture.connector.attemptCount
        XCTAssertEqual(attemptsBeforeDeadline, 3)
        let closesBeforeDeadline = await dead.closeCount
        XCTAssertEqual(closesBeforeDeadline, 0)
        let reconnectsBeforeDeadline = await fixture.log.statuses.filter(Self.isReconnecting)
        XCTAssertEqual(reconnectsBeforeDeadline.count, 2, "Only the failed connects")

        await fixture.clock.advance(nanoseconds: Self.pongDeadline)
        await fixture.log.waitForCount(3, Self.isReconnecting)
        await dead.waitForClose(count: 1)
        // No pong is no proof of health: the backoff goes on, 1, 2, 4 s.
        await fixture.clock.waitForSleeper(nanoseconds: 4 * Self.firstBackoff)
        await fixture.clock.advance(nanoseconds: 4 * Self.firstBackoff)
        try await fixture.synchronize(session: 1)
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 4)
        await fixture.coordinator.stop()
    }

    /// The ping must not take the receive away from the session: a drop
    /// that follows an answered ping is still seen at once.
    func testSocketThatAnsweredAPingStillReportsADrop() async throws {
        let fixture = try await Fixture(sessions: 2, failedConnectsFirst: 2)
        let socket = fixture.sockets[0]
        await fixture.coordinator.start()
        await fixture.passTwoFailedConnects()
        try await fixture.synchronize(session: 0)

        await fixture.clock.waitForSleeper(nanoseconds: Self.idleInterval)
        await fixture.clock.advance(nanoseconds: Self.idleInterval)
        await socket.waitForPing(count: 1)
        // The next idle interval: the pong came.
        await fixture.clock.waitForRequest(nanoseconds: Self.idleInterval, count: 2)
        let reconnects = await fixture.log.statuses.filter(Self.isReconnecting)
        XCTAssertEqual(reconnects.count, 2, "Only the failed connects")

        await socket.failReceive(with: URLError(.networkConnectionLost))
        await fixture.log.waitForCount(3, Self.isReconnecting)
        // The pong proved the session healthy, so the backoff starts again.
        await fixture.clock.waitForRequest(nanoseconds: Self.firstBackoff, count: 2)
        await fixture.clock.advance(nanoseconds: Self.firstBackoff)
        try await fixture.synchronize(session: 1)
        await fixture.coordinator.stop()
    }

    /// A stop during the wait for a pong ends the run with no reconnect.
    func testStopDuringThePongWaitDoesNotReconnect() async throws {
        let fixture = try await Fixture(sessions: 2)
        let dead = fixture.sockets[0]
        await dead.stopAnsweringPings()
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 0)
        await fixture.clock.waitForSleeper(nanoseconds: Self.idleInterval)
        await fixture.clock.advance(nanoseconds: Self.idleInterval)
        await dead.waitForPing(count: 1)
        await fixture.clock.waitForSleeper(nanoseconds: Self.pongDeadline)

        await fixture.coordinator.stop()
        let statusesAfterStop = await fixture.log.statuses
        XCTAssertEqual(statusesAfterStop.last, .idle)
        // The deadline of the stopped run passes. Then a new start gets
        // the next socket: the stopped run did not take it.
        await fixture.clock.advance(nanoseconds: Self.pongDeadline)
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 1)
        let statuses = await fixture.log.statuses
        XCTAssertEqual(statuses.filter(Self.isReconnecting), [])
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await fixture.coordinator.stop()
    }

    // MARK: The return to the foreground

    func testForegroundAfterALongAbsenceStartsANewSession() async throws {
        let fixture = try await Fixture(sessions: 2)
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 0)

        await fixture.coordinator.appBecameActive(afterLongAbsence: true)
        await fixture.sockets[0].waitForClose(count: 1)
        // No backoff: the new session connects at once.
        try await fixture.synchronize(session: 1)
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        let pings = await fixture.sockets[0].pingCount
        XCTAssertEqual(pings, 0)
        await fixture.coordinator.stop()
    }

    /// After a short absence the socket is most likely alive. The session
    /// stays, and the ping goes out now, not at the end of the interval.
    func testForegroundAfterAShortAbsencePingsTheQuietSocketAtOnce() async throws {
        let fixture = try await Fixture(sessions: 2)
        let socket = fixture.sockets[0]
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 0)
        // The session is quiet now. The clock does not move in this test.
        await fixture.clock.waitForSleeper(nanoseconds: Self.idleInterval)

        await fixture.coordinator.appBecameActive(afterLongAbsence: false)
        await socket.waitForPing(count: 1)
        // The next idle interval: the pong came.
        await fixture.clock.waitForRequest(nanoseconds: Self.idleInterval, count: 2)
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 1)
        let closes = await socket.closeCount
        XCTAssertEqual(closes, 0)
        await fixture.coordinator.stop()
    }

    /// The member opens the app while the coordinator waits out a reconnect
    /// delay, which can be 30 s. The connect must not wait for the rest.
    func testForegroundDuringAReconnectDelayConnectsAtOnce() async throws {
        let fixture = try await Fixture(sessions: 1, failedConnectsFirst: 1)
        await fixture.coordinator.start()
        await fixture.log.waitFor(Self.isReconnecting)
        await fixture.clock.waitForSleeper(nanoseconds: Self.firstBackoff)

        await fixture.coordinator.appBecameActive(afterLongAbsence: false)
        // The clock did not move: the delay did not end by itself.
        try await fixture.synchronize(session: 0)
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await fixture.coordinator.stop()
    }

    /// The member opens the app while the failed session still closes its
    /// socket, before the reconnect delay begins.
    func testForegroundDuringTheCloseOfAFailedSessionConnectsAtOnce() async throws {
        let fixture = try await Fixture(sessions: 2)
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 0)
        let closing = SharedPlanTestGate()
        await fixture.sockets[0].suspendNextClose(at: closing)
        await fixture.sockets[0].failReceive(with: URLError(.networkConnectionLost))
        await closing.waitForArrival()

        await fixture.coordinator.appBecameActive(afterLongAbsence: false)
        // The clock did not move, and the old close has not ended.
        try await fixture.synchronize(session: 1)
        await closing.open()
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await fixture.coordinator.stop()
    }

    /// The app has a few seconds of background time for an unsent edit. A
    /// reconnect delay must not use them up, and a working session stays.
    func testEndReconnectDelayConnectsAtOnceAndLeavesALiveSessionAlone() async throws {
        let fixture = try await Fixture(sessions: 2, failedConnectsFirst: 1)
        await fixture.coordinator.start()
        await fixture.clock.waitForSleeper(nanoseconds: Self.firstBackoff)

        await fixture.coordinator.endReconnectDelay()
        // The clock did not move.
        try await fixture.synchronize(session: 0)
        await fixture.coordinator.endReconnectDelay()
        let attempts = await fixture.connector.attemptCount
        XCTAssertEqual(attempts, 2)
        let closes = await fixture.sockets[0].closeCount
        XCTAssertEqual(closes, 0)
        await fixture.coordinator.stop()
        await fixture.coordinator.endReconnectDelay()
        let hasRun = await fixture.coordinator.hasRun
        XCTAssertFalse(hasRun)
    }

    /// The store stops a coordinator when no screen shows its plan. A
    /// return to the foreground must not start it again.
    func testForegroundDoesNotStartAStoppedCoordinator() async throws {
        let fixture = try await Fixture(sessions: 2)
        await fixture.coordinator.start()
        try await fixture.synchronize(session: 0)
        await fixture.coordinator.stop()

        await fixture.coordinator.appBecameActive(afterLongAbsence: true)
        let hasRunAfterLongAbsence = await fixture.coordinator.hasRun
        XCTAssertFalse(hasRunAfterLongAbsence)
        await fixture.coordinator.appBecameActive(afterLongAbsence: false)
        let hasRunAfterShortAbsence = await fixture.coordinator.hasRun
        XCTAssertFalse(hasRunAfterShortAbsence)
        let statuses = await fixture.log.statuses
        XCTAssertEqual(statuses.last, .idle)
    }

    // MARK: The store

    @MainActor
    func testStoreStartsSyncAgainOnlyAfterALongBackgroundStay() async throws {
        let planID = UUID().uuidString.lowercased()
        let plan = SharedPlanSyncRecoveryTests.makePlan(id: planID)
        let persistence = InMemorySharedPlanPersistence()
        let seed = try SharedPlanAutomergeDocument(
            fixturePlanID: planID,
            comiketNo: plan.comiketNo,
            replicaID: UUID()
        )
        let local = try SharedPlanAutomergeDocument(
            data: await seed.save(),
            replicaID: try await persistence.replicaID()
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await local.snapshot(pendingOperationIDs: []),
            removingWriteID: nil
        )
        let first = ScriptedSharedPlanSyncSocket()
        let second = ScriptedSharedPlanSyncSocket()
        for socket in [first, second] {
            await socket.enqueue(try JSONEncoder().encode(
                SharedPlanSyncHello.test(planID: planID, sessionID: UUID())
            ))
        }
        let connector = ScriptedSharedPlanSyncConnector([.socket(first), .socket(second)])
        let store = SharedPlanStore(
            persistence: persistence,
            syncRequestAuthorizer: StaticSharedPlanSyncAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()
        await store.startSync(planID: planID)
        _ = await first.waitForSentFrame(count: 1)

        // Only inactive, for example under Control Centre, and then a
        // short stay in the background: the session stays.
        await store.sceneBecameActive(secondsInBackground: nil)
        await store.sceneBecameActive(
            secondsInBackground: SharedPlanStore.longBackgroundStaySeconds - 1
        )
        let attemptsAfterShortStays = await connector.attemptCount
        XCTAssertEqual(attemptsAfterShortStays, 1)
        let closesAfterShortStays = await first.closeCount
        XCTAssertEqual(closesAfterShortStays, 0)

        await store.sceneBecameActive(
            secondsInBackground: SharedPlanStore.longBackgroundStaySeconds
        )
        await first.waitForClose(count: 1)
        _ = await second.waitForSentFrame(count: 1)
        let attempts = await connector.attemptCount
        XCTAssertEqual(attempts, 2)
        await store.stopSync(planID: planID)
    }

    // MARK: Push registration

    func testPushRegistrationIsTriedAgainOnlyWhileItIsNotConfirmedAndAllowed() {
        for status in [UNAuthorizationStatus.authorized, .provisional, .ephemeral] {
            XCTAssertTrue(PushTokenRegistration.needsRetry(
                isConfirmed: false,
                authorizationStatus: status,
                deviceEnabled: true
            ))
            XCTAssertFalse(PushTokenRegistration.needsRetry(
                isConfirmed: true,
                authorizationStatus: status,
                deviceEnabled: true
            ), "The server has the token")
            XCTAssertFalse(PushTokenRegistration.needsRetry(
                isConfirmed: false,
                authorizationStatus: status,
                deviceEnabled: false
            ), "The person turned notifications off for this iPhone")
        }
        for status in [UNAuthorizationStatus.notDetermined, .denied] {
            XCTAssertFalse(PushTokenRegistration.needsRetry(
                isConfirmed: false,
                authorizationStatus: status,
                deviceEnabled: true
            ), "The app never asks for permission here")
        }
    }

    // MARK: Fixtures

    private static let isReconnecting: @Sendable (SharedPlanSyncConnectionStatus) -> Bool = {
        if case .reconnecting = $0 { true } else { false }
    }

    /// A coordinator on a hand-moved clock, with one scripted socket per
    /// session. Each socket has its hello ready.
    private struct Fixture {
        let planID = UUID().uuidString.lowercased()
        let document: SharedPlanAutomergeDocument
        let sockets: [ScriptedSharedPlanSyncSocket]
        let sessionIDs: [UUID]
        let connector: ScriptedSharedPlanSyncConnector
        let clock = SharedPlanTestClock()
        let log = SharedPlanSyncStatusLog()
        let coordinator: SharedPlanSyncCoordinator

        init(sessions: Int, failedConnectsFirst: Int = 0) async throws {
            document = try SharedPlanAutomergeDocument(
                fixturePlanID: planID,
                comiketNo: 108,
                replicaID: UUID()
            )
            var sockets: [ScriptedSharedPlanSyncSocket] = []
            var sessionIDs: [UUID] = []
            for _ in 0..<sessions {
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
            connector = ScriptedSharedPlanSyncConnector(
                Array(repeating: .failure(.cannotConnectToHost), count: failedConnectsFirst)
                    + sockets.map { .socket($0) }
            )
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
                sleep: clock.sleep,
                reconnectJitter: { 1 }
            )
        }

        /// Moves the clock over the first two backoff delays, 1 and 2 s.
        func passTwoFailedConnects() async {
            for delay in [SharedPlanSyncIdleSocketTests.firstBackoff, 2 * SharedPlanSyncIdleSocketTests.firstBackoff] {
                await clock.waitForSleeper(nanoseconds: delay)
                await clock.advance(nanoseconds: delay)
            }
        }

        /// Acknowledges the first frame of the session on socket `index`
        /// and returns once the coordinator is synchronized on it.
        func synchronize(session index: Int) async throws {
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
            await log.waitForCount(index + 1) {
                if case .synchronized = $0 { true } else { false }
            }
        }
    }
}
