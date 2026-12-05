import Foundation

/// Turns the board into row values (design §5.2.4, §5.3). Pure, so the same
/// board always draws the same rows and the rules can be tested.
enum SharedPlanBoardRows {
    /// What a screen knows beyond the board.
    struct Context {
        var canEdit = true
        var disabledReason: String?
        /// Items with your own change not sent yet (§5.3.3).
        var unsentItemIDs: Set<String> = []
        /// Items a friend changed in the last 10 seconds (§7.2).
        var justChangedItemIDs: Set<String> = []
        var highlightGenerations: [String: Int] = [:]
    }

    static func itemID(wcID: Int, hash: String) -> String { "item:\(wcID):\(hash)" }

    /// Why a circle being combined cannot change yet (§3.6, §8.1).
    static var combiningReason: String {
        String(localized: "This circle is being combined. Try again in a moment.", table: "SharedPlans", comment: "Error")
    }

    /// Every wanted copy of the item is bought.
    static func isFullyBought(_ item: SharedPlanBoard.Item) -> Bool {
        item.wanted > 0 && item.bought >= item.wanted
    }

    /// The tick is your own errand while you are buying part of the item:
    /// filled once every copy you took is bought, whoever still has copies
    /// to buy. Otherwise it is the whole item (§5.3.3).
    static func isTicked(_ item: SharedPlanBoard.Item, me: String?) -> Bool {
        if let me {
            let mine = item.wants.compactMap { $0.buyer(me) }.filter { $0.allocation > 0 }
            if !mine.isEmpty { return mine.allSatisfy { $0.unbought == 0 } }
        }
        return isFullyBought(item)
    }

    static func isSoldOut(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) -> Bool {
        item.soldOut != nil || circle.soldOut != nil
    }

    /// The one verb an item row shows (§5.3.1).
    static func verb(
        for item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle
    ) -> SharedPlanItemRowData.Verb? {
        if item.hasOpenDecision { return .decide }
        if !item.wantsNeedingBuyer.isEmpty, !isSoldOut(item, in: circle) { return .illBuy }
        return nil
    }

    static func showsMeToo(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        me: String?
    ) -> Bool {
        guard let me else { return false }
        return !isSoldOut(item, in: circle)
            && !item.wants.contains { $0.requesterUserID == me }
    }

    static func chips(
        for item: SharedPlanBoard.Item,
        in board: SharedPlanBoard
    ) -> [SharedPlanChipLine.Chip] {
        SharedPlanText.wanters(of: item).map { wanter in
            SharedPlanChipLine.Chip(
                id: wanter.userID,
                member: board.member(wanter.userID),
                name: SharedPlanText.name(wanter.userID, in: board),
                quantity: wanter.quantity,
                isFullyBought: wanter.isFullyBought,
                isMe: wanter.userID == board.me
            )
        }
    }

    /// A standard item row.
    static func itemRow(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        context: Context
    ) -> SharedPlanItemRowData {
        let id = itemID(wcID: circle.key.wcID, hash: item.hash)
        let status = SharedPlanText.status(item.status, in: board)
        let editable = context.canEdit && !circle.isCombining
        let statusText = circle.isCombining
            ? String(localized: "Combining…", table: "SharedPlans", comment: "Status of a circle's items while two copies of the circle are combined")
            : status
        return SharedPlanItemRowData(
            wcID: circle.key.wcID,
            hash: item.hash,
            style: .standard,
            name: item.name,
            priceText: item.price.map(SharedPlanText.yen),
            showsAddPrice: item.price == nil && item.bought > 0,
            chips: chips(for: item, in: board),
            showsMeToo: showsMeToo(item, in: circle, me: board.me),
            glyph: circle.isCombining ? .combining : SharedPlanText.glyph(for: item.status),
            statusText: statusText,
            isUnsent: context.unsentItemIDs.contains(id),
            isJustChanged: context.justChangedItemIDs.contains(id),
            // Nothing at a circle being combined can change until it is done.
            verb: circle.isCombining ? nil : verb(for: item, in: circle),
            isTicked: isTicked(item, me: board.me),
            canEdit: editable,
            disabledReason: editable ? nil : context.disabledReason ?? combiningReason,
            accessibilityLabel: SharedPlanText.accessibilityLabel(for: item, in: board, status: statusText),
            highlightGeneration: context.highlightGenerations[id] ?? 0,
            removedBy: nil
        )
    }

    /// An errand row for the To Buy lens (§5.3.2): the people you buy for,
    /// with the quantities you claimed.
    static func errandRow(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        context: Context
    ) -> SharedPlanItemRowData {
        let standard = itemRow(item, in: circle, board: board, context: context)
        guard let me = board.me else { return standard }
        var order: [String] = []
        var claimed: [String: Int] = [:]
        var remaining: [String: Int] = [:]
        var addedBy: String?
        var otherBuyer: String?
        for want in item.wants {
            guard let mine = want.buyer(me), mine.allocation > 0 else { continue }
            if claimed[want.requesterUserID] == nil { order.append(want.requesterUserID) }
            claimed[want.requesterUserID, default: 0] += mine.allocation
            remaining[want.requesterUserID, default: 0] += mine.unbought
            if let assigner = mine.assignedByUserID, assigner != me { addedBy = assigner }
            if let other = want.buyers.first(where: { $0.userID != me && $0.unbought > 0 }) {
                otherBuyer = other.userID
            }
        }
        let chips = order.map { userID in
            SharedPlanChipLine.Chip(
                id: userID,
                member: board.member(userID),
                name: SharedPlanText.name(userID, in: board),
                quantity: claimed[userID] ?? 0,
                isFullyBought: (remaining[userID] ?? 0) == 0,
                isMe: userID == me
            )
        }
        var note: String?
        var verb = standard.verb
        if let otherBuyer {
            let who = SharedPlanText.name(otherBuyer, in: board)
            note = String(localized: "\(who) is also buying this", table: "SharedPlans", comment: "Errand row: someone else is buying the same want")
            verb = .decide
        } else if let addedBy {
            let who = SharedPlanText.name(addedBy, in: board)
            note = String(localized: "· added by \(who)", table: "SharedPlans", comment: "Errand row: who put the item on your list; starts with a separator")
        }
        return SharedPlanItemRowData(
            wcID: standard.wcID,
            hash: standard.hash,
            style: .errand(note: note),
            name: standard.name,
            priceText: standard.priceText,
            showsAddPrice: standard.showsAddPrice,
            chips: chips,
            showsMeToo: false,
            glyph: standard.glyph,
            statusText: standard.statusText,
            isUnsent: standard.isUnsent,
            isJustChanged: standard.isJustChanged,
            verb: verb == .decide ? .decide : nil,
            isTicked: standard.isTicked,
            canEdit: standard.canEdit,
            disabledReason: standard.disabledReason,
            accessibilityLabel: standard.accessibilityLabel,
            highlightGeneration: standard.highlightGeneration,
            removedBy: nil
        )
    }

    /// The circle row's second line: "East A04a · Wall".
    static func circleDetail(_ catalog: SharedPlanCatalogCircle?, otherComiket: Int?) -> String {
        if let otherComiket {
            return String(localized: "C\(otherComiket) circle", table: "SharedPlans", comment: "A circle whose catalog is not open; the argument is the Comiket number")
        }
        guard let catalog else { return "" }
        var parts: [String] = []
        if let space = catalog.space { parts.append(space) }
        if catalog.isWall {
            parts.append(String(localized: "Wall", table: "SharedPlans", comment: "A circle on the hall's outer wall"))
        }
        return parts.joined(separator: SharedPlanText.separator)
    }

    /// Bought out of shown items: "3 of 10 bought".
    static func boughtCount(_ items: [SharedPlanBoard.Item]) -> (bought: Int, total: Int) {
        (items.filter(isFullyBought).count, items.count)
    }
}
