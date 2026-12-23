import Foundation
import XCTest
@testable import ComiNavi

/// Shared doubles for the sync coordinator tests. The scripted socket and
/// the static authorizer are in `SharedPlanSyncTransportTests.swift`.

/// Suspends a caller until a test opens it. A test also waits here for the
/// first caller, so it never guesses when the code under test arrived.
actor SharedPlanTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivalCount = 0

    /// Called by the code under test. Returns once the gate is open.
    func pass() async {
        arrivalCount += 1
        let arrived = arrivalWaiters
        arrivalWaiters.removeAll()
        arrived.forEach { $0.resume() }
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Returns once a caller is waiting in `pass`, or has passed.
    func waitForArrival() async {
        guard arrivalCount == 0 else { return }
        await withCheckedContinuation { arrivalWaiters.append($0) }
    }

    func open() {
        isOpen = true
        let waiting = waiters
        waiters.removeAll()
        waiting.forEach { $0.resume() }
    }
}

/// Gives each connect the next scripted result, and fails when the script
/// ends. Counts every attempt, also the failed ones.
actor ScriptedSharedPlanSyncConnector: SharedPlanSyncConnecting {
    enum Step {
        case socket(ScriptedSharedPlanSyncSocket)
        case failure(URLError.Code)
        /// A connect with no answer. It ignores cancellation, waits at the
        /// gate, and then returns the socket.
        case hung(SharedPlanTestGate, then: ScriptedSharedPlanSyncSocket)
    }

    private var steps: [Step]
    private(set) var attemptCount = 0
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    init(_ steps: [Step]) {
        self.steps = steps
    }

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        attemptCount += 1
        let ready = waiters.filter { attemptCount >= $0.0 }
        waiters.removeAll { attemptCount >= $0.0 }
        ready.forEach { $0.1.resume() }
        guard !steps.isEmpty else { throw URLError(.cannotConnectToHost) }
        switch steps.removeFirst() {
        case .socket(let socket):
            return socket
        case .failure(let code):
            throw URLError(code)
        case .hung(let gate, let socket):
            await gate.pass()
            return socket
        }
    }

    func waitForAttempt(count: Int) async {
        if attemptCount >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}

/// A clock that a test moves by hand. Pass `sleep` to the coordinator: a
/// sleep ends only when the test moves the clock past it, or when its task
/// is cancelled.
actor SharedPlanTestClock {
    private struct Sleeper {
        let id: UInt64
        let duration: UInt64
        let deadline: UInt64
        let continuation: CheckedContinuation<Void, any Error>
    }

    private var now: UInt64 = 0
    private var nextID: UInt64 = 0
    private var sleepers: [Sleeper] = []
    private var sleeperWaiters: [(
        @Sendable (UInt64) -> Bool,
        CheckedContinuation<UInt64, Never>
    )] = []
    /// Every duration that was asked for, in order.
    private(set) var requestedDurations: [UInt64] = []

    nonisolated var sleep: SharedPlanSyncSleep {
        { [self] nanoseconds in try await self.sleep(nanoseconds: nanoseconds) }
    }

    private func sleep(nanoseconds: UInt64) async throws {
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                requestedDurations.append(nanoseconds)
                sleepers.append(Sleeper(
                    id: id,
                    duration: nanoseconds,
                    deadline: now &+ nanoseconds,
                    continuation: continuation
                ))
                let ready = sleeperWaiters.filter { $0.0(nanoseconds) }
                sleeperWaiters.removeAll { $0.0(nanoseconds) }
                ready.forEach { $0.1.resume(returning: nanoseconds) }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UInt64) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    /// The durations of the sleeps that have not ended.
    var pendingDurations: [UInt64] { sleepers.map(\.duration) }

    /// Returns once a sleep of exactly this duration is waiting.
    func waitForSleeper(nanoseconds: UInt64) async {
        _ = await waitForSleeper { $0 == nanoseconds }
    }

    /// How many sleeps of exactly this duration have begun.
    func requestCount(nanoseconds: UInt64) -> Int {
        requestedDurations.filter { $0 == nanoseconds }.count
    }

    /// Returns once `count` sleeps of exactly this duration have begun. An
    /// ended sleep can stay in the list for a moment, so this is the way to
    /// wait for the next one of the same duration.
    func waitForRequest(nanoseconds: UInt64, count: Int) async {
        while requestCount(nanoseconds: nanoseconds) < count {
            _ = await withCheckedContinuation { continuation in
                sleeperWaiters.append(({ $0 == nanoseconds }, continuation))
            }
        }
    }

    /// Returns the duration of a waiting sleep that matches, once there is
    /// one.
    func waitForSleeper(
        where matches: @escaping @Sendable (UInt64) -> Bool
    ) async -> UInt64 {
        if let waiting = sleepers.first(where: { matches($0.duration) }) {
            return waiting.duration
        }
        return await withCheckedContinuation { sleeperWaiters.append((matches, $0)) }
    }

    /// Moves the clock and ends every sleep that is due.
    func advance(nanoseconds: UInt64) {
        now &+= nanoseconds
        let due = sleepers.filter { $0.deadline <= now }
        sleepers.removeAll { $0.deadline <= now }
        due.forEach { $0.continuation.resume() }
    }
}

/// Records every status the coordinator publishes.
actor SharedPlanSyncStatusLog {
    private(set) var statuses: [SharedPlanSyncConnectionStatus] = []
    private var waiters: [(
        @Sendable (SharedPlanSyncConnectionStatus) -> Bool,
        CheckedContinuation<Void, Never>
    )] = []

    func record(_ status: SharedPlanSyncConnectionStatus) {
        statuses.append(status)
        let ready = waiters.filter { $0.0(status) }
        waiters.removeAll { $0.0(status) }
        ready.forEach { $0.1.resume() }
    }

    /// Returns once a status that matches has been published.
    func waitFor(
        _ matches: @escaping @Sendable (SharedPlanSyncConnectionStatus) -> Bool
    ) async {
        if statuses.contains(where: matches) { return }
        await withCheckedContinuation { waiters.append((matches, $0)) }
    }

    /// The first status that matches among those published after the
    /// first `count`, once there is one.
    func firstStatus(
        after count: Int,
        where matches: @escaping @Sendable (SharedPlanSyncConnectionStatus) -> Bool
    ) async -> SharedPlanSyncConnectionStatus {
        while true {
            if let found = statuses.dropFirst(count).first(where: matches) { return found }
            await withCheckedContinuation { waiters.append((matches, $0)) }
        }
    }

    /// Returns once `count` published statuses match.
    func waitForCount(
        _ count: Int,
        _ matches: @escaping @Sendable (SharedPlanSyncConnectionStatus) -> Bool
    ) async {
        while statuses.filter(matches).count < count {
            await withCheckedContinuation { waiters.append((matches, $0)) }
        }
    }

    /// The statuses that say the server does not allow edits. The store
    /// saves such a status as the loss of the offline edit authority.
    var statusesWithMutationsDisabled: [SharedPlanSyncConnectionStatus] {
        statuses.filter {
            switch $0 {
            case .connected(false, _), .synchronized(false, _): true
            default: false
            }
        }
    }
}

/// An in-memory persistence that a test can suspend or fail at one call.
actor GatedSharedPlanPersistence: SharedPlanPersisting {
    private let base = InMemorySharedPlanPersistence()
    private var saveMutationGate: SharedPlanTestGate?
    private var reconciliationFailures = 0
    private(set) var saveMutationCount = 0

    /// The next `saveMutation` waits at `gate` before it saves.
    func suspendNextSaveMutation(at gate: SharedPlanTestGate) {
        saveMutationGate = gate
    }

    func failNextReconciliations(_ count: Int) {
        reconciliationFailures = count
    }

    func replicaID() async throws -> UUID { try await base.replicaID() }
    func loadPlans() async throws -> [SharedPlan] { try await base.loadPlans() }
    func loadRESTWrites() async throws -> [SharedPlanRESTWrite] {
        try await base.loadRESTWrites()
    }
    func loadDocument(planID: String) async throws -> SharedPlanDocumentSnapshot? {
        try await base.loadDocument(planID: planID)
    }
    func loadOrphanedDocuments(
        excludingPlanIDs: Set<String>
    ) async throws -> [SharedPlanDocumentSnapshot] {
        try await base.loadOrphanedDocuments(excludingPlanIDs: excludingPlanIDs)
    }
    func loadArchivedRecoveryDocuments() async throws -> [ArchivedSharedPlanRecovery] {
        try await base.loadArchivedRecoveryDocuments()
    }
    func loadNotifications() async throws -> [SharedPlanNotificationItem] {
        try await base.loadNotifications()
    }
    func loadNotificationReadIntents() async throws -> [String] {
        try await base.loadNotificationReadIntents()
    }
    func loadMemoDrafts(planID: String) async throws -> [SharedPlanMemoDraft] {
        try await base.loadMemoDrafts(planID: planID)
    }
    func loadMemberLists() async throws -> [String: [SharedPlanMember]] {
        try await base.loadMemberLists()
    }
    func saveMemberList(_ members: [SharedPlanMember], planID: String) async throws {
        try await base.saveMemberList(members, planID: planID)
    }
    func saveRESTWrite(_ write: SharedPlanRESTWrite) async throws {
        try await base.saveRESTWrite(write)
    }
    func saveNotifications(_ notifications: [SharedPlanNotificationItem]) async throws {
        try await base.saveNotifications(notifications)
    }
    func saveNotificationReadIntent(eventID: String, createdAt: Date) async throws {
        try await base.saveNotificationReadIntent(eventID: eventID, createdAt: createdAt)
    }
    func acknowledgeNotificationRead(
        _ receipt: SharedPlanNotificationReadReceipt
    ) async throws {
        try await base.acknowledgeNotificationRead(receipt)
    }
    func removeNotificationReadIntent(eventID: String) async throws {
        try await base.removeNotificationReadIntent(eventID: eventID)
    }
    func saveBootstrappedPlan(
        _ plan: SharedPlan,
        document: SharedPlanDocumentSnapshot,
        removingWriteID: UUID?
    ) async throws {
        try await base.saveBootstrappedPlan(
            plan,
            document: document,
            removingWriteID: removingWriteID
        )
    }
    func saveDiscardedContentRebootstrap(
        _ plan: SharedPlan,
        document: SharedPlanDocumentSnapshot,
        discardingMemoDraftReplicaID: UUID
    ) async throws {
        try await base.saveDiscardedContentRebootstrap(
            plan,
            document: document,
            discardingMemoDraftReplicaID: discardingMemoDraftReplicaID
        )
    }
    func savePlan(_ plan: SharedPlan, write: SharedPlanRESTWrite?) async throws {
        try await base.savePlan(plan, write: write)
    }
    func saveMutation(
        plan: SharedPlan,
        document: SharedPlanDocumentSnapshot
    ) async throws {
        saveMutationCount += 1
        if let gate = saveMutationGate {
            saveMutationGate = nil
            await gate.pass()
        }
        try await base.saveMutation(plan: plan, document: document)
    }
    func saveMemoDraft(_ draft: SharedPlanMemoDraft) async throws {
        try await base.saveMemoDraft(draft)
    }
    func saveMemoMutation(
        plan: SharedPlan,
        document: SharedPlanDocumentSnapshot,
        acknowledging draft: SharedPlanMemoDraft
    ) async throws {
        try await base.saveMemoMutation(
            plan: plan,
            document: document,
            acknowledging: draft
        )
    }
    func saveRecoveryDocument(_ document: SharedPlanDocumentSnapshot) async throws {
        try await base.saveRecoveryDocument(document)
    }
    func replaceReinstatedPlan(
        _ plan: SharedPlan,
        document: SharedPlanDocumentSnapshot,
        retaining recovery: ArchivedSharedPlanRecovery
    ) async throws {
        try await base.replaceReinstatedPlan(
            plan,
            document: document,
            retaining: recovery
        )
    }
    func reconcileCachedPlans(
        _ plans: [SharedPlan],
        quarantinedWrites: [SharedPlanRESTWrite],
        recoveryDocuments: [SharedPlanDocumentSnapshot]
    ) async throws {
        if reconciliationFailures > 0 {
            reconciliationFailures -= 1
            throw SharedPlanError.persistenceFailed
        }
        try await base.reconcileCachedPlans(
            plans,
            quarantinedWrites: quarantinedWrites,
            recoveryDocuments: recoveryDocuments
        )
    }
    func saveQuarantinedRESTWrites(
        _ writes: [SharedPlanRESTWrite],
        currentPlan: SharedPlan?
    ) async throws {
        try await base.saveQuarantinedRESTWrites(writes, currentPlan: currentPlan)
    }
    func replaceQuarantinedRESTWrites(
        removing writeIDs: Set<UUID>,
        with pendingWrites: [SharedPlanRESTWrite],
        plan: SharedPlan
    ) async throws {
        try await base.replaceQuarantinedRESTWrites(
            removing: writeIDs,
            with: pendingWrites,
            plan: plan
        )
    }
    func saveAcknowledgedPlan(
        _ plan: SharedPlan,
        removingWriteID: UUID,
        rebasedWrites: [SharedPlanRESTWrite]
    ) async throws {
        try await base.saveAcknowledgedPlan(
            plan,
            removingWriteID: removingWriteID,
            rebasedWrites: rebasedWrites
        )
    }
    func removeRESTWrite(id: UUID) async throws {
        try await base.removeRESTWrite(id: id)
    }
    func removePlan(id: String) async throws {
        try await base.removePlan(id: id)
    }
    func removeArchivedRecoveryDocument(id: UUID) async throws {
        try await base.removeArchivedRecoveryDocument(id: id)
    }
    func removeAll() async throws {
        try await base.removeAll()
    }
}

extension SharedPlanSyncHello {
    static func test(
        planID: String,
        sessionID: UUID,
        mutationsEnabled: Bool = true
    ) -> SharedPlanSyncHello {
        SharedPlanSyncHello(
            v: 1,
            type: "hello",
            planID: planID,
            sessionID: sessionID,
            nextClientSeq: 1,
            nextServerSeq: 1,
            mutationsEnabled: mutationsEnabled
        )
    }
}
