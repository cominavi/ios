import Foundation

struct SharedPlanEditorSnapshot: Equatable, Sendable {
    let plan: SharedPlan
    let replicaID: UUID?
    let circles: [SharedPlanCircleContent]
    let conflicts: [SharedPlanDocumentConflict]
    let members: [SharedPlanMember]
    let memoDrafts: [SharedPlanMemoDraft]
    let syncStatus: SharedPlanSyncConnectionStatus
    let pendingOperationCount: Int
    let localEditLimit: SharedPlanLocalEditLimit?
    let syncIssue: SharedPlanSyncIssue?
    let recoveryDocument: SharedPlanRecoveryDocument?
    let recoveryRebaseAvailable: Bool
    let permitsContentMutations: Bool

    init(
        plan: SharedPlan,
        replicaID: UUID? = nil,
        circles: [SharedPlanCircleContent],
        conflicts: [SharedPlanDocumentConflict],
        members: [SharedPlanMember] = [],
        memoDrafts: [SharedPlanMemoDraft] = [],
        syncStatus: SharedPlanSyncConnectionStatus,
        pendingOperationCount: Int,
        localEditLimit: SharedPlanLocalEditLimit?,
        syncIssue: SharedPlanSyncIssue?,
        recoveryDocument: SharedPlanRecoveryDocument?,
        recoveryRebaseAvailable: Bool,
        permitsContentMutations: Bool
    ) {
        self.plan = plan
        self.replicaID = replicaID
        self.circles = circles
        self.conflicts = conflicts
        self.members = members
        self.memoDrafts = memoDrafts
        self.syncStatus = syncStatus
        self.pendingOperationCount = pendingOperationCount
        self.localEditLimit = localEditLimit
        self.syncIssue = syncIssue
        self.recoveryDocument = recoveryDocument
        self.recoveryRebaseAvailable = recoveryRebaseAvailable
        self.permitsContentMutations = permitsContentMutations
    }
}

struct SharedPlanEditorProjection: Equatable, Sendable {
    let generation: UInt64
    let snapshot: SharedPlanEditorSnapshot
}

enum SharedPlanMemoDraftReason: String, Codable, Equatable, Sendable {
    case staged
    case authorityLost
    case circleUnavailable
    case mutationFailed
}

struct SharedPlanMemoDraft: Codable, Equatable, Identifiable, Sendable {
    let planID: String
    let replicaID: UUID
    let circle: SharedPlanCircleKey
    let text: String
    let generation: UInt64
    let reason: SharedPlanMemoDraftReason
    let updatedAt: Date
    let recoveryMessage: String?
    /// The note as it was when editing began. Saving moves the change from
    /// this base through what friends wrote since (design §9.8). Nil for
    /// drafts staged by builds that did not record it; those replace the
    /// text as before.
    let baseText: String?

    init(
        planID: String,
        replicaID: UUID,
        circle: SharedPlanCircleKey,
        text: String,
        generation: UInt64,
        reason: SharedPlanMemoDraftReason,
        updatedAt: Date,
        recoveryMessage: String?,
        baseText: String? = nil
    ) {
        self.planID = planID
        self.replicaID = replicaID
        self.circle = circle
        self.text = text
        self.generation = generation
        self.reason = reason
        self.updatedAt = updatedAt
        self.recoveryMessage = recoveryMessage
        self.baseText = baseText
    }

    var id: String {
        "\(planID):\(replicaID.uuidString.lowercased()):\(circle.id)"
    }

    func requiringRecovery(
        _ reason: SharedPlanMemoDraftReason,
        message: String,
        updatedAt: Date = Date()
    ) -> SharedPlanMemoDraft {
        SharedPlanMemoDraft(
            planID: planID,
            replicaID: replicaID,
            circle: circle,
            text: text,
            generation: generation,
            reason: reason,
            updatedAt: updatedAt,
            recoveryMessage: message,
            baseText: baseText
        )
    }
}

/// What a member recorded about a circle as a whole. The scenario seed
/// writes it; the board reads the same field.
enum SharedPlanMemberOutcome: String, CaseIterable, Identifiable, Sendable {
    case unavailable
    case skipped
    case deferred

    static let communicationField = "memberOutcome"

    var id: String { rawValue }
}

/// The plan projections a circle's detail page reads.
@MainActor
protocol SharedPlanProjectionSource: AnyObject {
    func editorProjection(planID: String) async throws -> SharedPlanEditorProjection
    func editorProjectionUpdates(planID: String) -> AsyncStream<UInt64>
}

extension SharedPlanStore: SharedPlanProjectionSource {}
