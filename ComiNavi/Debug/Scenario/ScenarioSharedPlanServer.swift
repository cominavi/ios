#if DEBUG
import Foundation

/// How the scenario's service answers Join, after the sheet has shown the
/// plan (`-cominavi-scenario-join`). The refusals are the backend's own
/// codes, statuses and English messages (`shared-plans.ts`).
enum ScenarioJoinAnswer: String, CaseIterable, Sendable {
    case accepts
    /// The plan has 50 people.
    case full
    /// The owner removed Mika from the plan.
    case removed
    /// The link was stopped after the sheet checked it.
    case stopped
    /// The request never reaches the service.
    case offline

    var refusal: (any Error)? {
        switch self {
        case .accepts:
            return nil
        case .full:
            return CominaviServiceError.server(
                code: "member_limit",
                message: "A Shared Plan can have at most 50 active members.",
                status: 409
            )
        case .removed:
            return CominaviServiceError.server(
                code: "plan_membership_revoked",
                message: "Only the plan owner can reinstate this removed member.",
                status: 403
            )
        case .stopped:
            return CominaviServiceError.server(
                code: "invitation_unavailable",
                message: "This invitation is invalid or no longer available.",
                status: 404
            )
        case .offline:
            return URLError(.notConnectedToInternet)
        }
    }
}

/// An in-process stand-in for the ComiNavi Shared Plan service: the REST
/// surface, the sync bootstrap, and the WebSocket sync protocol with the
/// exact hello, ack-then-sync, sequence and refusal rules of the real
/// backend.
///
/// Each plan has a server Automerge replica. Every friend edits through a
/// replica of their own with the real document mutators, so the app receives
/// real CRDT changes, including real conflicts, through its real sync path.
actor ScenarioSharedPlanServer: SharedPlanRemoteServicing,
    SharedPlanSyncRequestAuthorizing, SharedPlanSyncConnecting
{
    static let membershipGeneration: Int64 = 1

    private struct PlanState {
        let seed: ScenarioPlanSeed?
        var plan: SharedPlan
        var ownerID: String
        var members: [SharedPlanMember]
        let document: SharedPlanAutomergeDocument
        var replicas: [String: SharedPlanAutomergeDocument] = [:]
        var invitations: [SharedPlanInvitation] = []
    }

    private struct Connection {
        let planID: String
        let sessionID: UUID
        let socket: ScenarioSyncSocket
        var nextClientSeq: UInt64 = 1
        var nextServerSeq: UInt64 = 1
        /// The acknowledged frames by frame ID, so that an exact retry gets
        /// its acknowledgement again, as from the backend's frame receipts.
        var receipts: [UUID: FrameReceipt] = [:]
    }

    private struct FrameReceipt {
        let seq: UInt64
        let payload: String
        let acknowledgement: Data
    }

    /// A frame the real backend refuses. It answers every refusal with an
    /// error frame that is never retryable, then closes the socket.
    private struct SyncRefusal: Error {
        /// The backend's code: `invalid_sync_frame`,
        /// `sync_sequence_violation`, `frame_receipt_violation`, or
        /// `invalid_plan_operation`.
        let code: String
        /// Why, for the scenario log. The app gets the backend's message.
        let reason: String
        /// The support code an `invalid_plan_operation` carries.
        var supportCode: String?
    }

    /// What the backend sends with each refusal code above
    /// (`syncErrorMessage` in the server's `sync-protocol.ts`).
    private static let refusalMessage = "The sync session ended safely. Reopen the plan to try again."

    /// One edit that reached the server document, for the notification inbox.
    private struct AppliedOperation {
        let planID: String
        let operationID: UUID
        let actor: ScenarioMember
        let heads: [String]
    }

    private let scenario: AppScenario.Name
    private let launchDate: Date
    nonisolated let restLatency: Duration
    static let defaultRESTLatency = Duration.milliseconds(120)
    /// Every REST request fails as if the iPhone were offline.
    private let isOffline: Bool
    /// How the service answers Join.
    private var joinAnswer: ScenarioJoinAnswer
    /// Plans the plan list leaves out, as after their owner removed Mika.
    /// What the Inbox has about them stays.
    private var leftPlanIDs: Set<String>
    /// How many of the next plan list requests lose their connection.
    private var failingPlanListFetches = 0
    private let me = ScenarioCast.mika
    private var plans: [String: PlanState] = [:]
    private var notifications: [SharedPlanNotificationItem] = []
    private var connections: [UUID: Connection] = [:]
    /// Every sync session the app opened, for tests that check edits travel
    /// on the open socket instead of a new one.
    private(set) var openedSessionCount = 0
    /// `summer-run-unsent` refuses one frame, then syncs normally.
    private var hasRejectedFirstSyncFrame = false
    private var mutationResults: [UUID: SharedPlanMutationResult] = [:]
    private var createdInvitations: [UUID: SharedPlanCreatedInvitation] = [:]
    private var invitationPlans: [String: String] = [:]
    private var seeding: Task<Void, Error>?
    private var queueTail: Task<Void, Never>?
    private let requestStarted: @Sendable (String) -> Void

    /// - Parameter requestStarted: Called with a REST request's name, such
    ///   as `fetchPlans()`, when it starts its network wait. A test waits
    ///   for it to cancel a request in flight.
    init(
        scenario: AppScenario.Name,
        now: Date = Date(),
        restLatency: Duration = ScenarioSharedPlanServer.defaultRESTLatency,
        isOffline: Bool = false,
        joinAnswer: ScenarioJoinAnswer = .accepts,
        leftPlanIDs: Set<String> = [],
        requestStarted: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.scenario = scenario
        launchDate = now
        self.restLatency = restLatency
        self.isOffline = isOffline
        self.joinAnswer = joinAnswer
        self.leftPlanIDs = leftPlanIDs
        self.requestStarted = requestStarted
    }

    // MARK: - Plans

    func fetchPlans() async throws -> [SharedPlan] {
        try await prepareRequest()
        if failingPlanListFetches > 0 {
            failingPlanListFetches -= 1
            throw URLError(.networkConnectionLost)
        }
        return try await serialized { await self.visiblePlans() }
    }

    func fetchSyncBootstrap(planID: String) async throws -> SharedPlanSyncBootstrap {
        try await prepareRequest()
        return try await serialized { try await self.bootstrap(planID: planID) }
    }

    func createPlan(
        requestID: UUID,
        name: String,
        comiketNo: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try await serialized {
            try await self.insertCreatedPlan(requestID: requestID, name: name, comiketNo: comiketNo)
        }
    }

    func renamePlan(
        id: String,
        requestID: UUID,
        baseRevision: Int,
        name: String
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(id: id, requestID: requestID, baseRevision: baseRevision) {
            $0.plan.name = name
        }
    }

    func archivePlan(
        id: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(id: id, requestID: requestID, baseRevision: baseRevision) {
            $0.plan.lifecycle = .archived
        }
    }

    func reopenPlan(
        id: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(id: id, requestID: requestID, baseRevision: baseRevision) {
            $0.plan.lifecycle = .active
        }
    }

    // MARK: - Invitations and members

    func previewInvitation(token: String) async throws -> SharedPlanInvitationPreview {
        try await prepareRequest()
        guard let planID = invitationPlans[token], let state = plans[planID] else {
            throw SharedPlanError.invalidInvite
        }
        return SharedPlanInvitationPreview(
            planID: planID,
            planName: state.plan.name,
            comiketNo: state.plan.comiketNo,
            expiresAt: launchDate.addingTimeInterval(3 * 24 * 60 * 60)
        )
    }

    func acceptInvitation(
        token: String,
        requestID: UUID
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        if let replayed = mutationResults[requestID] { return replayed }
        if let refusal = joinAnswer.refusal { throw refusal }
        guard let planID = invitationPlans[token], var state = plans[planID] else {
            throw ScenarioJoinAnswer.stopped.refusal!
        }
        if !isActiveMember(me, of: state) {
            state.members.append(member(me, role: .editor, joinedAt: Date()))
            state.plan.revision += 1
            state.plan.updatedAt = Date()
        }
        plans[planID] = state
        let result = SharedPlanMutationResult(
            plan: state.plan,
            receipt: SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: state.plan.revision,
                resultStatus: .active
            )
        )
        mutationResults[requestID] = result
        return result
    }

    /// Changes how the service answers the next Join, as when the plan
    /// fills up or the connection returns after the sheet opened.
    func setJoinAnswer(_ answer: ScenarioJoinAnswer) {
        joinAnswer = answer
    }

    /// The next plan list requests lose their connection.
    func failNextPlanListFetches(_ count: Int) {
        failingPlanListFetches = count
    }

    /// Changes which plans the plan list leaves out, as when the owner
    /// removes Mika from a plan and adds her back.
    func setLeftPlanIDs(_ planIDs: Set<String>) {
        leftPlanIDs = planIDs
    }

    func fetchMembers(
        planID: String,
        limit: Int,
        cursor: String?
    ) async throws -> SharedPlanMemberPage {
        try await prepareRequest()
        guard let state = plans[planID], isActiveMember(me, of: state) else {
            throw SharedPlanError.planNotFound
        }
        return SharedPlanMemberPage(items: state.members, nextCursor: nil)
    }

    func revokeMember(
        planID: String,
        userID: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(id: planID, requestID: requestID, baseRevision: baseRevision) { state in
            state.members = state.members.map { member in
                guard member.userID == userID else { return member }
                return SharedPlanMember(
                    userID: member.userID,
                    displayName: member.displayName,
                    avatarURL: member.avatarURL,
                    role: member.role,
                    membershipStatus: .removed,
                    joinedAt: member.joinedAt,
                    removedAt: Date()
                )
            }
        }
    }

    func reinstateMember(
        planID: String,
        userID: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(id: planID, requestID: requestID, baseRevision: baseRevision) { state in
            state.members = state.members.map { member in
                guard member.userID == userID else { return member }
                return SharedPlanMember(
                    userID: member.userID,
                    displayName: member.displayName,
                    avatarURL: member.avatarURL,
                    role: member.role,
                    membershipStatus: .active,
                    joinedAt: member.joinedAt,
                    removedAt: nil
                )
            }
        }
    }

    func fetchInvitations(
        planID: String,
        limit: Int,
        cursor: String?
    ) async throws -> SharedPlanInvitationPage {
        try await prepareRequest()
        guard let state = plans[planID], isActiveMember(me, of: state) else {
            throw SharedPlanError.planNotFound
        }
        return SharedPlanInvitationPage(items: state.invitations, nextCursor: nil)
    }

    func createInvitation(
        planID: String,
        requestID: UUID,
        baseRevision: Int,
        expiresAt: Date
    ) async throws -> SharedPlanCreatedInvitation {
        try await prepareRequest()
        if let replayed = createdInvitations[requestID] { return replayed }
        let token = Self.invitationToken(requestID: requestID)
        let invitationID = ScenarioID.lowercaseUUID("invitation:\(requestID.uuidString)")
        let result = try mutatePlan(
            id: planID,
            requestID: requestID,
            baseRevision: baseRevision,
            ownerOnly: false
        ) { state in
            state.invitations.insert(
                SharedPlanInvitation(
                    invitationID: invitationID,
                    createdByUserID: self.me.userID,
                    currentUserCanRevoke: true,
                    expiresAt: expiresAt,
                    revokedAt: nil,
                    createdAt: Date()
                ),
                at: 0
            )
        }
        invitationPlans[token] = planID
        let created = SharedPlanCreatedInvitation(
            requestID: requestID,
            planID: planID,
            invitationID: invitationID,
            token: token,
            expiresAt: expiresAt,
            canonicalURL: SharedPlanInvitationLink.canonicalURL(token: token)!,
            fallbackURL: SharedPlanInvitationLink.fallbackURL(token: token)!,
            receipt: result.receipt
        )
        createdInvitations[requestID] = created
        return created
    }

    func revokeInvitation(
        planID: String,
        invitationID: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        try await prepareRequest()
        return try mutatePlan(
            id: planID,
            requestID: requestID,
            baseRevision: baseRevision,
            ownerOnly: false
        ) { state in
            state.invitations = state.invitations.map { invitation in
                guard invitation.invitationID == invitationID else { return invitation }
                return SharedPlanInvitation(
                    invitationID: invitation.invitationID,
                    createdByUserID: invitation.createdByUserID,
                    currentUserCanRevoke: invitation.currentUserCanRevoke,
                    expiresAt: invitation.expiresAt,
                    revokedAt: Date(),
                    createdAt: invitation.createdAt
                )
            }
        }
    }

    // MARK: - Notifications

    func fetchNotifications(
        limit: Int,
        cursor: String?
    ) async throws -> SharedPlanNotificationPage {
        try await prepareRequest()
        let sorted = notifications.sorted { $0.createdAt > $1.createdAt }
        let start = cursor.flatMap(Int.init) ?? 0
        let end = min(start + max(limit, 1), sorted.count)
        guard start <= end else { return SharedPlanNotificationPage(items: [], nextCursor: nil) }
        return SharedPlanNotificationPage(
            items: Array(sorted[start ..< end]),
            nextCursor: end < sorted.count ? String(end) : nil
        )
    }

    func markNotificationRead(id: String) async throws -> SharedPlanNotificationReadReceipt {
        try await prepareRequest()
        guard let index = notifications.firstIndex(where: { $0.id == id }) else {
            throw SharedPlanError.planNotFound
        }
        let readAt = notifications[index].readAt ?? Date()
        notifications[index].readAt = readAt
        return SharedPlanNotificationReadReceipt(id: id, readAt: readAt)
    }

    // MARK: - Sync

    nonisolated func sharedPlanSyncWebSocketRequest(planID: String) async throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = AppScenario.serviceOrigin.host
        components.path = "/api/v2/plans/\(planID)/sync"
        return URLRequest(url: components.url!)
    }

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        try await ensureSeeded()
        if scenario.refusesSync {
            AppScenario.log.notice("Sync refused: this scenario's device has never connected")
            throw URLError(.notConnectedToInternet)
        }
        let components = request.url?.pathComponents ?? []
        guard components.count == 6, components[3] == "plans", components[5] == "sync" else {
            throw URLError(.badURL)
        }
        let planID = components[4]
        let socket = ScenarioSyncSocket(server: self)
        try await serialized { try await self.open(socket, planID: planID) }
        return socket
    }

    /// Called by a socket for every frame the app sends. Frames are handled
    /// strictly in arrival order, like one WebSocket.
    func receive(_ data: Data, from connectionID: UUID) {
        enqueue { await self.handleClientFrame(data, connectionID: connectionID) }
    }

    func close(connectionID: UUID) {
        guard let connection = connections.removeValue(forKey: connectionID),
              let document = plans[connection.planID]?.document
        else { return }
        AppScenario.log.notice("Sync session closed by the app: plan \(connection.planID, privacy: .public)")
        enqueue { await document.endSyncSession(id: connection.sessionID) }
    }

    private func open(_ socket: ScenarioSyncSocket, planID: String) async throws {
        guard let state = plans[planID],
              isActiveMember(me, of: state),
              state.plan.lifecycle == .active
        else { throw URLError(.badServerResponse) }
        let sessionID = UUID()
        openedSessionCount += 1
        await state.document.beginSyncSession(id: sessionID)
        connections[socket.connectionID] = Connection(
            planID: planID,
            sessionID: sessionID,
            socket: socket
        )
        AppScenario.log.notice("Sync session opened: plan \(planID, privacy: .public)")
        let hello = SharedPlanSyncHello(
            v: 1,
            type: "hello",
            planID: planID,
            sessionID: sessionID,
            nextClientSeq: 1,
            nextServerSeq: 1,
            mutationsEnabled: true,
            membershipGeneration: Self.membershipGeneration
        )
        await socket.deliver(try JSONEncoder().encode(hello))
    }

    private func handleClientFrame(_ data: Data, connectionID: UUID) async {
        guard let connection = connections[connectionID],
              let document = plans[connection.planID]?.document
        else { return }
        do {
            if scenario.rejectsFirstSyncFrame, !hasRejectedFirstSyncFrame {
                hasRejectedFirstSyncFrame = true
                throw SyncRefusal(
                    code: "invalid_plan_operation",
                    reason: "summer-run-unsent refuses the first sync frame",
                    supportCode: "SP-SC-001"
                )
            }
            // The backend's order: the envelope, then the frame receipt,
            // then the sequence number, then the Automerge message.
            guard let frame = try? JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: data),
                  frame.v == 1,
                  frame.type == "sync",
                  frame.planID == connection.planID,
                  frame.sessionID == connection.sessionID,
                  let payload = Data(base64URLString: frame.payload)
            else {
                throw SyncRefusal(code: "invalid_sync_frame", reason: "not a sync envelope of this session")
            }
            if let receipt = connection.receipts[frame.frameID] {
                guard receipt.seq == frame.seq, receipt.payload == frame.payload else {
                    throw SyncRefusal(
                        code: "frame_receipt_violation",
                        reason: "frame \(frame.frameID) came again with another seq or payload"
                    )
                }
                await connection.socket.deliver(receipt.acknowledgement)
                return
            }
            guard frame.seq == connection.nextClientSeq else {
                throw SyncRefusal(
                    code: "sync_sequence_violation",
                    reason: "expected client seq \(connection.nextClientSeq), got \(frame.seq)"
                )
            }
            do {
                try await document.receiveSyncMessage(sessionID: connection.sessionID, message: payload)
            } catch {
                throw SyncRefusal(code: "invalid_sync_frame", reason: error.localizedDescription)
            }
            // The real backend acknowledges first and syncs second.
            let acknowledgement = try JSONEncoder().encode(SharedPlanSyncAcknowledgement(
                v: 1,
                type: "ack",
                sessionID: connection.sessionID,
                ackSeq: frame.seq,
                frameID: frame.frameID,
                documentHeads: await document.heads()
            ))
            connections[connectionID]?.nextClientSeq += 1
            connections[connectionID]?.receipts[frame.frameID] = FrameReceipt(
                seq: frame.seq,
                payload: frame.payload,
                acknowledgement: acknowledgement
            )
            await connection.socket.deliver(acknowledgement)
            await refreshCircleKeys(planID: connection.planID)
            try await sendSync(connectionID: connectionID)
        } catch let refusal as SyncRefusal {
            await fail(connectionID: connectionID, refusal)
        } catch {
            await fail(
                connectionID: connectionID,
                SyncRefusal(code: "invalid_sync_frame", reason: error.localizedDescription)
            )
        }
    }

    /// Sends the server's next Automerge sync message on one connection, if
    /// it has one, with the next server sequence number.
    private func sendSync(connectionID: UUID) async throws {
        guard let connection = connections[connectionID],
              let document = plans[connection.planID]?.document,
              let message = try await document.generateSyncMessage(sessionID: connection.sessionID),
              let current = connections[connectionID]
        else { return }
        let frame = SharedPlanServerSyncFrame(
            v: 1,
            type: "sync",
            planID: current.planID,
            sessionID: current.sessionID,
            seq: current.nextServerSeq,
            frameID: UUID(),
            payload: message.base64URLEncodedString
        )
        connections[connectionID]?.nextServerSeq += 1
        await current.socket.deliver(try JSONEncoder().encode(frame))
    }

    private func push(planID: String) async {
        let open = connections.filter { $0.value.planID == planID }
        AppScenario.log.notice("Pushing to \(open.count) open sync session(s) of plan \(planID, privacy: .public)")
        for (connectionID, connection) in connections where connection.planID == planID {
            do {
                try await sendSync(connectionID: connectionID)
            } catch {
                await fail(
                    connectionID: connectionID,
                    SyncRefusal(code: "invalid_sync_frame", reason: error.localizedDescription)
                )
            }
        }
    }

    /// Ends a session as the backend's `closeProtocol` does: one error frame
    /// that is never retryable, then a close. The app quarantines the plan,
    /// as in production, instead of reconnecting.
    private func fail(connectionID: UUID, _ refusal: SyncRefusal) async {
        guard let connection = connections.removeValue(forKey: connectionID) else { return }
        AppScenario.log.error(
            "Sync session refused with \(refusal.code, privacy: .public): \(refusal.reason, privacy: .public)"
        )
        let frame = SharedPlanSyncErrorFrame(
            v: 1,
            type: "error",
            code: refusal.code,
            message: Self.refusalMessage,
            retryable: false,
            details: refusal.supportCode.map { SharedPlanSyncErrorFrame.Details(supportCode: $0) }
        )
        if let data = try? JSONEncoder().encode(frame) {
            await connection.socket.deliver(data)
        }
        await connection.socket.finish()
        await plans[connection.planID]?.document.endSyncSession(id: connection.sessionID)
    }

    // MARK: - Friends

    /// Applies one scripted friend edit to the scenario's peer plan (plan A,
    /// or Summer Run), pushes it to open sync sessions, and adds its inbox
    /// events.
    func applyPeerStep(_ step: ScenarioStep, index: Int) async throws {
        try await ensureSeeded()
        try await serialized {
            try await self.applyPeerStepNow(step, index: index)
        }
    }

    private func applyPeerStepNow(_ step: ScenarioStep, index: Int) async throws {
        guard let planID = ScenarioSeed.peerPlan(for: scenario)?.plan.id,
              plans[planID] != nil
        else { throw SharedPlanError.planNotFound }
        let applied = try await apply(
            step,
            planID: planID,
            operationSeed: "peer:\(index)",
            authoredAt: Date()
        )
        let records = try await operationRecords(planID: planID)
        let now = Date()
        notifications += applied.operations.compactMap { operation in
            notification(for: operation, records: records, createdAt: now, read: false)
        }
        notifications += applied.conflicts.map {
            conflictNotification($0, planID: planID, heads: applied.heads, createdAt: now, read: false)
        }
        await refreshCircleKeys(planID: planID)
        await push(planID: planID)
    }

    // MARK: - Seed

    /// Seeds on first use and waits like a network round trip. A caller
    /// cancelled meanwhile gets `URLError(.cancelled)`, as from URLSession.
    private func prepareRequest(_ request: String = #function) async throws {
        do {
            try await ensureSeeded()
            requestStarted(request)
            if restLatency > .zero { try await Task.sleep(for: restLatency) }
            if isOffline {
                AppScenario.log.notice("Offline: \(request, privacy: .public)")
                throw URLError(.notConnectedToInternet)
            }
        } catch is CancellationError {
            AppScenario.log.notice("Cancelled by the caller: \(request, privacy: .public)")
            throw URLError(.cancelled)
        }
    }

    private func ensureSeeded() async throws {
        if seeding == nil {
            seeding = Task { try await self.seed() }
        }
        try await seeding!.value
    }

    private func seed() async throws {
        typealias InboxEntry = (operation: AppliedOperation, records: [UUID: SharedPlanOperationRecord])
        var inbox: [String: [InboxEntry]] = [:]
        var conflicts: [(conflict: SharedPlanDocumentConflict, planID: String, heads: [String])] = []
        for (planIndex, seed) in ScenarioSeed.plans(for: scenario).enumerated() {
            let createdAt = ScenarioSeed.authoredBase.addingTimeInterval(Double(planIndex - 10) * 3_600)
            let document = try SharedPlanAutomergeDocument(
                fixturePlanID: seed.id,
                comiketNo: ScenarioSeed.comiketNo,
                replicaID: ScenarioID.uuid("replica:server:\(seed.key)")
            )
            let isMine = seed.owner == me
            plans[seed.id] = PlanState(
                seed: seed,
                plan: SharedPlan(
                    id: seed.id,
                    name: seed.name,
                    comiketNo: ScenarioSeed.comiketNo,
                    ownership: isMine ? .owned : .joined,
                    role: isMine ? .owner : .editor,
                    lifecycle: seed.lifecycle,
                    revision: 3,
                    circleKeys: [],
                    createdAt: createdAt,
                    updatedAt: createdAt
                ),
                ownerID: seed.owner.userID,
                members: seed.members.enumerated().map { index, member in
                    self.member(
                        member,
                        role: index == 0 ? .owner : .editor,
                        joinedAt: createdAt.addingTimeInterval(Double(index) * 600)
                    )
                },
                document: document
            )
            var applied: [AppliedOperation] = []
            for (index, step) in seed.steps.enumerated() {
                let result = try await apply(
                    step,
                    planID: seed.id,
                    operationSeed: "seed:\(seed.key):\(index)",
                    authoredAt: ScenarioSeed.authoredBase.addingTimeInterval(Double(index) * 420)
                )
                applied += result.operations
                conflicts += result.conflicts.map { ($0, seed.id, result.heads) }
            }
            plans[seed.id]?.plan.updatedAt = ScenarioSeed.authoredBase
                .addingTimeInterval(Double(seed.steps.count) * 420)
            let departedAt = ScenarioSeed.authoredBase
                .addingTimeInterval(Double(seed.steps.count) * 420)
            let departedIDs = Set(seed.departed.map(\.userID))
            let members = (plans[seed.id]?.members ?? []).map { member in
                guard departedIDs.contains(member.userID) else { return member }
                return SharedPlanMember(
                    userID: member.userID,
                    displayName: member.displayName,
                    avatarURL: member.avatarURL,
                    role: member.role,
                    membershipStatus: .removed,
                    joinedAt: member.joinedAt,
                    removedAt: departedAt
                )
            }
            plans[seed.id]?.members = members
            await refreshCircleKeys(planID: seed.id)
            let records = try await operationRecords(planID: seed.id)
            // The inbox has what friends did in active plans the user is in:
            // the last seven edits of plan A or Summer Run and the last two
            // of plan B.
            if seed.members.contains(me), seed.lifecycle == .active {
                let quota = seed.key == ScenarioSeed.planB.key ? 2 : 7
                inbox[seed.key] = applied.filter { $0.actor != me }
                    .suffix(quota)
                    .map { ($0, records) }
            }
        }
        if scenario.hasPendingInvitation {
            invitationPlans[ScenarioSeed.inviteToken] = ScenarioSeed.planD.id
        }

        // Oldest first: plan A's edits with plan B's in between, then the
        // conflict, minutes before launch. The older half is already read.
        var recent = inbox[ScenarioSeed.planA.key] ?? inbox[ScenarioSeed.summerRun.key] ?? []
        for (offset, entry) in (inbox[ScenarioSeed.planB.key] ?? []).enumerated() {
            recent.insert(entry, at: min(2 + offset * 3, recent.count))
        }
        var items: [SharedPlanNotificationItem] = []
        for (offset, entry) in recent.enumerated() {
            let minutesAgo = Double(recent.count - offset) * 9 + 4
            let createdAt = launchDate.addingTimeInterval(-minutesAgo * 60)
            if let item = notification(
                for: entry.operation,
                records: entry.records,
                createdAt: createdAt,
                read: offset < recent.count / 2
            ) {
                items.append(item)
            }
        }
        for entry in conflicts where plans[entry.planID]?.plan.lifecycle == .active {
            items.append(conflictNotification(
                entry.conflict,
                planID: entry.planID,
                heads: entry.heads,
                createdAt: launchDate.addingTimeInterval(-2 * 60),
                read: false
            ))
        }
        notifications = items
    }

    private struct StepResult {
        var operations: [AppliedOperation] = []
        var conflicts: [SharedPlanDocumentConflict] = []
        var heads: [String] = []
    }

    /// Applies one step through the actors' own replicas and merges them
    /// into the server document.
    private func apply(
        _ step: ScenarioStep,
        planID: String,
        operationSeed: String,
        authoredAt: Date
    ) async throws -> StepResult {
        guard let state = plans[planID], let seed = state.seed else {
            throw SharedPlanError.planNotFound
        }
        let document = state.document
        let conflictsBefore = Set(try await document.conflictInventory().map(\.conflictID))
        // Every replica of a concurrent step starts from the same heads.
        var replicas: [SharedPlanAutomergeDocument] = []
        for edit in step.edits {
            replicas.append(try await replica(of: edit.actor, planID: planID, seed: seed))
        }
        var result = StepResult()
        for (index, (edit, replica)) in zip(step.edits, replicas).enumerated() {
            let operationID = ScenarioID.uuid("op:\(seed.key):\(operationSeed):\(index)")
            try await perform(
                edit.edit,
                by: edit.actor,
                on: replica,
                planKey: seed.key,
                operationID: operationID,
                authoredAt: authoredAt
            )
            result.operations.append(AppliedOperation(
                planID: planID,
                operationID: operationID,
                actor: edit.actor,
                heads: []
            ))
        }
        for replica in replicas {
            try await document.merge(await replica.save())
        }
        result.heads = await document.heads()
        result.operations = result.operations.map {
            AppliedOperation(planID: $0.planID, operationID: $0.operationID, actor: $0.actor, heads: result.heads)
        }
        result.conflicts = try await document.conflictInventory().filter {
            !conflictsBefore.contains($0.conflictID)
        }
        plans[planID]?.plan.updatedAt = max(state.plan.updatedAt, authoredAt)
        return result
    }

    /// The member's replica, brought up to the server document's heads.
    private func replica(
        of member: ScenarioMember,
        planID: String,
        seed: ScenarioPlanSeed
    ) async throws -> SharedPlanAutomergeDocument {
        guard let state = plans[planID] else { throw SharedPlanError.planNotFound }
        let serverBytes = await state.document.save()
        if let replica = state.replicas[member.userID] {
            try await replica.merge(serverBytes)
            return replica
        }
        let replica = try SharedPlanAutomergeDocument(
            data: serverBytes,
            replicaID: ScenarioID.uuid("replica:\(seed.key):\(member.key)"),
            membershipGeneration: Self.membershipGeneration
        )
        plans[planID]?.replicas[member.userID] = replica
        return replica
    }

    private func perform(
        _ edit: ScenarioEdit,
        by actor: ScenarioMember,
        on replica: SharedPlanAutomergeDocument,
        planKey: String,
        operationID: UUID,
        authoredAt: Date
    ) async throws {
        func circle(_ wcID: Int) throws -> SharedPlanCircleKey {
            guard let key = SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: wcID) else {
                throw SharedPlanError.planNotFound
            }
            return key
        }
        func need(_ label: String) -> UUID { ScenarioID.uuid("need:\(planKey):\(label)") }
        let actorID = actor.userID
        switch edit {
        case .addCircle(let wcID):
            _ = try await replica.addCircle(
                try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .want(let label, let wcID, let item, let price, let quantity):
            _ = try await replica.createNeed(
                SharedPlanPurchaseNeed(
                    id: need(label),
                    requesterUserID: actorID,
                    itemName: item,
                    unitPrice: price,
                    wantedQuantity: quantity
                ),
                for: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .setWanted(let label, let wcID, let quantity):
            _ = try await replica.setWantedQuantity(
                quantity,
                needID: need(label),
                circle: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .assign(let label, let wcID, let buyer, let quantity):
            _ = try await replica.setBuyerAllocation(
                quantity,
                buyerUserID: buyer.userID,
                needID: need(label),
                circle: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .fulfil(let label, let wcID, let quantity):
            _ = try await replica.setFulfilledQuantity(
                quantity,
                needID: need(label),
                circle: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .memo(let wcID, let text):
            _ = try await replica.updateMemo(
                text,
                for: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .outcome(let wcID, let outcome):
            _ = try await replica.setCommunication(
                .string(outcome.rawValue),
                key: SharedPlanMemberOutcome.communicationField,
                circle: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        case .mark(let wcID, let key, let value):
            _ = try await replica.setCommunication(
                value,
                key: key,
                circle: try circle(wcID),
                operationID: operationID,
                actorUserID: actorID,
                authoredAt: authoredAt
            )
        }
    }

    // MARK: - Helpers

    private func visiblePlans() -> [SharedPlan] {
        plans.values
            .filter { isActiveMember(me, of: $0) && !leftPlanIDs.contains($0.plan.id) }
            .map(\.plan)
            .sorted { $0.createdAt < $1.createdAt }
    }

    private func bootstrap(planID: String) async throws -> SharedPlanSyncBootstrap {
        guard let state = plans[planID], isActiveMember(me, of: state) else {
            throw SharedPlanError.planNotFound
        }
        return SharedPlanSyncBootstrap(
            v: 1,
            document: await state.document.save().base64URLEncodedString,
            heads: await state.document.heads(),
            membershipGeneration: Self.membershipGeneration
        )
    }

    private func insertCreatedPlan(
        requestID: UUID,
        name: String,
        comiketNo: Int
    ) async throws -> SharedPlanMutationResult {
        if let replayed = mutationResults[requestID] { return replayed }
        let planID = UUID().uuidString.lowercased()
        let now = Date()
        plans[planID] = PlanState(
            seed: nil,
            plan: SharedPlan(
                id: planID,
                name: name,
                comiketNo: comiketNo,
                ownership: .owned,
                role: .owner,
                lifecycle: .active,
                revision: 1,
                circleKeys: [],
                createdAt: now,
                updatedAt: now
            ),
            ownerID: me.userID,
            members: [member(me, role: .owner, joinedAt: now)],
            document: try SharedPlanAutomergeDocument(
                fixturePlanID: planID,
                comiketNo: comiketNo,
                replicaID: UUID()
            )
        )
        let result = SharedPlanMutationResult(
            plan: plans[planID]!.plan,
            receipt: SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: 1,
                resultStatus: .active
            ),
            syncBootstrap: try await bootstrap(planID: planID)
        )
        mutationResults[requestID] = result
        return result
    }

    private func mutatePlan(
        id: String,
        requestID: UUID,
        baseRevision: Int,
        ownerOnly: Bool = true,
        _ change: (inout PlanState) -> Void
    ) throws -> SharedPlanMutationResult {
        if let replayed = mutationResults[requestID] { return replayed }
        guard var state = plans[id], isActiveMember(me, of: state) else {
            throw SharedPlanError.planNotFound
        }
        guard !ownerOnly || state.ownerID == me.userID else {
            throw SharedPlanError.insufficientRole
        }
        change(&state)
        state.plan.revision = max(state.plan.revision, baseRevision) + 1
        state.plan.updatedAt = Date()
        plans[id] = state
        let result = SharedPlanMutationResult(
            plan: state.plan,
            receipt: SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: baseRevision + 1,
                resultStatus: state.plan.lifecycle
            )
        )
        mutationResults[requestID] = result
        return result
    }

    private func refreshCircleKeys(planID: String) async {
        guard let document = plans[planID]?.document,
              let keys = try? await document.circleKeys()
        else { return }
        plans[planID]?.plan.circleKeys = keys
    }

    private func operationRecords(planID: String) async throws -> [UUID: SharedPlanOperationRecord] {
        guard let document = plans[planID]?.document else { return [:] }
        return Dictionary(
            try await document.operationRecords().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func notification(
        for operation: AppliedOperation,
        records: [UUID: SharedPlanOperationRecord],
        createdAt: Date,
        read: Bool
    ) -> SharedPlanNotificationItem? {
        guard let record = records[operation.operationID] else { return nil }
        let operationID = operation.operationID.uuidString.lowercased()
        return SharedPlanNotificationItem(
            id: ScenarioID.eventID("\(operation.planID):operation:\(operationID)"),
            kind: .sharedPlanEvent,
            planID: operation.planID,
            eventType: record.type.rawValue,
            i18nKey: String(record.type.rawValue.dropLast(".v1".count)),
            payloadVersion: 1,
            payload: .operation(SharedPlanOperationNotificationPayload(
                v: 1,
                planID: operation.planID,
                operationID: operationID,
                operationType: record.type,
                actorUserID: record.actorUserID,
                payload: record.payload,
                heads: operation.heads,
                membershipEpoch: 1
            )),
            createdAt: createdAt,
            readAt: read ? createdAt.addingTimeInterval(60) : nil
        )
    }

    private func conflictNotification(
        _ conflict: SharedPlanDocumentConflict,
        planID: String,
        heads: [String],
        createdAt: Date,
        read: Bool
    ) -> SharedPlanNotificationItem {
        SharedPlanNotificationItem(
            id: ScenarioID.eventID("\(planID):conflict:\(conflict.conflictID)"),
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: "shared_plan.conflict.v1",
            i18nKey: SharedPlanNotificationLocalizationKey.conflict.rawValue,
            payloadVersion: 1,
            payload: .conflict(SharedPlanConflictNotificationPayload(
                v: 1,
                planID: planID,
                conflictID: conflict.conflictID,
                path: conflict.path,
                changeHashes: conflict.sourceChangeHashes,
                heads: heads,
                membershipEpoch: 1
            )),
            createdAt: createdAt,
            readAt: read ? createdAt.addingTimeInterval(60) : nil
        )
    }

    private func member(
        _ member: ScenarioMember,
        role: SharedPlanRole,
        joinedAt: Date
    ) -> SharedPlanMember {
        SharedPlanMember(
            userID: member.userID,
            displayName: member.displayName,
            avatarURL: member.avatarURL,
            role: role,
            membershipStatus: .active,
            joinedAt: joinedAt,
            removedAt: nil
        )
    }

    private func isActiveMember(_ member: ScenarioMember, of state: PlanState) -> Bool {
        state.members.contains {
            $0.userID == member.userID && $0.membershipStatus == .active
        }
    }

    private static func invitationToken(requestID: UUID) -> String {
        String(ScenarioID.uuid("token:\(requestID.uuidString)").uuidString
            .replacingOccurrences(of: "-", with: "")
            .prefix(12))
    }

    // MARK: - Ordering

    /// Runs `body` after every earlier queued operation, so document edits,
    /// sync frames and pushes never interleave.
    private func serialized<T: Sendable>(
        _ body: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let previous = queueTail
        let task = Task<T, Error> {
            await previous?.value
            return try await body()
        }
        queueTail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func enqueue(_ body: @escaping @Sendable () async -> Void) {
        let previous = queueTail
        queueTail = Task {
            await previous?.value
            await body()
        }
    }
}

/// The app's end of one fake WebSocket. Frames from the server queue here
/// until the sync coordinator receives them.
actor ScenarioSyncSocket: SharedPlanSyncSocket {
    nonisolated let connectionID = UUID()
    private let server: ScenarioSharedPlanServer
    private var inbox: [Data] = []
    private var waiters: [CheckedContinuation<Data, Error>] = []
    private var isClosed = false

    init(server: ScenarioSharedPlanServer) {
        self.server = server
    }

    func send(_ data: Data) async throws {
        guard !isClosed else { throw URLError(.networkConnectionLost) }
        await server.receive(data, from: connectionID)
    }

    func receive() async throws -> Data {
        if !inbox.isEmpty { return inbox.removeFirst() }
        guard !isClosed else { throw URLError(.networkConnectionLost) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(continuation)
            }
        } onCancel: {
            Task { await self.cancelWaiters() }
        }
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        cancelWaiters()
        await server.close(connectionID: connectionID)
    }

    func deliver(_ data: Data) {
        guard !isClosed else { return }
        if waiters.isEmpty {
            inbox.append(data)
        } else {
            waiters.removeFirst().resume(returning: data)
        }
    }

    /// The server closed the socket. Frames it delivered before can still
    /// be read; after them, receiving fails as on a closed WebSocket.
    func finish() {
        guard !isClosed else { return }
        isClosed = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(throwing: URLError(.networkConnectionLost)) }
    }

    private func cancelWaiters() {
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(throwing: CancellationError()) }
    }
}
#endif
