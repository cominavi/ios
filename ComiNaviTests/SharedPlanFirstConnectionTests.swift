#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// A plan on a device that has never connected to it (someone who joined in
/// the queue on a bad network). The reconnect loop goes back to "connecting"
/// before every attempt, so the board must not wait for the connection again
/// on each one (design §5.2.7), and a session that is connecting for the
/// first time is not "Offline" yet (§8.2).
@MainActor
final class SharedPlanFirstConnectionTests: XCTestCase {
    private let planD = ScenarioSeed.planD.id

    func testTheBoardStaysThroughEveryAttemptAfterTheFirstFailed() async throws {
        let connector = HeldFailingConnector()
        let store = try await storeWithJustJoinedPlan(connector: connector)

        await store.startSync(planID: planD)
        try await waitUntil("the first attempt") { await connector.attempts == 1 }
        XCTAssertEqual(store.syncStatuses[planD], .connecting)

        let model = makeModel(store)
        XCTAssertNil(model.board, "The board waits for the first attempt")
        XCTAssertFalse(model.isOffline, "Connecting for the first time is not offline")
        await model.load()

        await connector.failAttempt()
        try await waitUntil("the second attempt") { await connector.attempts == 2 }

        XCTAssertEqual(store.syncStatuses[planD], .connecting)
        XCTAssertNotNil(model.board, "The board stays while the session tries again")
        XCTAssertFalse(model.isWaitingForMembers)
        XCTAssertTrue(model.isOffline, "A session that already failed is offline while it tries again")
        XCTAssertEqual(
            model.subtitle,
            String(localized: "Connect once to start editing", table: "SharedPlans"),
            "Why editing is off still comes before Offline"
        )

        await store.stopSync(planID: planD)
        await connector.failAttempt()
    }

    func testTheBoardDoesNotGoBackToTheSkeletonWhenTheSessionConnectsAtLast() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = try await storeWithJustJoinedPlan(
            connector: FailsFirstConnector(server: server),
            server: server
        )
        let model = makeModel(store)
        await model.load()

        await store.startSync(planID: planD)
        try await waitUntil("the board, after the first attempt failed") { model.board != nil }
        let watch = BoardWatch(model)
        try await waitUntil("the first sync") {
            if case .synchronized = store.syncStatuses[self.planD] { true } else { false }
        }

        XCTAssertFalse(watch.sawSkeleton, "A board that has shown stays")
        XCTAssertNotNil(model.board)
        XCTAssertFalse(model.isOffline)
        XCTAssertTrue(store.permitsContentMutations(planID: planD))
        await store.stopSync(planID: planD)
    }

    /// Before a session exists there is no attempt to time: it starts only
    /// after the plan list request, which can take a request timeout.
    func testTheBoardStopsWaitingWhenNoSessionStarts() async throws {
        let store = try await storeWithJustJoinedPlan(connector: HeldFailingConnector())
        XCTAssertNil(store.syncStatuses[planD])

        let patient = makeModel(store)
        await patient.load()
        let impatient = makeModel(store, patience: .milliseconds(10))

        try await waitUntil("the board, with no session") { impatient.board != nil }
        XCTAssertFalse(impatient.isOffline, "No attempt was made, so nothing says Offline")
        XCTAssertNil(patient.board)
    }

    /// The end of one wait is not the end of every wait: a copy rebuilt
    /// after the first sync waits for its own.
    func testAFinishedFirstSyncEndsTheExceptionForLaterWaits() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = try await storeWithJustJoinedPlan(
            connector: FailsFirstConnector(server: server),
            server: server
        )
        let model = makeModel(store)
        await model.load()
        await store.startSync(planID: planD)
        try await waitUntil("the first attempt to fail") { model.hasStoppedWaitingForFirstSync }
        XCTAssertNotNil(model.board)

        try await waitUntil("the first sync") { model.isSynchronized && !model.isMissingFirstSync }
        try await waitUntil("the exception to end") { !model.hasStoppedWaitingForFirstSync }
        XCTAssertNotNil(model.board)
        await store.stopSync(planID: planD)
    }

    func testTheFirstSyncCompletesTheNoticesAndKeepsCantEditInPlace() {
        var shown = SharedPlanPlanNotices(notices: [.cantEdit])
        shown.complete(with: SharedPlanPlanNotices(
            notices: [.decide, .owes],
            showsYourWants: true,
            showsLatestActivity: true
        ))
        XCTAssertEqual(shown.notices, [.decide, .cantEdit, .owes])
        XCTAssertTrue(shown.showsYourWants)
        XCTAssertTrue(shown.showsLatestActivity)
    }

    // MARK: Support

    private func storeWithJustJoinedPlan(
        connector: any SharedPlanSyncConnecting,
        server: ScenarioSharedPlanServer = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
    ) async throws -> SharedPlanStore {
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: connector,
            actorUserID: { ScenarioCast.mika.userID }
        )
        await store.refresh()
        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        await store.drainRESTOutbox()
        XCTAssertTrue(store.plans.contains { $0.id == self.planD })
        XCTAssertFalse(store.permitsContentMutations(planID: planD), "This device has never connected")
        return store
    }

    private func makeModel(
        _ store: SharedPlanStore,
        patience: Duration = .seconds(3_600)
    ) -> SharedPlanPlanModel {
        SharedPlanPlanModel(
            store: store,
            planID: planD,
            me: ScenarioCast.mika.userID,
            directory: SharedPlanCatalogDirectory(),
            catalogDataSource: nil,
            connectionPatience: patience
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
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(description)")
        throw CancellationError()
    }
}

/// Notes whether the model's board went away, at every change the board
/// reads.
@MainActor
private final class BoardWatch {
    private(set) var sawSkeleton = false
    private let model: SharedPlanPlanModel

    init(_ model: SharedPlanPlanModel) {
        self.model = model
        look()
    }

    private func look() {
        let hasBoard = withObservationTracking {
            model.board != nil
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.look() }
        }
        if !hasBoard { sawSkeleton = true }
    }
}

/// A connection that fails once and then reaches the scenario's service.
private actor FailsFirstConnector: SharedPlanSyncConnecting {
    private let server: ScenarioSharedPlanServer
    private var attempts = 0

    init(server: ScenarioSharedPlanServer) {
        self.server = server
    }

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        attempts += 1
        if attempts == 1 { throw URLError(.notConnectedToInternet) }
        return try await server.connect(request: request)
    }
}

/// A connection that never opens. Each attempt waits until the test fails
/// it, so the test can look at the plan while an attempt is under way.
actor HeldFailingConnector: SharedPlanSyncConnecting {
    private(set) var attempts = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        attempts += 1
        await withCheckedContinuation { held.append($0) }
        throw URLError(.notConnectedToInternet)
    }

    /// Fails the oldest attempt that is still waiting, if there is one.
    func failAttempt() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }
}
#endif
