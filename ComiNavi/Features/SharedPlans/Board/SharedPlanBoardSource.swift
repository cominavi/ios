import Foundation

/// What the board reads from one plan document at one set of heads. The
/// document actor builds it (`SharedPlanAutomergeDocument.boardSource()`),
/// and `SharedPlanBoard` derives everything else from it synchronously.
///
/// It differs from the editor projection in three ways the design needs
/// (§9.1): a circle added twice at once carries the wants of every copy,
/// a want removed while someone edited it stays until that is settled, and
/// the semantic ledger comes in causal order with the count each
/// `need.fulfilled_quantity` write replaced.
struct SharedPlanBoardSource: Equatable, Sendable {
    let planID: String
    let comiketNo: Int
    let heads: [String]
    let circles: [Circle]
    /// Every semantic operation, oldest first in causal order.
    let ledger: [LedgerEntry]
    let conflicts: [Conflict]

    struct Circle: Equatable, Sendable {
        let key: SharedPlanCircleKey
        let presence: SharedPlanCirclePresence
        /// The root operation of every copy of the circle; more than one
        /// while two people added it at the same moment.
        let rootOperationIDs: [UUID]
        let memo: String
        /// The active wants of every copy, and removed wants that an open
        /// removal-versus-edit conflict keeps.
        let wants: [Want]
        /// Every entry, including null ones: the server counts them all
        /// toward the circle's field budget.
        let communication: [String: SharedPlanJSONValue]
    }

    struct Want: Equatable, Sendable {
        let need: SharedPlanPurchaseNeed
        let rootOperationID: UUID?
        /// Removed, and kept only while a removal-versus-edit conflict
        /// about it is open.
        let isRemovedPendingDecision: Bool
    }

    struct LedgerEntry: Equatable, Sendable {
        let operationID: UUID
        let type: SharedPlanOperationType
        let actorUserID: String
        let payload: [String: SharedPlanJSONValue]
        /// When the change was authored; set for `circle.communication.set`,
        /// whose marks show who reported them and when, and for
        /// `need.buyer_allocation`, so a decision can say when two people
        /// said they would buy.
        let timestamp: Date?
        /// For `need.fulfilled_quantity`: the bought count this write
        /// replaced, merged from its causal ancestors as Count Both does.
        let previousValue: Int?

        var wcID: Int? {
            payload["wcID"]?.integerValue.flatMap { Int(exactly: $0) }
        }

        var needID: UUID? {
            payload["needID"]?.stringValue.flatMap(UUID.init(uuidString:))
        }

        var integerValue: Int? {
            let key: String
            switch type {
            case .needFulfilledQuantity: key = "fulfilledQuantity"
            case .needWantedQuantity: key = "wantedQuantity"
            case .needBuyerAllocation: key = "quantity"
            default: return nil
            }
            return payload[key]?.integerValue.flatMap { Int(exactly: $0) }
        }
    }

    struct Conflict: Equatable, Sendable {
        let conflict: SharedPlanDocumentConflict
        /// This device authored the candidate with the greatest change hash,
        /// so it is the one that settles an automatic case (§3.6).
        let isDesignatedHere: Bool
        /// For a bought-count conflict: the value of the last assignment
        /// every candidate descends from.
        let baseValue: Int?
        /// For a parent conflict: how many nested values overlap when the
        /// oldest copy is chosen. Zero means the copies combine with no
        /// question.
        let overlappingValueCount: Int?
        /// For a removal-versus-edit conflict: what the edit was.
        let editOperationType: SharedPlanOperationType?
        /// For a parent conflict: the copy added first, which a combine
        /// keeps (§3.6).
        let oldestRootOperationID: UUID?
        /// When each candidate was written, by change hash.
        let candidateTimestamps: [String: Date]

        init(
            conflict: SharedPlanDocumentConflict,
            isDesignatedHere: Bool,
            baseValue: Int? = nil,
            overlappingValueCount: Int? = nil,
            editOperationType: SharedPlanOperationType? = nil,
            oldestRootOperationID: UUID? = nil,
            candidateTimestamps: [String: Date] = [:]
        ) {
            self.conflict = conflict
            self.isDesignatedHere = isDesignatedHere
            self.baseValue = baseValue
            self.overlappingValueCount = overlappingValueCount
            self.editOperationType = editOperationType
            self.oldestRootOperationID = oldestRootOperationID
            self.candidateTimestamps = candidateTimestamps
        }

        var wcID: Int? {
            conflict.path.count >= 2 ? Int(conflict.path[1]) : nil
        }

        var needID: UUID? {
            let path = conflict.path
            guard path.count >= 4, path[2] == "needs" else { return nil }
            return UUID(uuidString: path[3])
        }
    }

    static func empty(planID: String, comiketNo: Int) -> SharedPlanBoardSource {
        SharedPlanBoardSource(
            planID: planID,
            comiketNo: comiketNo,
            heads: [],
            circles: [],
            ledger: [],
            conflicts: []
        )
    }
}
