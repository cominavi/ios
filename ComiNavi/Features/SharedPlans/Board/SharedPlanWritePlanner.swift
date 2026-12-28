import Foundation

/// The ordered writes of one action, each with what Undo needs to take it
/// back (design §3.4, §9.7). The store runs `mutations` as one batch; when
/// a batch stops part way, `undoRecord(committed:)` covers exactly the
/// operations that were recorded.
struct SharedPlanWritePlan: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        let mutation: SharedPlanDurableMutation
        let undo: SharedPlanUndoRecord.Entry?
    }

    let circle: SharedPlanCircleKey
    var steps: [Step] = []

    var mutations: [SharedPlanDurableMutation] { steps.map(\.mutation) }
    var isEmpty: Bool { steps.isEmpty }

    func undoRecord(committed count: Int? = nil) -> SharedPlanUndoRecord {
        SharedPlanUndoRecord(
            circle: circle,
            entries: steps.prefix(count ?? steps.count).compactMap(\.undo)
        )
    }

    fileprivate mutating func append(
        _ mutation: SharedPlanDurableMutation,
        undo: SharedPlanUndoRecord.Entry?
    ) {
        steps.append(Step(mutation: mutation, undo: undo))
    }
}

/// What an action wrote, so Undo can write it back only where nobody has
/// changed it since (§3.4 "Undo").
struct SharedPlanUndoRecord: Equatable, Sendable {
    let circle: SharedPlanCircleKey
    let entries: [Entry]

    enum Entry: Equatable, Sendable {
        case wantedQuantity(needID: UUID, previous: Int, written: Int)
        case allocation(needID: UUID, buyerUserID: String, previous: Int, written: Int)
        /// Undone by the inverse change, so a purchase recorded in between survives.
        case fulfilled(needID: UUID, previous: Int, written: Int)
        case communication(key: String, previous: SharedPlanJSONValue?, written: SharedPlanJSONValue)
        /// Includes any contents retained by an earlier removal.
        case activatedCircle(previous: SharedPlanBoardSource.Circle?)
        /// A teammate may change their new want before the editor taps Undo.
        case createdNeed(SharedPlanPurchaseNeed)
        /// Undone by `need.create` on the same ID with no item details, which
        /// reactivates the want with its buyers and bought count.
        case removedNeed(SharedPlanPurchaseNeed)
        /// Name or price edited by deleting and re-creating the want.
        case editedNeed(previous: SharedPlanPurchaseNeed, writtenName: String, writtenPrice: Int?)
    }
}

/// The result of planning an Undo.
struct SharedPlanUndoPlan: Equatable, Sendable {
    var mutations: [SharedPlanDurableMutation]
    /// Something was changed by someone else since, and was left alone
    /// ("Kept Ren's later change").
    var keptLaterChanges: Bool
}

enum SharedPlanWritePlanError: Error, Equatable, Sendable {
    /// The circle is being combined; its verbs read "Combining…".
    case combining
    /// The named buyer or requester is not an active member.
    case notAnActiveMember(String)
    case needsDecision
    case disputedAllocation
    case invalidQuantity
    case invalidPrice
    /// The circle holds 60 fields; a new mark would not fit.
    case markBudgetFull
}

/// The writes of every verb in design §3.4, as pure functions of the board.
/// S2's buttons call these and hand the plan to the store's batch entry
/// point; nothing here touches the document.
enum SharedPlanWritePlanner {
    static let maximumQuantity = SharedPlanAutomergeDocument.maximumQuantity
    static let maximumPrice = 999_999

    // MARK: Wants

    /// A first copy for a teammate or for yourself, at the shared listed price.
    static func addWant(
        for requester: String,
        item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        needID: UUID = UUID()
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard requester == board.me || board.isActiveMember(requester) else {
            throw SharedPlanWritePlanError.notAnActiveMember(requester)
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        let need = SharedPlanPurchaseNeed(
            id: needID, requesterUserID: requester, itemName: item.sourceName,
            unitPrice: item.listedPrice, wantedQuantity: 1
        )
        plan.append(.createNeed(need, circle: circle.key), undo: .createdNeed(need))
        return plan
    }

    /// Release unbought claims first, newest first. Only trim purchased
    /// copies when the new total no longer has room for them.
    static func changeQuantity(
        of want: SharedPlanBoard.Want,
        to quantity: Int,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard (1...maximumQuantity).contains(quantity) else {
            throw SharedPlanWritePlanError.invalidQuantity
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        guard quantity != want.wanted else { return plan }
        guard !want.hasOpenDecision else { throw SharedPlanWritePlanError.needsDecision }
        if want.bought > quantity { appendFulfilled(&plan, want: want, to: quantity) }
        var excess = max(0, want.claimed - quantity)
        var boughtToRelease = max(0, min(want.claimed, want.bought) - quantity)
        for buyer in want.buyers.reversed() where excess > 0 {
            let purchased = min(buyer.boughtPart, boughtToRelease)
            let release = purchased + min(buyer.unbought, excess - boughtToRelease)
            boughtToRelease -= purchased
            excess -= release
            appendAllocation(
                &plan, want: want, buyer: buyer.userID,
                from: buyer.allocation, to: buyer.allocation - release
            )
        }
        plan.append(
            .setWantedQuantity(quantity, needID: want.needID, circle: circle.key),
            undo: .wantedQuantity(needID: want.needID, previous: want.wanted, written: quantity)
        )
        return plan
    }

    static func removeWant(
        _ want: SharedPlanBoard.Want,
        item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard !want.hasOpenDecision else { throw SharedPlanWritePlanError.needsDecision }
        var plan = SharedPlanWritePlan(circle: circle.key)
        appendRemoval(&plan, want: want, circle: circle)
        if item.wants.count == 1 { appendClearMarks(&plan, item: item, circle: circle) }
        return plan
    }

    static func removeForEveryone(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard !item.wants.contains(where: \.hasOpenDecision) else { throw SharedPlanWritePlanError.needsDecision }
        var plan = SharedPlanWritePlan(circle: circle.key)
        for want in item.wants { appendRemoval(&plan, want: want, circle: circle) }
        appendClearMarks(&plan, item: item, circle: circle)
        return plan
    }

    /// Each reactivation keeps its ID, requester, buyers and purchases.
    /// The store commits every pair and the matching mark changes together.
    static func editNameAndPrice(
        of item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        name: String,
        price: Int?
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard !item.wants.contains(where: \.hasOpenDecision) else { throw SharedPlanWritePlanError.needsDecision }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SharedPlanWritePlanError.invalidQuantity }
        if let price, !(0...maximumPrice).contains(price) {
            throw SharedPlanWritePlanError.invalidPrice
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        for want in item.wants where trimmed != want.itemName || price != want.unitPrice {
            let previous = need(of: want)
            appendRemoval(&plan, want: want, circle: circle)
            var edited = previous
            edited.itemName = trimmed
            edited.unitPrice = price
            plan.append(
                .createNeed(edited, circle: circle.key),
                undo: .editedNeed(previous: previous, writtenName: trimmed, writtenPrice: price)
            )
        }
        guard !plan.isEmpty else { return plan }
        let hashes = circle.itemHashes(afterEditing: item, name: trimmed, price: price)
        var fields = circle.communicationFieldCount
        var copied: Set<String> = []
        // If a price split collapses, even the destination gets a new hash.
        // Move its marks first, then fill only missing marks from the edited item.
        let sources = circle.items.filter { $0.hash != item.hash } + [item]
        for source in sources {
            guard let hash = hashes[source.hash], hash != source.hash else { continue }
            for prefix in ["so1.", "pp."] {
                let old = prefix + source.hash
                let new = prefix + hash
                guard let value = circle.communication[old], value != .null else { continue }
                // When two items join, keep a mark already on the destination.
                if (circle.communication[new] ?? .null) == .null, copied.insert(new).inserted {
                    if circle.communication[new] == nil {
                        guard fields < SharedPlanBoard.markFieldBudget else {
                            throw SharedPlanWritePlanError.markBudgetFull
                        }
                        fields += 1
                    }
                    appendCommunication(&plan, circle: circle, key: new, value: value)
                }
                appendCommunication(&plan, circle: circle, key: old, value: .null)
            }
        }
        return plan
    }

    // MARK: Claims

    /// I'll Buy: every want that needs a buyer, oldest first.
    static func claim(
        _ item: SharedPlanBoard.Item,
        for buyer: String,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard board.isActiveMember(buyer) else {
            throw SharedPlanWritePlanError.notAnActiveMember(buyer)
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        for want in item.wants where want.unclaimed > 0 {
            let current = want.allocations[buyer] ?? 0
            appendAllocation(&plan, want: want, buyer: buyer, from: current, to: current + want.unclaimed)
        }
        return plan
    }

    enum BuyerEdit {
        case set(Int)
        case adjust(by: Int)
        case move(to: String)
    }

    /// Edit one person's share of the whole item. A move names the source
    /// explicitly, even when several people are already buying it.
    static func editBuyer(
        _ buyer: String,
        _ edit: BuyerEdit,
        of item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard board.isActiveMember(buyer) else {
            throw SharedPlanWritePlanError.notAnActiveMember(buyer)
        }
        var totals = item.buyerQuantities
        let current = totals[buyer] ?? 0
        let target: String
        let quantity: Int
        switch edit {
        case let .move(destination):
            guard board.isActiveMember(destination) else {
                throw SharedPlanWritePlanError.notAnActiveMember(destination)
            }
            guard buyer != destination, current > 0 else { return SharedPlanWritePlan(circle: circle.key) }
            totals[buyer] = 0
            target = destination
            quantity = min(item.wanted, current + (totals[target] ?? 0))
        case let .set(value):
            guard (0...item.wanted).contains(value) else { throw SharedPlanWritePlanError.invalidQuantity }
            target = buyer
            quantity = value
        case let .adjust(delta):
            target = buyer
            quantity = min(item.wanted, max(0, current + delta))
        }
        guard target != buyer || quantity != current else { return SharedPlanWritePlan(circle: circle.key) }
        totals[target] = quantity

        // Increasing a share uses free copies first. When full, take from
        // the largest shares first so two + taps split 3 into 1, 1, 1.
        // Lowering a share never cancels another person's outstanding claim.
        var excess = totals.values.reduce(0, +) - item.wanted
        if excess > 0, target == buyer, quantity > current {
            var bought: [String: Int] = [:]
            for want in item.wants {
                for part in want.buyers {
                    bought[part.userID, default: 0] += part.boughtPart
                }
            }
            let others = item.buyerUserIDs.reversed().filter { $0 != buyer }
                .sorted { totals[$0, default: 0] > totals[$1, default: 0] }
            for keepBought in [true, false] {
                for other in others where excess > 0 {
                    let floor = keepBought ? bought[other] ?? 0 : 0
                    let take = min(excess, (totals[other] ?? 0) - floor)
                    totals[other, default: 0] -= take
                    excess -= take
                }
            }
        }

        var ids = item.buyerUserIDs
        if !ids.contains(target) { ids.append(target) }
        let allocations = distribute(
            totals, among: item.wants, buyers: ids, overClaimed: excess > 0,
            moving: buyer == target ? nil : (buyer, target)
        )
        var plan = SharedPlanWritePlan(circle: circle.key)
        for (index, want) in item.wants.enumerated() {
            for id in ids {
                let previous = want.allocations[id] ?? 0
                let written = allocations[index][id] ?? 0
                guard previous != written else { continue }
                // A regular register write would silently settle concurrent
                // values. Only Decide may choose between those candidates.
                guard !board.decisions.contains(where: {
                    $0.needID == want.needID && $0.kind == .allocation(buyerUserID: id)
                }) else { throw SharedPlanWritePlanError.disputedAllocation }
                appendAllocation(&plan, want: want, buyer: id, from: previous, to: written)
            }
        }
        return plan
    }

    /// Keep bought copies on their original wants, then other existing
    /// claims, oldest first. Repack overflow into free wants once the totals
    /// fit, even if a particular want was over-claimed.
    private static func distribute(
        _ totals: [String: Int],
        among wants: [SharedPlanBoard.Want],
        buyers: [String],
        overClaimed: Bool,
        moving: (from: String, to: String)?
    ) -> [[String: Int]] {
        var remaining = totals
        var room = wants.map { overClaimed ? max($0.wanted, $0.claimed) : $0.wanted }
        var allocations = wants.map { _ in [String: Int]() }
        func place(_ amount: Int, for id: String, at index: Int) {
            let limit = maximumQuantity - (allocations[index][id] ?? 0)
            let count = min(amount, limit, room[index], remaining[id] ?? 0)
            guard count > 0 else { return }
            room[index] -= count
            remaining[id, default: 0] -= count
            allocations[index][id, default: 0] += count
        }
        for bought in [true, false] {
            for (index, want) in wants.enumerated() {
                for part in want.buyers {
                    place(bought ? part.boughtPart : part.unbought, for: part.userID, at: index)
                }
            }
        }
        // A transfer follows the source's wants, even if an older want
        // has no buyer. Otherwise the wrong requester would be covered.
        if let moving {
            for (index, want) in wants.enumerated() {
                place(want.buyer(moving.from)?.allocation ?? 0, for: moving.to, at: index)
            }
        }
        // If bought copies have no active buyer, the board attributes
        // them to the next allocation on that want. Prefer slots that put
        // the buyer on To Buy, then incomplete wants, then completed ones.
        let available = wants.indices.filter { room[$0] > 0 }
        let outstanding = available.filter { room[$0] <= wants[$0].remaining }
        let partial = available.filter { wants[$0].remaining > 0 && room[$0] > wants[$0].remaining }
        let completed = available.filter { wants[$0].remaining == 0 }
        let order = outstanding + partial + completed
        for id in buyers where (remaining[id] ?? 0) > 0 {
            for index in order where room[index] > 0 {
                place(room[index], for: id, at: index)
            }
        }
        // Two overlapping shares can exceed the per-register limit on
        // transfer. Keep the excess visible on another want in that case.
        if overClaimed, let moving, (remaining[moving.to] ?? 0) > 0 {
            for index in wants.indices {
                room[index] = max(0, wants[index].wanted - (allocations[index][moving.to] ?? 0))
                place(room[index], for: moving.to, at: index)
            }
        }
        return allocations
    }

    /// I Can't Get My Items Here: release your unbought copies in one batch.
    static func cantGetHere(
        _ circle: SharedPlanBoard.Circle,
        me: String
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        var plan = SharedPlanWritePlan(circle: circle.key)
        for item in circle.items { appendStopBuying(&plan, item: item, me: me) }
        return plan
    }

    /// Over-claimed want: `keeping` stays the buyer and the others come
    /// down to what they have bought.
    static func keepBuyer(
        _ keeping: String,
        of want: SharedPlanBoard.Want,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        var plan = SharedPlanWritePlan(circle: circle.key)
        for buyer in want.buyers where buyer.userID != keeping && buyer.allocation > buyer.boughtPart {
            appendAllocation(
                &plan, want: want, buyer: buyer.userID,
                from: buyer.allocation, to: buyer.boughtPart
            )
        }
        return plan
    }

    // MARK: Bought

    /// How many copies the tick can record for you without asking
    /// (`own + unclaimed`), and how many others are buying.
    struct BoughtCapacity: Equatable, Sendable {
        let ownUnbought: Int
        let unclaimed: Int
        let othersUnbought: Int
        /// Other buyers with an unbought part, oldest want first.
        let otherBuyerUserIDs: [String]

        /// `p` in §3.4.
        var withoutAsking: Int { ownUnbought + unclaimed }
        var needsTakeoverConfirmation: Bool { withoutAsking == 0 && othersUnbought > 0 }
    }

    static func boughtCapacity(
        _ item: SharedPlanBoard.Item,
        me: String
    ) -> BoughtCapacity {
        var others: [String] = []
        var othersUnbought = 0
        var ownUnbought = 0
        var unclaimed = 0
        for want in item.wants {
            let room = want.remaining
            let own = min(want.buyer(me)?.unbought ?? 0, room)
            ownUnbought += own
            unclaimed += min(want.unclaimed, room - own)
            for buyer in want.buyers where buyer.userID != me && buyer.unbought > 0 {
                othersUnbought += buyer.unbought
                if !others.contains(buyer.userID) { others.append(buyer.userID) }
            }
        }
        return BoughtCapacity(
            ownUnbought: ownUnbought,
            unclaimed: unclaimed,
            othersUnbought: othersUnbought,
            otherBuyerUserIDs: others
        )
    }

    /// What a tap on the tick asks before it records (§3.4 "Bought"). It
    /// asks at most one question, so the count is part of the confirmation
    /// instead of a second alert after it.
    enum TickQuestion: Equatable, Sendable {
        enum Reason: Equatable, Sendable {
            /// Your own part is 2 or more: "How many did you buy?"
            case count
            /// Someone else is buying it: "Hina is buying this."
            case takingOver(from: [String])
            /// The ledger cannot place a copy between these buyers.
            case unclear(buyers: [String])
        }

        /// Nothing the tick can record for you.
        case nothing
        /// One copy of your own part: recorded at once.
        case record
        /// One alert offering 1 … `upTo` copies.
        case ask(Reason, upTo: Int, takingOver: Bool)
    }

    static func tickQuestion(_ item: SharedPlanBoard.Item, me: String) -> TickQuestion {
        let capacity = boughtCapacity(item, me: me)
        if capacity.needsTakeoverConfirmation {
            return .ask(.takingOver(from: capacity.otherBuyerUserIDs), upTo: capacity.othersUnbought, takingOver: true)
        }
        guard capacity.withoutAsking > 0 else { return .nothing }
        if item.wants.contains(where: \.isAttributionUnclear) {
            var buyers: [String] = []
            for buyer in item.wants.flatMap(\.buyers) where !buyers.contains(buyer.userID) {
                buyers.append(buyer.userID)
            }
            return .ask(.unclear(buyers: buyers), upTo: capacity.withoutAsking, takingOver: false)
        }
        if capacity.withoutAsking == 1 { return .record }
        return .ask(.count, upTo: capacity.withoutAsking, takingOver: false)
    }

    /// The counts the alert offers as buttons, most first: every count up
    /// to 4 ("All 3", "2", "1"); above that "All 12" and "1", and the alert
    /// takes any other number in a field (§3.4).
    static func countChoices(upTo part: Int) -> (counts: [Int], asksForNumber: Bool) {
        guard part >= 1 else { return ([], false) }
        if part <= 4 { return (Array(stride(from: part, through: 1, by: -1)), false) }
        return ([part, 1], true)
    }

    /// Bought: records `quantity` copies as bought by you, filling (1) your
    /// own unbought claims, (2) wants nobody claimed, then (3), only when
    /// `takingOver` after the confirmation, others' claims; oldest want
    /// first in each step. Your allocation rises to cover what you bought,
    /// and in step 3 the other buyer's allocation falls by the same amount.
    static func markBought(
        _ item: SharedPlanBoard.Item,
        quantity: Int,
        takingOver: Bool,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        me: String
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard quantity > 0 else { throw SharedPlanWritePlanError.invalidQuantity }

        struct Running {
            let want: SharedPlanBoard.Want
            var allocations: [String: Int]
            var boughtParts: [String: Int]
            var bought: Int
            var unclaimed: Int
        }
        var running = item.wants.map { want in
            Running(
                want: want,
                allocations: want.allocations,
                boughtParts: Dictionary(
                    uniqueKeysWithValues: want.buyers.map { ($0.userID, $0.boughtPart) }
                ),
                bought: want.bought,
                unclaimed: want.unclaimed
            )
        }
        var touched: [Int] = []
        var remaining = quantity

        func record(_ index: Int, take: Int, from other: String?) {
            guard take > 0 else { return }
            var state = running[index]
            let myPart = state.boughtParts[me] ?? 0
            let myAllocation = state.allocations[me] ?? 0
            if myAllocation < myPart + take {
                state.allocations[me] = myPart + take
            }
            if let other, board.isActiveMember(other) {
                state.allocations[other] = max(
                    state.boughtParts[other] ?? 0,
                    (state.allocations[other] ?? 0) - take
                )
            }
            state.boughtParts[me] = myPart + take
            state.bought += take
            running[index] = state
            remaining -= take
            if !touched.contains(index) { touched.append(index) }
        }

        // (1) Your own unbought claims.
        for index in running.indices where remaining > 0 {
            let state = running[index]
            let own = max(0, (state.allocations[me] ?? 0) - (state.boughtParts[me] ?? 0))
            record(index, take: min(remaining, own, state.want.wanted - state.bought), from: nil)
        }
        // (2) Wants nobody claimed.
        for index in running.indices where remaining > 0 {
            let state = running[index]
            let take = min(remaining, state.unclaimed, state.want.wanted - state.bought)
            running[index].unclaimed -= max(0, take)
            record(index, take: take, from: nil)
        }
        // (3) Others' claims, only after the confirmation.
        if takingOver {
            for index in running.indices where remaining > 0 {
                for buyer in running[index].want.buyers where buyer.userID != me && remaining > 0 {
                    let state = running[index]
                    let unbought = max(
                        0,
                        (state.allocations[buyer.userID] ?? 0) - (state.boughtParts[buyer.userID] ?? 0)
                    )
                    record(
                        index,
                        take: min(remaining, unbought, state.want.wanted - state.bought),
                        from: buyer.userID
                    )
                }
            }
        }

        var plan = SharedPlanWritePlan(circle: circle.key)
        for index in touched {
            let state = running[index]
            let want = state.want
            let mine = want.allocations[me] ?? 0
            if (state.allocations[me] ?? 0) > mine {
                appendAllocation(&plan, want: want, buyer: me, from: mine, to: state.allocations[me] ?? 0)
            }
            for buyer in want.buyers where buyer.userID != me
                && (state.allocations[buyer.userID] ?? 0) != buyer.allocation
            {
                appendAllocation(
                    &plan, want: want, buyer: buyer.userID,
                    from: buyer.allocation, to: state.allocations[buyer.userID] ?? 0
                )
            }
            appendFulfilled(&plan, want: want, to: state.bought)
        }
        return plan
    }

    /// Not Bought: takes back the copies attributed to `buyer` (yourself, or
    /// someone else after the confirmation). Their claim stays.
    static func notBought(
        _ item: SharedPlanBoard.Item,
        boughtBy buyer: String,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        var plan = SharedPlanWritePlan(circle: circle.key)
        for want in item.wants {
            let part = want.buyer(buyer)?.boughtPart
                ?? (want.unattributedBoughtByUserIDs.contains(buyer) ? want.bought : 0)
            guard part > 0 else { continue }
            appendFulfilled(&plan, want: want, to: max(0, want.bought - part))
        }
        return plan
    }

    /// Correct Bought Count: one want's bought count, by anyone.
    static func correctBoughtCount(
        of want: SharedPlanBoard.Want,
        to quantity: Int,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard !want.hasOpenDecision else { throw SharedPlanWritePlanError.needsDecision }
        guard (0...want.wanted).contains(quantity) else {
            throw SharedPlanWritePlanError.invalidQuantity
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        appendFulfilled(&plan, want: want, to: quantity)
        return plan
    }

    /// Settles "How many were bought?" with `quantity` (Count Both). The
    /// write depends on every candidate, so it closes the conflict even when
    /// the value is unchanged. It has no Undo: Undo could write back only
    /// one of the values written at once, which drops the other person's
    /// purchase (§5.7).
    static func settleBoughtCount(
        of want: SharedPlanBoard.Want,
        to quantity: Int,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        guard (0...maximumQuantity).contains(quantity) else {
            throw SharedPlanWritePlanError.invalidQuantity
        }
        var plan = SharedPlanWritePlan(circle: circle.key)
        plan.append(
            .setFulfilledQuantity(quantity, needID: want.needID, circle: circle.key),
            undo: nil
        )
        return plan
    }

    // MARK: Marks (§3.5)

    static func setSoldOut(
        _ item: SharedPlanBoard.Item,
        _ soldOut: Bool,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try mark(item.soldOutKey, soldOut ? .boolean(true) : .null, in: circle)
    }

    static func setEverythingSoldOut(
        _ soldOut: Bool,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try mark("memberOutcome", soldOut ? .string("unavailable") : .null, in: circle)
    }

    static func setPricePaid(
        _ item: SharedPlanBoard.Item,
        yen: Int?,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        if let yen, !(1...maximumPrice).contains(yen) {
            throw SharedPlanWritePlanError.invalidPrice
        }
        return try mark(item.pricePaidKey, yen.map { .integer(Int64($0)) } ?? .null, in: circle)
    }

    private static func mark(
        _ key: String,
        _ value: SharedPlanJSONValue,
        in circle: SharedPlanBoard.Circle
    ) throws -> SharedPlanWritePlan {
        try requireEditable(circle)
        var plan = SharedPlanWritePlan(circle: circle.key)
        if circle.communication[key] == nil {
            guard value != .null else { return plan }
            guard circle.canAddMark else { throw SharedPlanWritePlanError.markBudgetFull }
        }
        appendCommunication(&plan, circle: circle, key: key, value: value)
        return plan
    }

    // MARK: Adding circles (§5.8, §5.9)

    /// One `circle.presence` operation for each circle that is not in the
    /// plan yet, in the order given and each once, then the first want, if
    /// any, at its circle. The store runs them as one batch.
    static func addCircles(
        _ keys: [SharedPlanCircleKey],
        inPlan: Set<SharedPlanCircleKey>,
        wanting need: SharedPlanPurchaseNeed? = nil,
        at needCircle: SharedPlanCircleKey? = nil
    ) -> [SharedPlanDurableMutation] {
        var seen = inPlan
        var mutations: [SharedPlanDurableMutation] = []
        var ordered = keys
        if let needCircle { ordered.append(needCircle) }
        for key in ordered where seen.insert(key).inserted {
            mutations.append(.setCirclePresence(key, .active))
        }
        if let need, let needCircle {
            mutations.append(.createNeed(need, circle: needCircle))
        }
        return mutations
    }

    // MARK: Undo

    /// Writes each register back only if it still holds what the action
    /// wrote; bought counts take the inverse change; removed wants come
    /// back by reactivation.
    static func undo(
        _ record: SharedPlanUndoRecord,
        board: SharedPlanBoard
    ) -> SharedPlanUndoPlan {
        let key = record.circle
        let circle = board.circle(key.wcID)
        let wants = Dictionary(
            uniqueKeysWithValues: (circle?.items.flatMap(\.wants) ?? []).map { ($0.needID, $0) }
        )
        var result = SharedPlanUndoPlan(mutations: [], keptLaterChanges: false)
        // Equal visible values can represent independent purchases. Undo
        // cannot settle an open decision, even by writing its old value.
        let conflicts = (board.decisions.compactMap(\.conflict) + board.automaticResolutions.map(\.conflict))
            .filter { $0.path.starts(with: ["circles", String(key.wcID)]) }
        guard let circle, !circle.isCombining, !circle.isRemovedPendingDecision,
              !conflicts.contains(where: { $0.path.count <= 3 })
        else { return SharedPlanUndoPlan(mutations: [], keptLaterChanges: !record.entries.isEmpty) }
        var disputed: [UUID: [[String]]] = [:]
        for conflict in conflicts {
            let path = conflict.path
            guard path.count >= 4, path[2] == "needs", let id = UUID(uuidString: path[3]) else { continue }
            disputed[id, default: []].append(Array(path.dropFirst(4)))
        }
        var handledNeeds: Set<UUID> = []

        for entry in record.entries.reversed() {
            switch entry {
            case let .wantedQuantity(needID, previous, written):
                guard disputed[needID] == nil, let want = wants[needID], want.wanted == written else {
                    result.keptLaterChanges = true
                    continue
                }
                result.mutations.append(.setWantedQuantity(previous, needID: needID, circle: key))

            case let .allocation(needID, buyer, previous, written):
                // Another buyer's register is independent of this one.
                let blocked = disputed[needID]?.contains { field in
                    field.count != 2 || field[0] != "buyerAllocations" || field[1] == buyer
                } ?? false
                guard !blocked, let want = wants[needID],
                      (want.allocations[buyer] ?? 0) == written
                else {
                    result.keptLaterChanges = true
                    continue
                }
                guard board.isActiveMember(buyer) || board.me == buyer else {
                    result.keptLaterChanges = true
                    continue
                }
                result.mutations.append(
                    .setBuyerAllocation(previous, buyerUserID: buyer, needID: needID, circle: key)
                )

            case let .fulfilled(needID, previous, written):
                guard disputed[needID] == nil, let want = wants[needID] else {
                    result.keptLaterChanges = true
                    continue
                }
                if want.bought != written { result.keptLaterChanges = true }
                let inverse = max(0, want.bought - (written - previous))
                guard inverse != want.bought else { continue }
                result.mutations.append(.setFulfilledQuantity(inverse, needID: needID, circle: key))

            case let .communication(field, previous, written):
                guard circle.communication[field] == written,
                      !conflicts.contains(where: { $0.path.suffix(2) == ["communicationState", field] })
                else {
                    result.keptLaterChanges = true
                    continue
                }
                result.mutations.append(
                    .setCommunication(previous ?? .null, key: field, circle: key)
                )

            case let .activatedCircle(previous):
                // The want comes first in reverse order. Restore the old
                // removal only if everything else is as we found it.
                let remaining = wants.filter { id, _ in
                    !result.mutations.contains(.deleteNeed(id, circle: key))
                }
                let retained = previous?.wants ?? []
                guard conflicts.isEmpty, circle.memo == (previous?.memo ?? ""),
                      circle.communication == (previous?.communication ?? [:]),
                      remaining.count == retained.count,
                      retained.allSatisfy({ remaining[$0.need.id].map(need(of:)) == $0.need })
                else {
                    result.keptLaterChanges = true
                    continue
                }
                result.mutations.append(.setCirclePresence(key, .removed))

            case let .createdNeed(created):
                let needID = created.id
                guard let want = wants[needID] else { continue }
                guard disputed[needID] == nil, need(of: want) == created else {
                    result.keptLaterChanges = true
                    continue
                }
                result.mutations.append(.deleteNeed(needID, circle: key))

            case let .editedNeed(previous, writtenName, writtenPrice):
                handledNeeds.insert(previous.id)
                guard disputed[previous.id] == nil, let want = wants[previous.id],
                      want.itemName == writtenName,
                      want.unitPrice == writtenPrice
                else {
                    result.keptLaterChanges = true
                    continue
                }
                var restored = need(of: want)
                restored.itemName = previous.itemName
                restored.unitPrice = previous.unitPrice
                result.mutations.append(.deleteNeed(want.needID, circle: key))
                result.mutations.append(.createNeed(restored, circle: key))

            case let .removedNeed(previous):
                guard !handledNeeds.contains(previous.id) else { continue }
                // Presence-only Undo also restores a former member's want.
                // The store verifies its requester against the retained need.
                guard disputed[previous.id] == nil, wants[previous.id] == nil else {
                    result.keptLaterChanges = true
                    continue
                }
                var reactivation = previous
                reactivation.itemName = ""
                reactivation.unitPrice = nil
                result.mutations.append(.createNeed(reactivation, circle: key))
            }
        }
        return result
    }

    // MARK: Helpers

    private static func requireEditable(_ circle: SharedPlanBoard.Circle) throws {
        guard !circle.isCombining else { throw SharedPlanWritePlanError.combining }
    }

    private static func need(of want: SharedPlanBoard.Want) -> SharedPlanPurchaseNeed {
        SharedPlanPurchaseNeed(
            id: want.needID,
            requesterUserID: want.requesterUserID,
            itemName: want.itemName,
            unitPrice: want.unitPrice,
            wantedQuantity: want.wanted,
            buyerAllocations: want.allocations,
            fulfilledQuantity: want.bought
        )
    }

    private static func appendAllocation(
        _ plan: inout SharedPlanWritePlan,
        want: SharedPlanBoard.Want,
        buyer: String,
        from previous: Int,
        to written: Int
    ) {
        guard previous != written else { return }
        plan.append(
            .setBuyerAllocation(written, buyerUserID: buyer, needID: want.needID, circle: plan.circle),
            undo: .allocation(needID: want.needID, buyerUserID: buyer, previous: previous, written: written)
        )
    }

    private static func appendFulfilled(
        _ plan: inout SharedPlanWritePlan,
        want: SharedPlanBoard.Want,
        to written: Int
    ) {
        guard want.bought != written else { return }
        plan.append(
            .setFulfilledQuantity(written, needID: want.needID, circle: plan.circle),
            undo: .fulfilled(needID: want.needID, previous: want.bought, written: written)
        )
    }

    private static func appendCommunication(
        _ plan: inout SharedPlanWritePlan,
        circle: SharedPlanBoard.Circle,
        key: String,
        value: SharedPlanJSONValue
    ) {
        let previous = circle.communication[key]
        guard previous != value else { return }
        plan.append(
            .setCommunication(value, key: key, circle: circle.key),
            undo: .communication(key: key, previous: previous, written: value)
        )
    }

    private static func appendRemoval(
        _ plan: inout SharedPlanWritePlan,
        want: SharedPlanBoard.Want,
        circle: SharedPlanBoard.Circle
    ) {
        plan.append(.deleteNeed(want.needID, circle: circle.key), undo: .removedNeed(need(of: want)))
    }

    private static func appendClearMarks(
        _ plan: inout SharedPlanWritePlan,
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle
    ) {
        for key in [item.soldOutKey, item.pricePaidKey] {
            guard let value = circle.communication[key], value != .null else { continue }
            appendCommunication(&plan, circle: circle, key: key, value: .null)
        }
    }

    private static func appendStopBuying(
        _ plan: inout SharedPlanWritePlan,
        item: SharedPlanBoard.Item,
        me: String
    ) {
        for want in item.wants {
            guard let mine = want.buyer(me), mine.allocation > mine.boughtPart else { continue }
            appendAllocation(&plan, want: want, buyer: me, from: mine.allocation, to: mine.boughtPart)
        }
    }
}

extension SharedPlanDurableMutation {
    /// The circle every mutation writes to.
    var circleKey: SharedPlanCircleKey {
        switch self {
        case let .setCirclePresence(key, _): key
        case let .replaceMemo(_, circle): circle
        case let .spliceMemo(circle, _, _, _): circle
        case let .createNeed(_, circle): circle
        case let .setPurchaseNeed(_, circle): circle
        case let .deleteNeed(_, circle): circle
        case let .setWantedQuantity(_, _, circle): circle
        case let .setBuyerAllocation(_, _, _, circle): circle
        case let .setFulfilledQuantity(_, _, circle): circle
        case let .setCommunication(_, _, circle): circle
        case let .resolveCircleParent(circle, _, _, _): circle
        case let .resolveNeedParent(_, circle, _, _, _): circle
        }
    }

    /// The buyer an allocation write names, which must be an active member.
    var namedBuyerUserID: String? {
        if case let .setBuyerAllocation(_, buyer, _, _) = self { return buyer }
        return nil
    }
}
