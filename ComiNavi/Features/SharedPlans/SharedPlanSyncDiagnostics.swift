import Foundation
import GRDB
import Network
import Sentry

/// Only fixed vocabulary and counters cross this boundary. Never pass an
/// Error, raw frame, receipt, URL, plan key or member identity to the SDK.
struct SharedPlanSyncFailure: Sendable {
    enum Stage: String, Sendable {
        case authorize, connect, hello, send, receive, decode, merge, acknowledge
        case server, bootstrap, reinstate, rotate, persist, rebase, discard, local
    }

    var stage: Stage
    private(set) var code: String
    private(set) var supportCode: String?
    private(set) var serverEvent: String?
    var retryable: Bool
    var counters: [String: Int] = [:]

    init(stage: Stage, error: Error, retryable: Bool = false) {
        self.stage = stage
        self.retryable = retryable
        switch error {
        case let error as URLError:
            code = "url_error"
            counters["url_error_code"] = error.code.rawValue
        case let error as DatabaseError:
            code = "sqlite"
            counters["sqlite_code"] = Int(error.extendedResultCode.rawValue)
        case let error as NWError:
            code = "network"
            switch error {
            case .dns(let value): counters["dns_code"] = Int(value)
            case .posix(let value): counters["posix_code"] = Int(value.rawValue)
            case .tls(let value): counters["tls_code"] = Int(value)
            @unknown default: break
            }
        case is DecodingError: code = "decoding"
        case SharedPlanError.syncProtocolViolation: code = "protocol"
        case SharedPlanError.syncPayloadTooLarge: code = "payload_limit"
        case SharedPlanError.persistenceFailed: code = "persistence"
        case SharedPlanError.revisionConflict: code = "revision_conflict"
        case SharedPlanError.documentLimit: code = "document_limit"
        case SharedPlanError.planCompactionRequired: code = "compaction"
        case SharedPlanError.planSyncBacklogLimit: code = "backlog"
        case SharedPlanError.membershipRevoked: code = "membership_revoked"
        case SharedPlanError.insufficientRole: code = "role_changed"
        case SharedPlanError.profileRequired: code = "profile_required"
        default: code = "other"
        }
    }

    init(server error: SharedPlanSyncErrorFrame) {
        stage = .server
        retryable = error.retryable
        let known = [
            "invalid_plan_operation", "invalid_plan_document", "plan_document_limit",
            "plan_compaction_required", "plan_sync_backlog_limit", "unregistered_plan_actor",
            "membership_revoked", "plan_membership_required", "role_changed", "owner_required",
            "plan_archived", "plan_mutations_feature_gated", "sync_session_missing",
            "sync_sequence_violation", "frame_receipt_violation", "sync_identity_changed",
            "sync_payload_too_large", "invalid_sync_frame",
            "sync_authority_changed", "sync_temporarily_unavailable",
        ]
        code = known.contains(error.code) ? error.code : "unknown_server_error"
        if let value = error.details?.supportCode, value.utf8.count == 9,
           value.range(of: #"^SP-OP-(10[1-4]|20[1-3]|30[12]|401)$"#, options: .regularExpression) != nil {
            supportCode = value
        }
        if let id = error.diagnosticID, id.utf8.count == 32,
           id.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil {
            serverEvent = id
        }
        counters["received_changes"] = error.details?.receivedChanges
        counters["frame_limit"] = error.details?.maximumNewOperationsPerSyncFrame
    }
}

@MainActor
final class SharedPlanSyncDiagnostics {
    private struct Incident {
        let first: Date
        let id = UUID().uuidString
        var attempts = 0
        var reported: SharedPlanSyncFailure?
        var recovery: String = "reconnect"
    }

    private var incidents: [String: Incident] = [:]
    private var lastSent: [String: Date] = [:]
    private let send: (Event) -> Void

    init(send: @escaping (Event) -> Void = { event in
        #if !DEBUG && !targetEnvironment(simulator)
        SentrySDK.capture(event: event)
        #endif
    }) {
        self.send = send
    }

    func reset() {
        incidents.removeAll()
        lastSent.removeAll()
    }

    func failed(
        _ failure: SharedPlanSyncFailure, planID: String, snapshot: SharedPlanDocumentSnapshot?,
        board: SharedPlanBoardSource?, now: Date = Date()
    ) {
        var incident = incidents[planID] ?? Incident(first: now)
        incident.attempts += 1
        defer { incidents[planID] = incident }
        // An isolated offline transition is routine. A protocol failure,
        // server rejection or repeated network outage is actionable.
        if ["url_error", "network"].contains(failure.code), failure.retryable,
           snapshot?.pendingOperationIDs.isEmpty != false, incident.attempts < 3 { return }
        let key = [planID, failure.stage.rawValue, failure.code, failure.supportCode ?? "none"].joined(separator: "/")
        lastSent = lastSent.filter { now.timeIntervalSince($0.value) < 60 }
        if lastSent[key] != nil { return }
        lastSent[key] = now
        incident.reported = failure
        publish(incident, snapshot: snapshot, board: board, now: now, recovered: false)
    }

    func repaired(planID: String, action: SharedPlanSyncFailure.Stage) {
        incidents[planID]?.recovery = action.rawValue
    }

    func synchronized(
        planID: String, snapshot: SharedPlanDocumentSnapshot?, board: SharedPlanBoardSource?,
        now: Date = Date()
    ) {
        guard let snapshot, snapshot.pendingOperationIDs.isEmpty, snapshot.syncIssue == nil,
              snapshot.localEditLimit == nil,
              let incident = incidents.removeValue(forKey: planID) else { return }
        publish(incident, snapshot: snapshot, board: board, now: now, recovered: true)
    }

    private func publish(
        _ incident: Incident, snapshot: SharedPlanDocumentSnapshot?, board: SharedPlanBoardSource?,
        now: Date, recovered: Bool
    ) {
        guard let failure = incident.reported else { return }
        let outcome = recovered ? "recovered" : (failure.retryable ? "retrying" : "failed")
        let support = failure.supportCode ?? "none"
        let event = Event(level: recovered ? .info : (failure.retryable ? .warning : .error))
        event.logger = "shared_plan_sync"
        event.message = SentryMessage(formatted: "Shared Plan sync: \(outcome) / \(failure.stage.rawValue) / \(failure.code)")
        event.fingerprint = ["shared-plan-sync", outcome, failure.stage.rawValue, failure.code, support]
        event.tags = [
            "feature": "shared_plan_sync", "stage": failure.stage.rawValue, "code": failure.code,
            "support_code": support, "outcome": outcome,
        ]
        var values: [String: Any] = [
            "incident": incident.id, "protocol": 1, "consecutive_failures": incident.attempts,
            "elapsed_ms": Int(max(0, now.timeIntervalSince(incident.first)) * 1000),
            "retryable": failure.retryable, "transport": failure.counters,
            "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        values["server_event_id"] = failure.serverEvent
        if recovered { values["recovery"] = incident.recovery }
        if let snapshot {
            values["pending_operations"] = snapshot.pendingOperationIDs.count
            values["saved_bytes"] = snapshot.document.count
            values["offline_authority"] = snapshot.offlineMutationAuthority
            values["legacy_replica"] = snapshot.membershipGeneration == nil
            values["local_limit"] = snapshot.localEditLimit != nil
            if let board {
                let pending = Set(snapshot.pendingOperationIDs)
                values["pending_types"] = board.ledger.filter { pending.contains($0.operationID) }
                    .suffix(8).map { $0.type.rawValue }
                values["heads"] = board.heads.count
                values["open_conflicts"] = board.conflicts.count
            }
        }
        event.context = ["plan_sync": values]
        send(event)
    }

    /// Scope enrichment happens after capture. Rebuild only our own events
    /// here so automatic breadcrumbs and account context cannot hitch a ride.
    nonisolated static func scrub(_ event: Event) -> Event {
        guard event.logger == "shared_plan_sync" else { return event }
        let clean = Event(level: event.level)
        clean.eventId = event.eventId
        clean.timestamp = event.timestamp
        clean.releaseName = event.releaseName
        clean.dist = event.dist
        clean.environment = event.environment
        clean.logger = event.logger
        clean.fingerprint = event.fingerprint
        clean.message = event.message
        clean.tags = event.tags?.filter { ["feature", "stage", "code", "support_code", "outcome"].contains($0.key) }
        if let sync = event.context?["plan_sync"] {
            let allowed: Set<String> = [
                "incident", "protocol", "consecutive_failures", "elapsed_ms", "retryable",
                "transport", "os_version", "server_event_id", "recovery", "pending_operations",
                "saved_bytes", "offline_authority", "legacy_replica", "local_limit",
                "pending_types", "heads", "open_conflicts",
            ]
            clean.context = ["plan_sync": sync.filter { allowed.contains($0.key) }]
        }
        return clean
    }
}
