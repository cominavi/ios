import Automerge
import CryptoKit
import Foundation
import XCTest
@testable import ComiNavi

/// A stand-in for the server's plan Durable Object
/// (cominavi/server `src/lib/server/plan-sync-object.ts`) that keeps the
/// parts the client's acknowledgement rules depend on:
///
/// - Every frame starts from the saved bytes (`loadDocument`). Automerge's
///   queue of changes whose parents are missing lives only for that frame.
/// - The bytes change only when a frame moved the heads. The committed
///   document is the pre-frame document plus the newly applied changes, so
///   it never carries the queue (`Automerge.clone(current)` in
///   `validatePlanMutation`).
/// - The sync state is stored encoded (`encodeSyncState`), which keeps only
///   the shared heads.
/// - Each new frame gets an ack with the committed heads, then a sync frame
///   generated from the committed document. A repeated frame gets its stored
///   ack again and no sync.
///
/// It does not validate operations or check authority; a test that needs
/// those uses the real server.
///
/// `SharedPlanAutomergeDocument` is not a faithful server: it keeps one
/// live document and sync state, and its saved bytes keep queued changes.
/// Against it a dropped change comes back by itself, so it hides the case
/// where the server forgets a change and the client must send it again.
actor SharedPlanSyncServerModel {
    enum Behavior {
        /// Commits every frame that moves the heads, like the server.
        case commitsChanges
        /// Never commits anything: a broken server that acks its old heads
        /// forever. Used to show that a session cannot stall on it.
        case forgetsEveryChange
    }

    struct Reply {
        let acknowledgement: SharedPlanSyncAcknowledgement
        let sync: SharedPlanServerSyncFrame?
    }

    private struct Session {
        var syncState: Data
        var nextServerSeq: UInt64
        var receipts: [UUID: (payloadHash: String, acknowledgement: SharedPlanSyncAcknowledgement)]
    }

    let planID: String
    private let behavior: Behavior
    private(set) var bytes: Data
    private var sessions: [UUID: Session] = [:]

    init(planID: String, bytes: Data, behavior: Behavior = .commitsChanges) {
        self.planID = planID
        self.bytes = bytes
        self.behavior = behavior
    }

    func heads() throws -> [String] {
        Self.sortedHeads(try Document(bytes))
    }

    /// Opens a session and returns its hello, as the Durable Object does on
    /// connect.
    func openSession(id: UUID) -> SharedPlanSyncHello {
        sessions[id] = Session(
            syncState: SyncState().encode(),
            nextServerSeq: 1,
            receipts: [:]
        )
        return SharedPlanSyncHello(
            v: 1,
            type: "hello",
            planID: planID,
            sessionID: id,
            nextClientSeq: 1,
            nextServerSeq: 1,
            mutationsEnabled: true
        )
    }

    func receive(_ frame: SharedPlanClientSyncFrame) throws -> Reply {
        guard var session = sessions[frame.sessionID],
              let payload = Data(base64URLString: frame.payload)
        else { throw SharedPlanError.syncProtocolViolation }
        let payloadHash = SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
        if let receipt = session.receipts[frame.frameID] {
            guard receipt.payloadHash == payloadHash else {
                throw SharedPlanError.syncProtocolViolation
            }
            return Reply(acknowledgement: receipt.acknowledgement, sync: nil)
        }

        let current = try Document(bytes)
        let priorHeads = current.heads()
        let state = try SyncState(bytes: session.syncState)
        try current.receiveSyncMessage(state: state, message: payload)
        let changed = current.heads() != priorHeads

        let committed: Document
        if changed, behavior == .commitsChanges {
            let working = try Document(bytes)
            try working.applyEncodedChanges(
                encoded: try current.encodeChangesSince(heads: priorHeads)
            )
            bytes = working.save()
            committed = working
        } else if changed {
            committed = try Document(bytes)
        } else {
            committed = current
        }

        let outgoing = committed.generateSyncMessage(state: state)
        let acknowledgement = SharedPlanSyncAcknowledgement(
            v: 1,
            type: "ack",
            sessionID: frame.sessionID,
            ackSeq: frame.seq,
            frameID: frame.frameID,
            documentHeads: Self.sortedHeads(committed)
        )
        var sync: SharedPlanServerSyncFrame?
        if let outgoing {
            sync = SharedPlanServerSyncFrame(
                v: 1,
                type: "sync",
                planID: planID,
                sessionID: frame.sessionID,
                seq: session.nextServerSeq,
                frameID: UUID(),
                payload: outgoing.base64URLEncodedString
            )
            session.nextServerSeq += 1
        }
        session.syncState = state.encode()
        session.receipts[frame.frameID] = (payloadHash, acknowledgement)
        sessions[frame.sessionID] = session
        return Reply(acknowledgement: acknowledgement, sync: sync)
    }

    private static func sortedHeads(_ document: Document) -> [String] {
        document.heads().map(\.debugDescription).sorted()
    }
}

/// What one live session did, as seen by the client.
struct SharedPlanLiveSessionOutcome {
    /// The operation IDs each acknowledgement or deferred proof cleared, in
    /// order, including empty sets.
    var cleared: [Set<UUID>] = []
    /// Acks that arrived while operations were pending and cleared none.
    var unprovenAcknowledgements = 0
    var framesSent = 0
    var pendingOperationIDs: [UUID] = []
    var error: (any Error)?
}

/// Runs one live session in the order `SharedPlanWebSocketTransport` does:
/// the server answers each client frame in turn with an ack and then a sync;
/// the client handles each inbound message in order and then asks the
/// session for its next frame. Stops when nothing is left to send or
/// receive, when the session throws, or after `maximumMessages`.
func runSharedPlanLiveSession(
    session: SharedPlanSyncSession,
    server: SharedPlanSyncServerModel,
    sessionID: UUID = UUID(),
    pendingOperationIDs: [UUID],
    maximumMessages: Int = 200
) async -> SharedPlanLiveSessionOutcome {
    enum Inbound {
        case acknowledgement(SharedPlanSyncAcknowledgement)
        case sync(SharedPlanServerSyncFrame)
    }
    var outcome = SharedPlanLiveSessionOutcome(pendingOperationIDs: pendingOperationIDs)
    var toServer: [SharedPlanClientSyncFrame] = []
    var toClient: [Inbound] = []

    func clear(_ ids: Set<UUID>) {
        outcome.cleared.append(ids)
        outcome.pendingOperationIDs.removeAll { ids.contains($0) }
    }

    do {
        try await session.receiveHello(await server.openSession(id: sessionID))
        func sendNext() async throws {
            if let frame = try await session.nextOutboundFrame(
                pendingOperationIDs: outcome.pendingOperationIDs
            ) {
                toServer.append(frame)
                outcome.framesSent += 1
            }
        }
        try await sendNext()
        for _ in 0..<maximumMessages {
            if !toServer.isEmpty {
                let reply = try await server.receive(toServer.removeFirst())
                toClient.append(.acknowledgement(reply.acknowledgement))
                if let sync = reply.sync { toClient.append(.sync(sync)) }
                continue
            }
            guard !toClient.isEmpty else { return outcome }
            switch toClient.removeFirst() {
            case .acknowledgement(let acknowledgement):
                let pendingBefore = outcome.pendingOperationIDs
                let ids = try await session.receiveAcknowledgement(acknowledgement)
                clear(ids)
                if ids.isEmpty, !pendingBefore.isEmpty, acknowledgement.ackSeq > 1 {
                    outcome.unprovenAcknowledgements += 1
                }
            case .sync(let frame):
                try await session.receiveServerFrame(
                    frame,
                    pendingOperationIDs: outcome.pendingOperationIDs
                )
                let ids = try await session.resolveDeferredAcknowledgements()
                if !ids.isEmpty { clear(ids) }
            }
            try await sendNext()
        }
        XCTFail("The live session was still exchanging after \(maximumMessages) messages")
    } catch {
        outcome.error = error
    }
    return outcome
}
