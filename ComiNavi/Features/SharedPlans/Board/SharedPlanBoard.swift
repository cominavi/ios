import Foundation

/// Where a circle stands on the walking route (design §3.7): day, hall
/// area in catalog order, block in catalog order, then the space.
struct SharedPlanBoardPlace: Comparable, Hashable, Sendable {
    let day: Int
    let areaOrder: Int
    let blockOrder: Int
    let spaceNo: Int
    /// 0 for "a", 1 for "b".
    let spaceNoSub: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.day, lhs.areaOrder, lhs.blockOrder, lhs.spaceNo, lhs.spaceNoSub)
            < (rhs.day, rhs.areaOrder, rhs.blockOrder, rhs.spaceNo, rhs.spaceNoSub)
    }
}

/// The synchronous read model of one plan (design §9.1): circles in walking
/// order, items grouped from wants (§3.1), buyers and bought copies (§3.2),
/// the status line (§3.3), marks (§3.5), decisions (§3.6), member identity
/// (§3.8) and lens membership (§5.2.3).
///
/// It is a pure function of a `SharedPlanBoardSource`, the member list, who
/// is looking and where each circle stands. `SharedPlanBoardBuilder` keeps
/// the circles that did not change between two builds.
struct SharedPlanBoard: Equatable, Sendable {
    let planID: String
    let heads: [String]
    let me: String?
    let members: [String: Member]
    let circles: [Circle]
    /// Questions for a person, oldest first.
    let decisions: [Decision]
    /// Conflicts one device settles with no question (§3.6).
    let automaticResolutions: [AutomaticResolution]
    let counts: LensCounts

    /// A circle may hold this many communication fields before new marks
    /// are refused; the server's hard limit is 64 and fields are never freed.
    static let markFieldBudget = 60

    enum Lens: String, CaseIterable, Hashable, Sendable {
        case all
        case toBuy
        case needsBuyer
    }

    struct LensCounts: Equatable, Sendable {
        let all: Int
        let toBuy: Int
        let needsBuyer: Int

        func count(for lens: Lens) -> Int {
            switch lens {
            case .all: all
            case .toBuy: toBuy
            case .needsBuyer: needsBuyer
            }
        }
    }

    struct Member: Equatable, Sendable, Identifiable {
        var id: String { userID }
        let userID: String
        let displayName: String
        let avatarURL: URL?
        let isActive: Bool
        let colorIndex: Int
        let monogram: String

        /// Every member with their colour and monogram (§3.8), by user ID.
        static func identities(of members: [SharedPlanMember]) -> [String: Member] {
            let colors = SharedPlanMemberIdentity.colorIndices(members: members)
            let monograms = SharedPlanMemberIdentity.monograms(members: members)
            var result: [String: Member] = [:]
            for member in members {
                result[member.userID] = Member(
                    userID: member.userID,
                    displayName: member.displayName,
                    avatarURL: member.avatarURL,
                    isActive: member.membershipStatus == .active,
                    colorIndex: colors[member.userID] ?? 0,
                    monogram: monograms[member.userID] ?? ""
                )
            }
            return result
        }
    }

    struct Mark: Equatable, Sendable {
        let reporterUserID: String?
        let reportedAt: Date?
    }

    struct PriceMark: Equatable, Sendable {
        let yen: Int
        let reporterUserID: String?
        let reportedAt: Date?
    }

    struct Circle: Equatable, Sendable, Identifiable {
        var id: Int { key.wcID }
        let key: SharedPlanCircleKey
        let place: SharedPlanBoardPlace?
        let memo: String
        let items: [Item]
        /// Two copies of the circle exist (added twice at once) until a
        /// `circle.resolve_parent` combines them; verbs read "Combining…".
        let isCombining: Bool
        /// Removed while someone edited it; shown until that is settled.
        let isRemovedPendingDecision: Bool
        /// `memberOutcome` is "unavailable": everything here is sold out.
        let soldOut: Mark?
        /// Every communication field, null ones included.
        let communicationFieldCount: Int
        let communication: [String: SharedPlanJSONValue]

        var canAddMark: Bool { communicationFieldCount < SharedPlanBoard.markFieldBudget }

        /// Renaming can also split a different item by price, or leave a
        /// former price group on its own. Its marks need to follow it too.
        func itemHashes(afterEditing edited: Item, name: String, price: Int?) -> [String: String] {
            let newKey = SharedPlanItemKey.key(for: name)
            let affected = items.filter { $0.key == edited.key || $0.key == newKey }
            let groups = Dictionary(grouping: affected) { $0.hash == edited.hash ? newKey : $0.key }
            var hashes: [String: String] = [:]
            for (key, group) in groups {
                let prices = group.map { $0.hash == edited.hash ? price : $0.listedPrice }
                let split = SharedPlanItemKey.PriceSplit(prices)
                for (item, listedPrice) in zip(group, prices) {
                    hashes[item.hash] = SharedPlanItemKey.hash(key: key, splitPrice: split.price(for: listedPrice))
                }
            }
            return hashes
        }

        func items(in lens: Lens) -> [Item] {
            lens == .all ? items : items.filter { $0.lenses.contains(lens) }
        }
    }

    struct Item: Equatable, Sendable, Identifiable {
        var id: String { hash }
        let hash: String
        let key: String
        /// Set when wants under this key carry two or more prices and this
        /// item is the one at this price.
        let splitPrice: Int?
        /// The oldest want's name, full-width ASCII folded for display.
        let name: String
        /// The exact name of the oldest want, which Me Too copies.
        let sourceName: String
        /// The one price on its wants, if there is exactly one.
        let listedPrice: Int?
        /// Oldest first.
        let wants: [Want]
        let wanted: Int
        let bought: Int
        /// Active buyers of any want, in the order their claims began.
        let buyerUserIDs: [String]
        let status: Status
        let soldOut: Mark?
        let pricePaid: PriceMark?
        /// The lenses this item is in for the person looking.
        let lenses: Set<Lens>
        let hasOpenDecision: Bool

        /// The price paid when someone recorded one, otherwise the listed price.
        var price: Int? { pricePaid?.yen ?? listedPrice }
        var soldOutKey: String { "so1.\(hash)" }
        var pricePaidKey: String { "pp.\(hash)" }
        /// Active claims across all wants, including already bought copies.
        var buyerQuantities: [String: Int] {
            var quantities: [String: Int] = [:]
            for want in wants {
                for buyer in want.buyers {
                    quantities[buyer.userID, default: 0] += buyer.allocation
                }
            }
            return quantities
        }

        var wantsNeedingBuyer: [Want] { wants.filter { $0.unclaimed > 0 } }
    }

    struct Want: Equatable, Sendable, Identifiable {
        var id: UUID { needID }
        let needID: UUID
        let requesterUserID: String
        let itemName: String
        let unitPrice: Int?
        let wanted: Int
        let bought: Int
        /// Active members with a positive allocation, in the order their
        /// claims began.
        let buyers: [Buyer]
        /// Allocations held by members who left; they count for nothing.
        let departedClaims: [String: Int]
        /// The raw allocation map, for writes that must name every key.
        let allocations: [String: Int]
        /// Bought copies that no buyer's claim explains, by who wrote them.
        let unattributedBoughtByUserIDs: [String]
        /// The ledger cannot say whose copy one of the bought ones is.
        let isAttributionUnclear: Bool
        let isRemovedPendingDecision: Bool
        let hasOpenDecision: Bool
        /// Position of its `need.create` in the ledger, for "oldest first".
        let order: Int

        var claimed: Int { buyers.reduce(0) { $0 + $1.allocation } }
        var unclaimed: Int { max(0, wanted - max(claimed, bought)) }
        var isOverClaimed: Bool { claimed > wanted && buyers.count >= 2 }
        var remaining: Int { max(0, wanted - bought) }

        func buyer(_ userID: String) -> Buyer? { buyers.first { $0.userID == userID } }
    }

    struct Buyer: Equatable, Sendable {
        let userID: String
        let allocation: Int
        /// Copies of this want attributed to this buyer (§3.2).
        let boughtPart: Int
        /// Who put it on this buyer's list, when that was someone else.
        let assignedByUserID: String?

        var unbought: Int { max(0, allocation - boughtPart) }
    }

    /// The last line of an item row; rules in §3.3, first match wins.
    enum Status: Equatable, Sendable {
        /// Rule 1. For an over-claimed want, the buyers who both claimed it.
        case needsDecision(overClaimedBuyers: [String])
        /// Rule 2.
        case soldOut(reporterUserID: String?, bought: Int, wanted: Int, wholeCircle: Bool)
        /// Rule 3. Empty when nobody's copy can be named.
        case bought(byUserIDs: [String])
        /// Rule 4. The buyers who still have copies to buy, so someone who
        /// has finished is not named as buying; every buyer while it is
        /// unclear whose copy was bought.
        case buying(buyerUserIDs: [String], bought: Int, wanted: Int)
        /// Rule 5.
        case needsBuyer(NeedsBuyer)
    }

    enum NeedsBuyer: Equatable, Sendable {
        /// No want is covered.
        case nobody
        /// These requesters' wants need a buyer; others are covered.
        case forRequesters([String])
        /// A want's buyer left the plan.
        case buyerLeft(String)
    }

    struct Decision: Equatable, Sendable, Identifiable {
        let id: String
        let kind: Kind
        let wcID: Int
        let needID: UUID?
        let itemHash: String?
        /// The conflict to resolve, or nil for an over-claimed want, which
        /// is answered by lowering allocations.
        let conflict: SharedPlanDocumentConflict?
        /// Ledger order of the newest candidate, so the oldest question
        /// comes first.
        let order: Int
        /// When the disagreement happened: the newest candidate, or the
        /// newest claim of an over-claimed want.
        let happenedAt: Date?
        /// For a circle or want added twice: the copy added first, which
        /// the answer keeps.
        let oldestRootOperationID: UUID?

        enum Kind: Equatable, Sendable {
            case overClaimed(buyerUserIDs: [String])
            /// `base + Σ(candidate − base)` is the "Count Both" answer.
            case boughtCount(base: Int, countBoth: Int)
            case wantedCount
            case allocation(buyerUserID: String)
            case soldOut(key: String)
            case pricePaid(key: String)
            /// Added twice with values that overlap; one question per value.
            case addedTwice(overlappingValueCount: Int?)
            /// Any other register written twice with different values.
            case otherValue(path: [String])
        }
    }

    struct AutomaticResolution: Equatable, Sendable, Identifiable {
        var id: String { conflict.conflictID }
        let kind: Kind
        let conflict: SharedPlanDocumentConflict
        let wcID: Int?
        let needID: UUID?
        /// This device settles it (§3.6).
        let isDesignatedHere: Bool
        /// For a combine: the copy added first, which the combine keeps.
        let oldestRootOperationID: UUID?
        let happenedAt: Date?

        enum Kind: Equatable, Sendable {
            /// The same value written twice; an equal write closes it.
            case equalValues
            /// Added twice with nothing overlapping; combine the copies.
            case combine
            /// Removed while someone bought or added a want; keep it.
            case keep
            /// Removed while someone claimed or changed something; removal stands.
            case removalStands
        }
    }

    func circle(_ wcID: Int) -> Circle? { circles.first { $0.key.wcID == wcID } }

    func item(wcID: Int, hash: String) -> Item? {
        circle(wcID)?.items.first { $0.hash == hash }
    }

    func circles(in lens: Lens) -> [Circle] {
        lens == .all ? circles : circles.filter { !$0.items(in: lens).isEmpty }
    }

    func member(_ userID: String) -> Member? { members[userID] }

    /// The same stable order in the requester picker and the buyer controls.
    var activeMembers: [Member] {
        members.values.filter(\.isActive).sorted {
            ($0.userID == me ? 0 : 1, $0.colorIndex, $0.userID)
                < ($1.userID == me ? 0 : 1, $1.colorIndex, $1.userID)
        }
    }

    func isActiveMember(_ userID: String) -> Bool { members[userID]?.isActive == true }

    static func make(
        source: SharedPlanBoardSource,
        members: [SharedPlanMember],
        me: String?,
        places: [Int: SharedPlanBoardPlace] = [:]
    ) -> SharedPlanBoard {
        let builder = SharedPlanBoardBuilder()
        return builder.build(source: source, members: members, me: me, places: places)
    }
}

/// Builds boards and keeps each circle's result until that circle's inputs
/// change, so one friend's tick rebuilds one circle, not the plan.
final class SharedPlanBoardBuilder {
    private var cache: [Int: (input: CircleInput, output: SharedPlanBoard.Circle)] = [:]
    private var cachedMembers: [SharedPlanMember] = []
    private var cachedMe: String?

    func build(
        source: SharedPlanBoardSource,
        members: [SharedPlanMember],
        me: String?,
        places: [Int: SharedPlanBoardPlace]
    ) -> SharedPlanBoard {
        if members != cachedMembers || me != cachedMe {
            cache.removeAll()
            cachedMembers = members
            cachedMe = me
        }
        let memberInfo = SharedPlanBoard.Member.identities(of: members)
        let activeIDs = Set(memberInfo.values.filter(\.isActive).map(\.userID))

        var order: [UUID: Int] = [:]
        var ledgerByCircle: [Int: [IndexedEntry]] = [:]
        for (index, entry) in source.ledger.enumerated() {
            order[entry.operationID] = index
            if let wcID = entry.wcID {
                ledgerByCircle[wcID, default: []].append(IndexedEntry(index: index, entry: entry))
            }
        }
        var conflictsByCircle: [Int: [SharedPlanBoardSource.Conflict]] = [:]
        for conflict in source.conflicts {
            if let wcID = conflict.wcID {
                conflictsByCircle[wcID, default: []].append(conflict)
            }
        }

        var circles: [SharedPlanBoard.Circle] = []
        var liveKeys: Set<Int> = []
        for circle in source.circles {
            let wcID = circle.key.wcID
            liveKeys.insert(wcID)
            let input = CircleInput(
                circle: circle,
                ledger: ledgerByCircle[wcID] ?? [],
                conflicts: conflictsByCircle[wcID] ?? [],
                place: places[wcID]
            )
            if let cached = cache[wcID], cached.input == input {
                circles.append(cached.output)
                continue
            }
            let output = CircleDerivation(
                input: input,
                activeMemberIDs: activeIDs,
                me: me
            ).derive()
            cache[wcID] = (input, output)
            circles.append(output)
        }
        cache = cache.filter { liveKeys.contains($0.key) }

        let firstOrder: [Int: Int] = Dictionary(uniqueKeysWithValues: source.circles.map { circle in
            (circle.key.wcID, circle.rootOperationIDs.compactMap { order[$0] }.min() ?? .max)
        })
        circles.sort { left, right in
            switch (left.place, right.place) {
            case let (l?, r?):
                return l == r ? left.key.wcID < right.key.wcID : l < r
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            case (nil, nil):
                let l = firstOrder[left.key.wcID] ?? .max
                let r = firstOrder[right.key.wcID] ?? .max
                return l == r ? left.key.wcID < right.key.wcID : l < r
            }
        }

        var decisions: [SharedPlanBoard.Decision] = []
        var automatic: [SharedPlanBoard.AutomaticResolution] = []
        for circle in source.circles {
            let wcID = circle.key.wcID
            guard let output = cache[wcID]?.output else { continue }
            let derived = DecisionDerivation(
                circle: output,
                conflicts: conflictsByCircle[wcID] ?? [],
                ledger: ledgerByCircle[wcID] ?? [],
                order: order
            )
            decisions += derived.decisions
            automatic += derived.automatic
        }
        decisions.sort { ($0.order, $0.id) < ($1.order, $1.id) }

        let items = circles.flatMap(\.items)
        return SharedPlanBoard(
            planID: source.planID,
            heads: source.heads,
            me: me,
            members: memberInfo,
            circles: circles,
            decisions: decisions,
            automaticResolutions: automatic.sorted { $0.id < $1.id },
            counts: SharedPlanBoard.LensCounts(
                all: items.count,
                toBuy: items.filter { $0.lenses.contains(.toBuy) }.count,
                needsBuyer: items.filter { $0.lenses.contains(.needsBuyer) }.count
            )
        )
    }

    struct IndexedEntry: Equatable {
        let index: Int
        let entry: SharedPlanBoardSource.LedgerEntry
    }

    struct CircleInput: Equatable {
        let circle: SharedPlanBoardSource.Circle
        let ledger: [IndexedEntry]
        let conflicts: [SharedPlanBoardSource.Conflict]
        let place: SharedPlanBoardPlace?
    }
}

// MARK: - Circle derivation

private struct CircleDerivation {
    let input: SharedPlanBoardBuilder.CircleInput
    let activeMemberIDs: Set<String>
    let me: String?

    var circle: SharedPlanBoardSource.Circle { input.circle }

    func derive() -> SharedPlanBoard.Circle {
        var createOrder: [UUID: Int] = [:]
        var fulfilledByNeed: [UUID: [SharedPlanBoardSource.LedgerEntry]] = [:]
        var allocationsByNeed: [UUID: [SharedPlanBoardSource.LedgerEntry]] = [:]
        var lastMarkWrite: [String: SharedPlanBoardSource.LedgerEntry] = [:]
        for indexed in input.ledger {
            let entry = indexed.entry
            switch entry.type {
            case .needCreate:
                if let needID = entry.needID, createOrder[needID] == nil {
                    createOrder[needID] = indexed.index
                }
            case .needFulfilledQuantity:
                if let needID = entry.needID { fulfilledByNeed[needID, default: []].append(entry) }
            case .needBuyerAllocation:
                if let needID = entry.needID { allocationsByNeed[needID, default: []].append(entry) }
            case .circleCommunicationSet:
                if let key = entry.payload["key"]?.stringValue { lastMarkWrite[key] = entry }
            default:
                break
            }
        }

        let openNeedIDs = Set(input.conflicts.compactMap { conflict -> UUID? in
            guard conflict.needID != nil else { return nil }
            switch DecisionDerivation.classify(conflict) {
            case .person, .pendingRemoval: return conflict.needID
            case .automatic: return nil
            }
        })
        let boughtConflictNeedIDs = Set(input.conflicts.compactMap { conflict -> UUID? in
            conflict.conflict.kind == .scalar
                && conflict.conflict.path.last == "fulfilledQuantity"
                ? conflict.needID
                : nil
        })
        let isCombining = circle.rootOperationIDs.count > 1
            || input.conflicts.contains { $0.conflict.kind == .parent && $0.needID == nil }

        let wants = circle.wants
            .filter { $0.need.wantedQuantity > 0 }
            .map { source in
                want(
                    source,
                    order: createOrder[source.need.id] ?? .max,
                    fulfilled: fulfilledByNeed[source.need.id] ?? [],
                    allocations: allocationsByNeed[source.need.id] ?? [],
                    hasOpenDecision: openNeedIDs.contains(source.need.id),
                    hasBoughtConflict: boughtConflictNeedIDs.contains(source.need.id)
                )
            }
            .sorted { ($0.order, $0.needID.uuidString) < ($1.order, $1.needID.uuidString) }

        let circleSoldOut: SharedPlanBoard.Mark? = circle.communication["memberOutcome"]
            == .string("unavailable")
            ? mark(lastMarkWrite["memberOutcome"])
            : nil
        let personDecisionHashes = Set(input.conflicts.compactMap { conflict -> String? in
            guard case .person = DecisionDerivation.classify(conflict),
                  conflict.conflict.path.count == 4,
                  conflict.conflict.path[2] == "communicationState"
            else { return nil }
            let key = conflict.conflict.path[3]
            for prefix in ["so1.", "pp."] where key.hasPrefix(prefix) {
                return String(key.dropFirst(prefix.count))
            }
            return nil
        })

        let items = groupedItems(wants).map { group in
            item(
                group,
                circleSoldOut: circleSoldOut,
                lastMarkWrite: lastMarkWrite,
                markDecisionHashes: personDecisionHashes
            )
        }

        return SharedPlanBoard.Circle(
            key: circle.key,
            place: input.place,
            memo: circle.memo,
            items: items,
            isCombining: isCombining,
            isRemovedPendingDecision: circle.presence == .removed || circle.presence == .conflicted,
            soldOut: circleSoldOut,
            communicationFieldCount: circle.communication.count,
            communication: circle.communication
        )
    }

    // MARK: Items

    private struct Group {
        let key: String
        let splitPrice: Int?
        var wants: [SharedPlanBoard.Want]
    }

    /// §3.1: one item per key, split by price when two or more prices
    /// appear; unpriced wants join the item holding the key's oldest want;
    /// near-duplicates sit directly after the item they resemble.
    private func groupedItems(_ wants: [SharedPlanBoard.Want]) -> [Group] {
        var keys: [String] = []
        var wantsByKey: [String: [SharedPlanBoard.Want]] = [:]
        for want in wants {
            let key = SharedPlanItemKey.key(for: want.itemName)
            if wantsByKey[key] == nil { keys.append(key) }
            wantsByKey[key, default: []].append(want)
        }
        var groups: [Group] = []
        for key in keys {
            let keyed = wantsByKey[key] ?? []
            let priceSplit = SharedPlanItemKey.PriceSplit(keyed.map(\.unitPrice))
            var split: [Group] = []
            for want in keyed {
                let price = priceSplit.price(for: want.unitPrice)
                if let index = split.firstIndex(where: { $0.splitPrice == price }) {
                    split[index].wants.append(want)
                } else {
                    split.append(Group(key: key, splitPrice: price, wants: [want]))
                }
            }
            groups += split
        }
        groups.sort { ($0.wants.first?.order ?? .max) < ($1.wants.first?.order ?? .max) }

        var clusters: [[Group]] = []
        for group in groups {
            let name = group.wants.first?.itemName ?? ""
            if let index = clusters.firstIndex(where: { cluster in
                cluster.contains {
                    $0.key == group.key
                        || SharedPlanItemKey.looselyMatches($0.wants.first?.itemName ?? "", name)
                }
            }) {
                clusters[index].append(group)
            } else {
                clusters.append([group])
            }
        }
        return clusters.flatMap { $0 }
    }

    private func item(
        _ group: Group,
        circleSoldOut: SharedPlanBoard.Mark?,
        lastMarkWrite: [String: SharedPlanBoardSource.LedgerEntry],
        markDecisionHashes: Set<String>
    ) -> SharedPlanBoard.Item {
        let hash = SharedPlanItemKey.hash(key: group.key, splitPrice: group.splitPrice)
        let wants = group.wants
        let sourceName = wants.first?.itemName ?? ""
        let soldOutKey = "so1.\(hash)"
        let pricePaidKey = "pp.\(hash)"
        let itemSoldOut: SharedPlanBoard.Mark? = circle.communication[soldOutKey] == .boolean(true)
            ? mark(lastMarkWrite[soldOutKey])
            : nil
        var pricePaid: SharedPlanBoard.PriceMark?
        if let yen = circle.communication[pricePaidKey]?.integerValue.flatMap({ Int(exactly: $0) }),
           yen > 0
        {
            let write = lastMarkWrite[pricePaidKey]
            pricePaid = SharedPlanBoard.PriceMark(
                yen: yen,
                reporterUserID: write?.actorUserID,
                reportedAt: write?.timestamp
            )
        }
        var listedPrices: [Int] = []
        for price in wants.compactMap(\.unitPrice) where !listedPrices.contains(price) {
            listedPrices.append(price)
        }

        let wanted = wants.reduce(0) { $0 + $1.wanted }
        let bought = wants.reduce(0) { $0 + min($1.bought, $1.wanted) }
        var buyerIDs: [String] = []
        for buyer in wants.flatMap(\.buyers) where !buyerIDs.contains(buyer.userID) {
            buyerIDs.append(buyer.userID)
        }
        let hasOpenDecision = wants.contains { $0.hasOpenDecision || $0.isOverClaimed }
            || markDecisionHashes.contains(hash)
        let soldOut = itemSoldOut ?? circleSoldOut
        let status = status(
            wants: wants,
            hasOpenDecision: hasOpenDecision,
            soldOut: soldOut,
            wholeCircle: itemSoldOut == nil && circleSoldOut != nil,
            wanted: wanted,
            bought: bought,
            buyerIDs: buyerIDs
        )

        var lenses: Set<SharedPlanBoard.Lens> = [.all]
        let isSoldOutUnbought = soldOut != nil && bought < wanted
        if let me, !isSoldOutUnbought,
           wants.contains(where: { ($0.buyer(me)?.unbought ?? 0) > 0 && $0.remaining > 0 })
        {
            lenses.insert(.toBuy)
        }
        if !isSoldOutUnbought, wants.contains(where: { $0.unclaimed > 0 }) {
            lenses.insert(.needsBuyer)
        }

        return SharedPlanBoard.Item(
            hash: hash,
            key: group.key,
            splitPrice: group.splitPrice,
            name: SharedPlanItemKey.displayName(sourceName),
            sourceName: sourceName,
            listedPrice: listedPrices.count == 1 ? listedPrices[0] : group.splitPrice,
            wants: wants,
            wanted: wanted,
            bought: bought,
            buyerUserIDs: buyerIDs,
            status: status,
            soldOut: itemSoldOut,
            pricePaid: pricePaid,
            lenses: lenses,
            hasOpenDecision: hasOpenDecision
        )
    }

    /// §3.3, top to bottom; the first match wins.
    private func status(
        wants: [SharedPlanBoard.Want],
        hasOpenDecision: Bool,
        soldOut: SharedPlanBoard.Mark?,
        wholeCircle: Bool,
        wanted: Int,
        bought: Int,
        buyerIDs: [String]
    ) -> SharedPlanBoard.Status {
        if hasOpenDecision {
            let overClaimed = wants.first { $0.isOverClaimed }
            return .needsDecision(overClaimedBuyers: overClaimed?.buyers.map(\.userID) ?? [])
        }
        if let soldOut, bought < wanted {
            return .soldOut(
                reporterUserID: soldOut.reporterUserID,
                bought: bought,
                wanted: wanted,
                wholeCircle: wholeCircle
            )
        }
        if bought >= wanted {
            var byUserIDs: [String] = []
            for want in wants {
                for buyer in want.buyers where buyer.boughtPart > 0
                    && !byUserIDs.contains(buyer.userID)
                {
                    byUserIDs.append(buyer.userID)
                }
            }
            for want in wants {
                for userID in want.unattributedBoughtByUserIDs where !byUserIDs.contains(userID) {
                    byUserIDs.append(userID)
                }
            }
            return .bought(byUserIDs: byUserIDs)
        }
        let uncovered = wants.filter { $0.unclaimed > 0 }
        if uncovered.isEmpty {
            let stillBuying = buyerIDs.filter { userID in
                wants.contains { ($0.buyer(userID)?.unbought ?? 0) > 0 }
            }
            let isUnclear = wants.contains(where: \.isAttributionUnclear)
            return .buying(
                buyerUserIDs: stillBuying.isEmpty || isUnclear ? buyerIDs : stillBuying,
                bought: bought,
                wanted: wanted
            )
        }
        if let departed = uncovered.lazy.compactMap({ $0.departedClaims.keys.sorted().first }).first {
            return .needsBuyer(.buyerLeft(departed))
        }
        let anyCovered = wants.contains { !$0.buyers.isEmpty || $0.bought > 0 }
        guard anyCovered else { return .needsBuyer(.nobody) }
        var requesters: [String] = []
        for want in uncovered where !requesters.contains(want.requesterUserID) {
            requesters.append(want.requesterUserID)
        }
        return .needsBuyer(.forRequesters(requesters))
    }

    // MARK: Wants

    private func want(
        _ source: SharedPlanBoardSource.Want,
        order: Int,
        fulfilled: [SharedPlanBoardSource.LedgerEntry],
        allocations: [SharedPlanBoardSource.LedgerEntry],
        hasOpenDecision: Bool,
        hasBoughtConflict: Bool
    ) -> SharedPlanBoard.Want {
        let need = source.need
        var claimStart: [String: Int] = [:]
        var assignedBy: [String: String] = [:]
        for (index, entry) in allocations.enumerated() {
            guard let buyer = entry.payload["buyerUserID"]?.stringValue,
                  let quantity = entry.integerValue
            else { continue }
            if quantity > 0 {
                if claimStart[buyer] == nil { claimStart[buyer] = index }
                if entry.actorUserID != buyer {
                    assignedBy[buyer] = entry.actorUserID
                } else {
                    assignedBy[buyer] = nil
                }
            } else {
                claimStart[buyer] = nil
                assignedBy[buyer] = nil
            }
        }

        let activeClaims = need.buyerAllocations
            .filter { $0.value > 0 && activeMemberIDs.contains($0.key) }
            .sorted {
                (claimStart[$0.key] ?? .max, $0.key) < (claimStart[$1.key] ?? .max, $1.key)
            }
        let departed = need.buyerAllocations.filter {
            $0.value > 0 && !activeMemberIDs.contains($0.key)
        }

        // Walk the ledger (§3.2): a buyer's own change is theirs, capped at
        // their claim; a change by anyone else fills the buyers in the order
        // their claims began, and is taken back from the newest claim first.
        var parts: [String: Int] = [:]
        var otherWriters: [String] = []
        var unclear = false
        let buyerIDs = Set(activeClaims.map(\.key))

        func takeBack(_ amount: Int) {
            var amount = amount
            for (buyer, _) in activeClaims.reversed() where amount > 0 {
                let take = min(parts[buyer] ?? 0, amount)
                parts[buyer, default: 0] -= take
                amount -= take
            }
        }

        func fill(_ amount: Int) {
            let withRoom = activeClaims.filter { $0.value > (parts[$0.key] ?? 0) }
            let room = withRoom.reduce(0) { $0 + $1.value - (parts[$1.key] ?? 0) }
            if withRoom.count >= 2, amount < room { unclear = true }
            var amount = amount
            for (buyer, allocation) in withRoom where amount > 0 {
                let take = min(allocation - (parts[buyer] ?? 0), amount)
                parts[buyer, default: 0] += take
                amount -= take
            }
        }

        for entry in fulfilled {
            guard let value = entry.integerValue else { continue }
            let delta = value - (entry.previousValue ?? 0)
            if buyerIDs.contains(entry.actorUserID) {
                let allocation = need.buyerAllocations[entry.actorUserID] ?? 0
                parts[entry.actorUserID] = min(
                    allocation,
                    max(0, (parts[entry.actorUserID] ?? 0) + delta)
                )
            } else if delta < 0 {
                takeBack(-delta)
            } else if delta > 0 {
                fill(delta)
                if !otherWriters.contains(entry.actorUserID) {
                    otherWriters.append(entry.actorUserID)
                }
            }
        }
        // The register can differ from the ledger walk after a merge; the
        // register is the truth.
        let claimed = activeClaims.reduce(0) { $0 + $1.value }
        let target = min(need.fulfilledQuantity, claimed)
        let total = parts.values.reduce(0, +)
        if total > target { takeBack(total - target) }
        if total < target { fill(target - total) }
        let unattributed = need.fulfilledQuantity > claimed || activeClaims.isEmpty
            ? otherWriters
            : []

        return SharedPlanBoard.Want(
            needID: need.id,
            requesterUserID: need.requesterUserID,
            itemName: need.itemName,
            unitPrice: need.unitPrice,
            wanted: need.wantedQuantity,
            bought: need.fulfilledQuantity,
            buyers: activeClaims.map { buyer, allocation in
                SharedPlanBoard.Buyer(
                    userID: buyer,
                    allocation: allocation,
                    boughtPart: parts[buyer] ?? 0,
                    assignedByUserID: assignedBy[buyer]
                )
            },
            departedClaims: departed,
            allocations: need.buyerAllocations,
            unattributedBoughtByUserIDs: unattributed,
            // Two ticks written at the same moment cannot be placed either.
            isAttributionUnclear: unclear || (hasBoughtConflict && activeClaims.count >= 2),
            isRemovedPendingDecision: source.isRemovedPendingDecision,
            hasOpenDecision: hasOpenDecision || source.isRemovedPendingDecision,
            order: order
        )
    }

    private func mark(_ entry: SharedPlanBoardSource.LedgerEntry?) -> SharedPlanBoard.Mark {
        SharedPlanBoard.Mark(reporterUserID: entry?.actorUserID, reportedAt: entry?.timestamp)
    }
}

// MARK: - Decisions

extension SharedPlanBoard {
    /// The conflicts that settle with no question (§3.6), read straight
    /// from the source for the automatic resolver, which runs without
    /// members or catalog places.
    static func automaticResolutions(in source: SharedPlanBoardSource) -> [AutomaticResolution] {
        source.conflicts.compactMap { conflict in
            switch DecisionDerivation.classify(conflict) {
            case .person:
                return nil
            case .automatic(let kind), .pendingRemoval(let kind):
                return AutomaticResolution(
                    kind: kind,
                    conflict: conflict.conflict,
                    wcID: conflict.wcID,
                    needID: conflict.needID,
                    isDesignatedHere: conflict.isDesignatedHere,
                    oldestRootOperationID: conflict.oldestRootOperationID,
                    happenedAt: conflict.candidateTimestamps.values.max()
                )
            }
        }
    }
}

private struct DecisionDerivation {
    var decisions: [SharedPlanBoard.Decision] = []
    var automatic: [SharedPlanBoard.AutomaticResolution] = []

    enum Classification {
        case person(SharedPlanBoard.Decision.Kind)
        case automatic(SharedPlanBoard.AutomaticResolution.Kind)
        /// Removal versus edit: settled automatically, but the want stays on
        /// the board with status rule 1 until then (§9.1).
        case pendingRemoval(SharedPlanBoard.AutomaticResolution.Kind)
    }

    init(
        circle: SharedPlanBoard.Circle,
        conflicts: [SharedPlanBoardSource.Conflict],
        ledger: [SharedPlanBoardBuilder.IndexedEntry],
        order: [UUID: Int]
    ) {
        let wcID = circle.key.wcID
        for want in circle.items.flatMap(\.wants) where want.isOverClaimed {
            let item = circle.items.first { $0.wants.contains { $0.needID == want.needID } }
            let buyerIDs = Set(want.buyers.map(\.userID))
            let claimedAt = ledger.compactMap { indexed -> Date? in
                let entry = indexed.entry
                guard entry.type == .needBuyerAllocation,
                      entry.needID == want.needID,
                      let buyer = entry.payload["buyerUserID"]?.stringValue,
                      buyerIDs.contains(buyer),
                      (entry.integerValue ?? 0) > 0
                else { return nil }
                return entry.timestamp
            }.max()
            decisions.append(SharedPlanBoard.Decision(
                id: "over.\(want.needID.uuidString.lowercased())",
                kind: .overClaimed(buyerUserIDs: want.buyers.map(\.userID)),
                wcID: wcID,
                needID: want.needID,
                itemHash: item?.hash,
                conflict: nil,
                order: want.order,
                happenedAt: claimedAt,
                oldestRootOperationID: nil
            ))
        }
        for source in conflicts {
            let conflict = source.conflict
            switch Self.classify(source) {
            case .person(let kind):
                let itemHash: String? = {
                    if let needID = source.needID {
                        return circle.items.first { $0.wants.contains { $0.needID == needID } }?.hash
                    }
                    if case .soldOut(let key) = kind { return Self.hash(in: key) }
                    if case .pricePaid(let key) = kind { return Self.hash(in: key) }
                    return nil
                }()
                decisions.append(SharedPlanBoard.Decision(
                    id: conflict.conflictID,
                    kind: kind,
                    wcID: wcID,
                    needID: source.needID,
                    itemHash: itemHash,
                    conflict: conflict,
                    order: conflict.candidates.compactMap { order[$0.operationID] }.max() ?? .max,
                    happenedAt: source.candidateTimestamps.values.max(),
                    oldestRootOperationID: source.oldestRootOperationID
                ))
            case .automatic(let kind), .pendingRemoval(let kind):
                automatic.append(SharedPlanBoard.AutomaticResolution(
                    kind: kind,
                    conflict: conflict,
                    wcID: wcID,
                    needID: source.needID,
                    isDesignatedHere: source.isDesignatedHere,
                    oldestRootOperationID: source.oldestRootOperationID,
                    happenedAt: source.candidateTimestamps.values.max()
                ))
            }
        }
    }

    private static func hash(in key: String) -> String? {
        guard let dot = key.firstIndex(of: ".") else { return nil }
        return String(key[key.index(after: dot)...])
    }

    /// §3.6: which disagreements settle themselves and which ask a person.
    static func classify(_ source: SharedPlanBoardSource.Conflict) -> Classification {
        let conflict = source.conflict
        switch conflict.kind {
        case .parent:
            if source.overlappingValueCount == 0 { return .automatic(.combine) }
            return .person(.addedTwice(overlappingValueCount: source.overlappingValueCount))
        case .removalVersusEdit:
            switch source.editOperationType {
            case .needFulfilledQuantity, .needCreate:
                return .pendingRemoval(.keep)
            default:
                return .pendingRemoval(.removalStands)
            }
        case .scalar:
            let path = conflict.path
            let field = path.last ?? ""
            if field == "fulfilledQuantity" {
                let base = source.baseValue ?? 0
                let values = conflict.candidates.compactMap {
                    $0.value.integerValue.flatMap { Int(exactly: $0) }
                }
                let countBoth = base + values.reduce(0) { $0 + $1 - base }
                return .person(.boughtCount(base: base, countBoth: countBoth))
            }
            let values = conflict.candidates.map(\.value)
            if let first = values.first, values.allSatisfy({ $0 == first }) {
                return .automatic(.equalValues)
            }
            if field == "wantedQuantity" { return .person(.wantedCount) }
            if path.count >= 2, path[path.count - 2] == "buyerAllocations" {
                return .person(.allocation(buyerUserID: field))
            }
            if path.count >= 2, path[path.count - 2] == "communicationState" {
                if field.hasPrefix("so1.") || field == "memberOutcome" {
                    return .person(.soldOut(key: field))
                }
                if field.hasPrefix("pp.") { return .person(.pricePaid(key: field)) }
            }
            return .person(.otherValue(path: path))
        }
    }
}
