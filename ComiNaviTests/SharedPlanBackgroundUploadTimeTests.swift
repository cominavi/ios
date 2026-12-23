import UIKit
import XCTest
@testable import ComiNavi

/// The background time that protects an edit made just before the phone is
/// locked. A fake stands in for iOS: it records each task that starts and
/// ends, and the test calls the expiry handler itself.
@MainActor
final class SharedPlanBackgroundUploadTimeTests: XCTestCase {
    func testUnsentEditsGetTimeWhenTheAppGoesToTheBackground() {
        let system = FakeBackgroundTasks()
        let time = SharedPlanBackgroundUploadTime(system: system.system)

        // In the foreground the app needs no background time.
        time.update(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 0)

        time.sceneEnteredBackground(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
        XCTAssertTrue(time.isHoldingTime)

        // More status changes do not start a second task.
        time.update(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
        XCTAssertEqual(system.ended, [])

        // The server acknowledged the edits.
        time.update(hasUnsentEdits: false)
        XCTAssertEqual(system.ended, [system.identifier(1)])
        XCTAssertFalse(time.isHoldingTime)
    }

    func testNoTimeIsTakenWithNothingToSend() {
        let system = FakeBackgroundTasks()
        let time = SharedPlanBackgroundUploadTime(system: system.system)

        time.sceneEnteredBackground(hasUnsentEdits: false)
        XCTAssertEqual(system.begun, 0)
        XCTAssertFalse(time.isHoldingTime)
    }

    /// iOS says that the time is over. The task must end at once, or iOS
    /// ends the app. A status change after that must not ask again.
    func testExpiryEndsTheTaskAndNoNewOneStartsBeforeTheAppIsActive() {
        let system = FakeBackgroundTasks()
        let time = SharedPlanBackgroundUploadTime(system: system.system)
        time.sceneEnteredBackground(hasUnsentEdits: true)

        system.expire()
        XCTAssertEqual(system.ended, [system.identifier(1)])
        XCTAssertFalse(time.isHoldingTime)
        time.update(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)

        // The next stay in the background gets its own time.
        time.sceneBecameActive()
        time.sceneEnteredBackground(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 2)
        XCTAssertEqual(system.ended, [system.identifier(1)])
    }

    func testReturnToTheForegroundEndsTheTask() {
        let system = FakeBackgroundTasks()
        let time = SharedPlanBackgroundUploadTime(system: system.system)
        time.sceneEnteredBackground(hasUnsentEdits: true)

        time.sceneBecameActive()
        XCTAssertEqual(system.ended, [system.identifier(1)])
        // A late expiry of the ended task changes nothing: the next stay
        // in the background gets its own time.
        system.expire()
        XCTAssertEqual(system.ended, [system.identifier(1)])
        time.update(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
        time.sceneEnteredBackground(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 2)
        XCTAssertTrue(time.isHoldingTime)
    }

    /// With no time left iOS calls the handler before the task has an
    /// identifier here. The task must end all the same.
    func testExpiryDuringTheStartEndsTheTask() {
        let system = FakeBackgroundTasks()
        system.expiresAtOnce = true
        let time = SharedPlanBackgroundUploadTime(system: system.system)

        time.sceneEnteredBackground(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
        XCTAssertEqual(system.ended, [system.identifier(1)])
        XCTAssertFalse(time.isHoldingTime)
        time.update(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
    }

    func testNothingEndsWhenIOSGrantsNoTime() {
        let system = FakeBackgroundTasks()
        system.grantsTime = false
        let time = SharedPlanBackgroundUploadTime(system: system.system)

        time.sceneEnteredBackground(hasUnsentEdits: true)
        XCTAssertEqual(system.begun, 1)
        XCTAssertFalse(time.isHoldingTime)
        time.update(hasUnsentEdits: false)
        time.sceneBecameActive()
        XCTAssertEqual(system.ended, [])
    }

    // MARK: The store

    /// The store asks for time only for an edit that a session can still
    /// send, and gives the time back when the session ends.
    func testStoreAsksForTimeOnlyWithAnUnsentEditOnASession() async throws {
        let fixture = try await StoreFixture()
        let store = fixture.store
        await store.startSync(planID: fixture.planID)
        // The session has its hello and waits for the answer to its first
        // frame.
        _ = await fixture.socket.waitForSentFrame(count: 1)

        // Nothing to send: the app goes to the background and back.
        store.sceneEnteredBackground()
        XCTAssertEqual(fixture.system.begun, 0)
        store.sceneLeftBackground()
        await store.sceneBecameActive(secondsInBackground: 1)

        // An edit that is not on the wire yet.
        try await fixture.edit()
        store.sceneEnteredBackground()
        XCTAssertEqual(fixture.system.begun, 1)
        XCTAssertEqual(fixture.system.ended, [])

        // The screen that held the session closes it.
        await store.stopSync(planID: fixture.planID)
        XCTAssertEqual(fixture.system.ended, [fixture.system.identifier(1)])
    }

    /// The circle screen saves its notes when the app is already in the
    /// background.
    func testAnEditSavedInTheBackgroundGetsTime() async throws {
        let fixture = try await StoreFixture()
        await fixture.store.startSync(planID: fixture.planID)
        _ = await fixture.socket.waitForSentFrame(count: 1)

        fixture.store.sceneEnteredBackground()
        XCTAssertEqual(fixture.system.begun, 0)
        try await fixture.edit()
        XCTAssertEqual(fixture.system.begun, 1)
        XCTAssertEqual(fixture.system.ended, [])
        await fixture.store.stopSync(planID: fixture.planID)
    }

    /// The check of the sessions waits for other work first, so it can come
    /// after the member locked the phone again.
    func testALateReturnCheckDoesNotEndTheTimeOfTheNextStay() async throws {
        let fixture = try await StoreFixture()
        await fixture.store.startSync(planID: fixture.planID)
        _ = await fixture.socket.waitForSentFrame(count: 1)
        try await fixture.edit()

        fixture.store.sceneLeftBackground()
        fixture.store.sceneEnteredBackground()
        await fixture.store.sceneBecameActive(secondsInBackground: 1)
        XCTAssertEqual(fixture.system.begun, 1)
        XCTAssertEqual(fixture.system.ended, [])
        await fixture.store.stopSync(planID: fixture.planID)
    }

    /// On the Map tab only the event-day hold keeps the session, and it ends
    /// with the change to the background.
    func testAHoldThatEndsInTheBackgroundKeepsTheSessionUntilTheTimeIsOver() async throws {
        let fixture = try await StoreFixture()
        let hold = Task { await fixture.store.holdSync(planID: fixture.planID) }
        _ = await fixture.socket.waitForSentFrame(count: 1)
        try await fixture.edit()

        fixture.store.sceneEnteredBackground()
        hold.cancel()
        await hold.value
        let closesDuringTheTime = await fixture.socket.closeCount
        XCTAssertEqual(closesDuringTheTime, 0)
        XCTAssertNotEqual(fixture.store.syncStatuses[fixture.planID], .idle)
        XCTAssertEqual(fixture.system.ended, [])

        fixture.system.expire()
        XCTAssertEqual(fixture.system.ended, [fixture.system.identifier(1)])
        await fixture.socket.waitForClose(count: 1)
    }

    /// The hold comes back with the app. It takes over the session that is
    /// still there.
    func testAHoldThatReturnsTakesOverTheKeptSession() async throws {
        let fixture = try await StoreFixture()
        let first = Task { await fixture.store.holdSync(planID: fixture.planID) }
        _ = await fixture.socket.waitForSentFrame(count: 1)
        try await fixture.edit()
        fixture.store.sceneEnteredBackground()
        first.cancel()
        await first.value

        // Both start in this turn of the main actor, the hold first.
        let second = Task { await fixture.store.holdSync(planID: fixture.planID) }
        await Task.yield()
        fixture.store.sceneLeftBackground()
        XCTAssertEqual(fixture.system.ended, [fixture.system.identifier(1)])
        for _ in 0..<20 { await Task.yield() }
        let closes = await fixture.socket.closeCount
        XCTAssertEqual(closes, 0)

        second.cancel()
        await second.value
        await fixture.socket.waitForClose(count: 1)
    }

    /// A hold that ends in the foreground, or with nothing to send, stops the
    /// session at once.
    func testAHoldThatEndsWithNothingToSendStopsTheSession() async throws {
        let fixture = try await StoreFixture()
        let hold = Task { await fixture.store.holdSync(planID: fixture.planID) }
        _ = await fixture.socket.waitForSentFrame(count: 1)
        fixture.store.sceneEnteredBackground()
        hold.cancel()
        await hold.value
        XCTAssertEqual(fixture.store.syncStatuses[fixture.planID], .idle)
        XCTAssertEqual(fixture.system.begun, 0)
    }

    /// A store with one plan, one scripted session and a fake iOS.
    @MainActor
    private struct StoreFixture {
        let planID = UUID().uuidString.lowercased()
        let store: SharedPlanStore
        let socket = ScriptedSharedPlanSyncSocket()
        let system = FakeBackgroundTasks()

        init() async throws {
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
            await socket.enqueue(try JSONEncoder().encode(
                SharedPlanSyncHello.test(planID: planID, sessionID: UUID())
            ))
            store = SharedPlanStore(
                persistence: persistence,
                syncRequestAuthorizer: StaticSharedPlanSyncAuthorizer(),
                syncConnector: ScriptedSharedPlanSyncConnector([.socket(socket)]),
                backgroundUploadTime: SharedPlanBackgroundUploadTime(system: system.system),
                actorUserID: { "user-1" }
            )
            await store.load()
        }

        func edit() async throws {
            let added = try await store.addCircle(
                try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 7_201)),
                to: planID
            )
            XCTAssertTrue(added)
        }
    }
}

/// Stands in for the background tasks of `UIApplication`.
@MainActor
private final class FakeBackgroundTasks {
    var grantsTime = true
    var expiresAtOnce = false
    private(set) var begun = 0
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private var expiryHandlers: [@MainActor @Sendable () -> Void] = []

    var system: SharedPlanBackgroundUploadTime.System {
        SharedPlanBackgroundUploadTime.System(
            begin: { [self] expired in
                begun += 1
                expiryHandlers.append(expired)
                if expiresAtOnce { expired() }
                return grantsTime ? identifier(begun) : nil
            },
            end: { [self] in ended.append($0) }
        )
    }

    func identifier(_ number: Int) -> UIBackgroundTaskIdentifier {
        UIBackgroundTaskIdentifier(rawValue: number)
    }

    /// iOS calls the expiry handler of the last task.
    func expire() {
        expiryHandlers.last?()
    }
}
