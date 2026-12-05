import Foundation

/// A plan's activity (design §5.17): the inbox's events for one plan, read
/// as changes, not absolute values, and grouped so a checkout of six items
/// is one line.
///
/// Event payloads carry absolute values ("quantity": 3), so each event's
/// change comes from the local ledger: the difference from the previous
/// assignment on the same path. Names come from the ledger by need ID, so a
/// removed want still has its name.
enum SharedPlanActivity {
    /// What one event did.
    enum Kind: Hashable, Sendable {
        /// `need.create`.
        case wantAdded
        /// `need.wanted_quantity` by the wanter.
        case wantChanged(to: Int)
        /// `need.delete` by the wanter.
        case wantWithdrawn
        /// `need.delete` by someone else.
        case removed(wanterUserID: String)
        /// An allocation raised by its buyer.
        case buying
        /// An allocation raised by someone other than its buyer.
        case putOnList(buyerUserID: String)
        /// An allocation lowered by its buyer.
        case stopped
        /// Someone else's allocation lowered while the actor took the copies.
        case tookOver(fromUserID: String)
        /// Someone else's allocation lowered, nothing taken.
        case tookOff(buyerUserID: String)
        /// `need.fulfilled_quantity` raised.
        case bought
        /// `need.fulfilled_quantity` lowered.
        case corrected(to: Int)
        case soldOut
        case availableAgain
        case everythingSoldOut
        case everythingAvailable
        case price(yen: Int)
        case circleAdded
        case circleRemoved
        case notes
        /// A `resolve_parent`: two copies combined, or a question answered.
        case decided(isCombine: Bool)
        /// An open `shared_plan.conflict`.
        case needsDecision(conflictID: String)
    }

    /// Kinds that read as one line when one person does several in a row.
    enum Family: Hashable, Sendable {
        case want
        case removed
        /// Buying, bought and taking over: a tick writes all three.
        case purchase
        case putOnList
        case stopped
        case tookOff
        case corrected
        case soldOut
        case price
        case circle
        case notes
        case decided
        case needsDecision

        /// Families whose lines may span circles.
        var spansCircles: Bool { self == .want || self == .circle }
        /// Families that are never grouped.
        var isSingular: Bool { self == .decided || self == .needsDecision }
    }

    struct Event: Hashable, Sendable, Identifiable {
        let id: String
        let date: Date
        let isUnread: Bool
        /// Nil for a disagreement, which nobody authored.
        let actorUserID: String?
        let kind: Kind
        let wcID: Int?
        let needID: UUID?
        let itemName: String?
        /// Copies this event changed, for wants, claims and purchases.
        let copies: Int
        /// It touched your wants or your errands.
        let isForYou: Bool

        var family: Family {
            switch kind {
            case .wantAdded, .wantChanged, .wantWithdrawn: .want
            case .removed: .removed
            case .buying, .bought, .tookOver: .purchase
            case .putOnList: .putOnList
            case .stopped: .stopped
            case .tookOff: .tookOff
            case .corrected: .corrected
            case .soldOut, .availableAgain, .everythingSoldOut, .everythingAvailable: .soldOut
            case .price: .price
            case .circleAdded, .circleRemoved: .circle
            case .notes: .notes
            case .decided: .decided
            case .needsDecision: .needsDecision
            }
        }
    }

    /// One line of Activity: one person's events of one family, at one
    /// circle, within ten minutes, newest first.
    struct Group: Hashable, Sendable, Identifiable {
        var id: String { events[0].id }
        let events: [Event]

        var newest: Event { events[0] }
        var date: Date { newest.date }
        var actorUserID: String? { newest.actorUserID }
        var family: Family { newest.family }
        var isUnread: Bool { events.contains(where: \.isUnread) }
        var isForYou: Bool { events.contains(where: \.isForYou) }
        var unreadIDs: [String] { events.filter(\.isUnread).map(\.id) }

        /// Circles in the order first seen, oldest event first.
        var wcIDs: [Int] {
            var result: [Int] = []
            for event in events.reversed() {
                if let wcID = event.wcID, !result.contains(wcID) { result.append(wcID) }
            }
            return result
        }

        /// Distinct item names, oldest event first.
        func itemNames(where include: (Event) -> Bool = { _ in true }) -> [String] {
            var result: [String] = []
            for event in events.reversed() where include(event) {
                if let name = event.itemName, !result.contains(name) { result.append(name) }
            }
            return result
        }

        /// Distinct items among the events that pass `include`: by name, and
        /// by need for a want whose name the ledger lacks.
        func itemCount(where include: (Event) -> Bool = { _ in true }) -> Int {
            var names: Set<String> = []
            var unnamed: Set<String> = []
            for event in events where include(event) {
                if let name = event.itemName {
                    names.insert(name)
                } else {
                    unnamed.insert(event.needID?.uuidString ?? event.id)
                }
            }
            return names.count + unnamed.count
        }

        /// Copies across the events that pass `include`.
        func copies(where include: (Event) -> Bool) -> Int {
            events.filter(include).reduce(0) { $0 + $1.copies }
        }

        /// Where a tap goes: the circle, the item when the line is about
        /// one item, or the question.
        var target: Target? {
            if case let .needsDecision(conflictID) = newest.kind {
                return newest.wcID.map { .decision(wcID: $0, conflictID: conflictID) }
            }
            guard wcIDs.count == 1, let wcID = wcIDs.first else { return nil }
            let needs = Set(events.compactMap(\.needID))
            if itemCount() == 1, !needs.isEmpty, family != .removed, family != .circle {
                return .item(wcID: wcID, needIDs: needs)
            }
            return .circle(wcID: wcID)
        }
    }

    enum Target: Equatable, Sendable {
        case circle(wcID: Int)
        /// One item, by the wants the line touched; several wants of one
        /// item are the same item.
        case item(wcID: Int, needIDs: Set<UUID>)
        case decision(wcID: Int, conflictID: String)

        var wcID: Int {
            switch self {
            case let .circle(wcID), let .item(wcID, _), let .decision(wcID, _): wcID
            }
        }
    }

    /// Ten minutes: a checkout at one circle, not a whole morning.
    static let window: TimeInterval = 10 * 60

    // MARK: Grouping

    /// Groups events, newest first (§5.17): an event joins the current line
    /// when it has the same actor and family, the same circle (wants and
    /// circles may span circles), and is within ten minutes of the line's
    /// newest event. Decisions are never grouped.
    static func groups(_ events: [Event]) -> [Group] {
        let sorted = events.enumerated().sorted { lhs, rhs in
            (lhs.element.date, rhs.offset) > (rhs.element.date, lhs.offset)
        }.map(\.element)
        var groups: [Group] = []
        var current: [Event] = []
        func close() {
            if !current.isEmpty { groups.append(Group(events: current)) }
            current = []
        }
        for event in sorted {
            if let first = current.first,
               !first.family.isSingular,
               first.family == event.family,
               first.actorUserID == event.actorUserID,
               first.family.spansCircles || first.wcID == event.wcID,
               first.date.timeIntervalSince(event.date) <= window
            {
                current.append(event)
            } else {
                close()
                current = [event]
            }
        }
        close()
        return groups
    }

    // MARK: Reading events

    /// The plan's events, read against the ledger. Your own changes are
    /// left out, and a disagreement shows only while it is open.
    static func events(
        _ notifications: [SharedPlanNotificationItem],
        planID: String,
        ledger: [SharedPlanBoardSource.LedgerEntry],
        me: String?,
        openConflictIDs: Set<String>,
        pendingReadIDs: Set<String> = []
    ) -> [Event] {
        let index = LedgerIndex(ledger)
        return notifications.compactMap { notification in
            guard notification.planID == planID else { return nil }
            let isUnread = notification.readAt == nil && !pendingReadIDs.contains(notification.id)
            switch notification.payload {
            case let .conflict(conflict):
                guard openConflictIDs.contains(conflict.conflictID) else { return nil }
                let wcID = conflict.path.count >= 2 ? Int(conflict.path[1]) : nil
                let needID = conflict.path.count >= 4 && conflict.path[2] == "needs"
                    ? UUID(uuidString: conflict.path[3]) : nil
                let need = needID.flatMap { index.needs[$0] }
                return Event(
                    id: notification.id,
                    date: notification.createdAt,
                    isUnread: isUnread,
                    actorUserID: nil,
                    kind: .needsDecision(conflictID: conflict.conflictID),
                    wcID: wcID,
                    needID: needID,
                    itemName: need?.itemName,
                    copies: 0,
                    isForYou: need?.requesterUserID == me
                )
            case let .operation(operation):
                guard operation.actorUserID != me else { return nil }
                return event(
                    notification: notification,
                    operation: operation,
                    isUnread: isUnread,
                    index: index,
                    me: me
                )
            }
        }
    }

    private static func event(
        notification: SharedPlanNotificationItem,
        operation: SharedPlanOperationNotificationPayload,
        isUnread: Bool,
        index: LedgerIndex,
        me: String?
    ) -> Event? {
        let payload = operation.payload
        let actor = operation.actorUserID
        let operationID = UUID(uuidString: operation.operationID)
        let wcID = payload["wcID"]?.integerValue.flatMap { Int(exactly: $0) }
        let needID = payload["needID"]?.stringValue.flatMap(UUID.init(uuidString:))
        let need = needID.flatMap { index.needs[$0] }
        let requester = need?.requesterUserID ?? payload["requesterUserID"]?.stringValue
        let itemName = need?.itemName ?? payload["itemName"]?.stringValue
        func integer(_ key: String) -> Int? {
            payload[key]?.integerValue.flatMap { Int(exactly: $0) }
        }
        func make(_ kind: Kind, copies: Int = 0, forYou: Bool = false) -> Event {
            Event(
                id: notification.id,
                date: notification.createdAt,
                isUnread: isUnread,
                actorUserID: actor,
                kind: kind,
                wcID: wcID,
                needID: needID,
                itemName: itemName,
                copies: copies,
                isForYou: forYou || (requester != nil && requester == me && actor != me)
            )
        }

        switch operation.operationType {
        case .needCreate:
            return make(.wantAdded, copies: integer("wantedQuantity") ?? 1, forYou: false)
        case .needWantedQuantity:
            let value = integer("wantedQuantity") ?? 0
            let previous = operationID.flatMap { index.previousWanted[$0] } ?? 0
            return make(.wantChanged(to: value), copies: abs(value - previous))
        case .needDelete:
            if let requester, requester != actor {
                return make(.removed(wanterUserID: requester))
            }
            return make(.wantWithdrawn)
        case .needBuyerAllocation:
            guard let buyer = payload["buyerUserID"]?.stringValue else { return nil }
            let value = integer("quantity") ?? 0
            let previous = operationID.flatMap { index.previousAllocation[$0] } ?? 0
            let change = value - previous
            let touchesYou = buyer == me && actor != me
            if change >= 0 {
                return buyer == actor
                    ? make(.buying, copies: change)
                    : make(.putOnList(buyerUserID: buyer), copies: change, forYou: touchesYou)
            }
            if buyer == actor { return make(.stopped, copies: -change) }
            if let operationID, index.takeovers.contains(operationID) {
                return make(.tookOver(fromUserID: buyer), copies: -change, forYou: touchesYou)
            }
            return make(.tookOff(buyerUserID: buyer), copies: -change, forYou: touchesYou)
        case .needFulfilledQuantity:
            let value = integer("fulfilledQuantity") ?? 0
            let previous = operationID.flatMap { index.previousFulfilled[$0] } ?? 0
            return value >= previous
                ? make(.bought, copies: value - previous)
                : make(.corrected(to: value), copies: previous - value)
        case .circleCommunicationSet:
            guard let key = payload["key"]?.stringValue else { return nil }
            let value = payload["value"]
            // A cleared mark reads as "available again" only when it was a
            // sold-out mark; an operation the ledger lacks is assumed to be.
            let clearedSoldOut = operationID.flatMap { index.clearedSoldOut[$0] } ?? true
            if key == SharedPlanMemberOutcome.communicationField {
                if value?.stringValue == SharedPlanMemberOutcome.unavailable.rawValue {
                    return make(.everythingSoldOut)
                }
                return value?.stringValue == nil && clearedSoldOut ? make(.everythingAvailable) : nil
            }
            let hash = key.split(separator: ".", maxSplits: 1).last.map(String.init)
            let name = hash.flatMap { index.itemNames[ItemRef(wcID: wcID ?? 0, hash: $0)] }
            func named(_ kind: Kind) -> Event {
                Event(
                    id: notification.id,
                    date: notification.createdAt,
                    isUnread: isUnread,
                    actorUserID: actor,
                    kind: kind,
                    wcID: wcID,
                    needID: nil,
                    itemName: name,
                    copies: 0,
                    isForYou: false
                )
            }
            if key.hasPrefix("so1.") {
                if value == .boolean(true) { return named(.soldOut) }
                return clearedSoldOut ? named(.availableAgain) : nil
            }
            if key.hasPrefix("pp."), let yen = value?.integerValue.flatMap({ Int(exactly: $0) }) {
                return named(.price(yen: yen))
            }
            return nil
        case .circlePresence:
            return make(payload["state"]?.stringValue == "removed" ? .circleRemoved : .circleAdded)
        case .circleMemoSplice:
            return make(.notes)
        case .circleResolveParent, .needResolveParent:
            let nested: [SharedPlanJSONValue]? = if case let .array(values) = payload["nestedResolutions"] {
                values
            } else {
                nil
            }
            let combines = (nested ?? []).isEmpty && payload["state"]?.stringValue != "removed"
            return make(.decided(isCombine: combines))
        }
    }

    struct ItemRef: Hashable {
        let wcID: Int
        let hash: String
    }

    /// What the ledger says about each operation's path.
    struct LedgerIndex {
        struct Need {
            let requesterUserID: String
            let itemName: String
        }

        var needs: [UUID: Need] = [:]
        var previousAllocation: [UUID: Int] = [:]
        var previousWanted: [UUID: Int] = [:]
        var previousFulfilled: [UUID: Int] = [:]
        /// Allocation lowerings whose actor took the copies themselves.
        var takeovers: Set<UUID> = []
        /// Item names by circle and item hash, for sold-out and price keys.
        var itemNames: [ItemRef: String] = [:]
        /// For a communication write that is not a sold-out mark: whether
        /// the value it replaced was one.
        var clearedSoldOut: [UUID: Bool] = [:]

        init(_ ledger: [SharedPlanBoardSource.LedgerEntry]) {
            var allocation: [String: Int] = [:]
            var wanted: [UUID: Int] = [:]
            var soldOutMarks: Set<String> = []
            for (position, entry) in ledger.enumerated() {
                switch entry.type {
                case .needCreate:
                    guard let needID = entry.needID,
                          let requester = entry.payload["requesterUserID"]?.stringValue,
                          let name = entry.payload["itemName"]?.stringValue
                    else { continue }
                    if needs[needID] == nil {
                        needs[needID] = Need(requesterUserID: requester, itemName: name)
                    }
                    wanted[needID] = entry.integerValue
                        ?? entry.payload["wantedQuantity"]?.integerValue.flatMap { Int(exactly: $0) }
                    if let wcID = entry.wcID {
                        let unit = entry.payload["unitPrice"]?.integerValue.flatMap { Int(exactly: $0) }
                        for hash in Self.hashes(name: name, price: unit) {
                            itemNames[ItemRef(wcID: wcID, hash: hash)] = itemNames[ItemRef(wcID: wcID, hash: hash)] ?? name
                        }
                    }
                case .needWantedQuantity:
                    guard let needID = entry.needID else { continue }
                    previousWanted[entry.operationID] = wanted[needID] ?? 0
                    wanted[needID] = entry.integerValue
                case .needBuyerAllocation:
                    guard let needID = entry.needID,
                          let buyer = entry.payload["buyerUserID"]?.stringValue
                    else { continue }
                    let key = "\(needID.uuidString)|\(buyer)"
                    let previous = allocation[key] ?? 0
                    let value = entry.integerValue ?? 0
                    previousAllocation[entry.operationID] = previous
                    allocation[key] = value
                    if value < previous, buyer != entry.actorUserID {
                        // A takeover raises the actor's own claim on the same
                        // want in the same batch.
                        let nearby = ledger[(position + 1)..<min(ledger.count, position + 4)]
                        if nearby.contains(where: { other in
                            other.type == .needBuyerAllocation
                                && other.actorUserID == entry.actorUserID
                                && other.needID == needID
                                && other.payload["buyerUserID"]?.stringValue == entry.actorUserID
                        }) {
                            takeovers.insert(entry.operationID)
                        }
                    }
                case .needFulfilledQuantity:
                    previousFulfilled[entry.operationID] = entry.previousValue ?? 0
                case .circleCommunicationSet:
                    guard let wcID = entry.wcID, let key = entry.payload["key"]?.stringValue else { continue }
                    let path = "\(wcID)|\(key)"
                    let value = entry.payload["value"]
                    let isSoldOut = value == .boolean(true)
                        || value?.stringValue == SharedPlanMemberOutcome.unavailable.rawValue
                    if !isSoldOut { clearedSoldOut[entry.operationID] = soldOutMarks.contains(path) }
                    if isSoldOut { soldOutMarks.insert(path) } else { soldOutMarks.remove(path) }
                default:
                    continue
                }
            }
        }

        /// The item hashes a want may be filed under: by name, and by name
        /// and price when wants under one name carry different prices.
        static func hashes(name: String, price: Int?) -> [String] {
            let key = SharedPlanItemKey.key(for: name)
            var result = [SharedPlanItemKey.hash(key: key, splitPrice: nil)]
            if let price { result.append(SharedPlanItemKey.hash(key: key, splitPrice: price)) }
            return result
        }
    }
}
