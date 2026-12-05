import Foundation

/// One question the Decide sheet can ask: a disagreement only a person can
/// settle, or an automatic case nobody settled within ten minutes (§3.6).
enum SharedPlanOpenDecision: Equatable, Identifiable, Sendable {
    case person(SharedPlanBoard.Decision)
    case automatic(SharedPlanBoard.AutomaticResolution)

    var id: String {
        switch self {
        case .person(let decision): decision.id
        case .automatic(let resolution): resolution.id
        }
    }

    var wcID: Int? {
        switch self {
        case .person(let decision): decision.wcID
        case .automatic(let resolution): resolution.wcID
        }
    }

    var needID: UUID? {
        switch self {
        case .person(let decision): decision.needID
        case .automatic(let resolution): resolution.needID
        }
    }

    /// The item it is about, if it is about one.
    func itemHash(in board: SharedPlanBoard) -> String? {
        if case .person(let decision) = self, let hash = decision.itemHash { return hash }
        guard let wcID, let needID else { return nil }
        return board.circle(wcID)?.items.first { $0.wants.contains { $0.needID == needID } }?.hash
    }

    /// Every open question for a person, oldest first: the board's
    /// decisions, then the automatic cases the resolver gave up waiting on.
    static func all(
        in board: SharedPlanBoard,
        unsettledConflictIDs: Set<String>
    ) -> [SharedPlanOpenDecision] {
        board.decisions.map(SharedPlanOpenDecision.person)
            + board.automaticResolutions
                .filter { unsettledConflictIDs.contains($0.id) }
                .map(SharedPlanOpenDecision.automatic)
    }
}

extension SharedPlanPlanModel {
    /// Every open question for a person in this plan (§3.6).
    var openDecisions: [SharedPlanOpenDecision] {
        guard let board else { return [] }
        return SharedPlanOpenDecision.all(
            in: board,
            unsettledConflictIDs: store.automaticResolver.unsettledConflictIDs[planID] ?? []
        )
    }

    /// The first open question about this item.
    func openDecision(wcID: Int, hash: String) -> SharedPlanOpenDecision? {
        guard let board else { return nil }
        return openDecisions.first { $0.wcID == wcID && $0.itemHash(in: board) == hash }
    }

    /// The names the Decide sheet's question uses.
    func decisionSubject(_ decision: SharedPlanOpenDecision) -> SharedPlanDecisionPrompt.Subject {
        let circleName = decision.wcID.map(circleName) ?? ""
        guard let board, let wcID = decision.wcID else {
            return .init(itemName: nil, circleName: circleName)
        }
        var itemName = decision.itemHash(in: board).flatMap { board.item(wcID: wcID, hash: $0)?.name }
        if itemName == nil, let needID = decision.needID {
            itemName = board.circle(wcID)?.items.flatMap(\.wants).first { $0.needID == needID }?.itemName
        }
        if case .person(let person) = decision, case .soldOut(let key) = person.kind, key == "memberOutcome" {
            itemName = nil
        }
        if case .person(let person) = decision, case .addedTwice = person.kind, decision.needID == nil {
            itemName = nil
        }
        if case .automatic(let resolution) = decision, resolution.kind == .combine, decision.needID == nil {
            itemName = nil
        }
        return .init(itemName: itemName, circleName: circleName)
    }

    /// The prompt for a question, or nil when it is no longer open.
    func prompt(
        for decision: SharedPlanOpenDecision,
        nestedConflicts: [SharedPlanDocumentConflict] = []
    ) -> SharedPlanDecisionPrompt? {
        guard let board else { return nil }
        let subject = decisionSubject(decision)
        switch decision {
        case .person(let person):
            return SharedPlanDecisionPrompt.make(
                person,
                board: board,
                subject: subject,
                nestedConflicts: nestedConflicts
            )
        case .automatic(let resolution):
            return SharedPlanDecisionPrompt.make(resolution, board: board, subject: subject)
        }
    }
}
