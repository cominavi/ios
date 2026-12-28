import Foundation

/// A purchase from a parsed item list. Unnamed sets use the Japanese contents
/// when possible so different sets (and different app languages) stay distinct.
struct SharedPlanMenuItem: Equatable {
    let name: String
    let unitPrice: Int?
    let key: String

    init?(_ item: ShinagakiItemList.Item) {
        guard !item.isBonus || item.priceJPY != nil else { return nil }
        let title = item.planName.trimmingCharacters(in: .whitespacesAndNewlines)
        name = title.isEmpty
            ? String(localized: "Set", comment: "Several items sold together; shown when the item list gives the set no name")
            : Self.limitedName(title)
        unitPrice = item.priceJPY.flatMap { $0 > 0 ? $0 : nil }
        key = SharedPlanItemKey.key(for: name)
    }

    /// The parsed title can exceed the plan's limits. Keep both ends so
    /// volume numbers at the end of long titles still distinguish them.
    private static func limitedName(_ title: String) -> String {
        let length = SharedPlanAutomergeDocument.maximumItemNameLength
        let bytes = SharedPlanAutomergeDocument.maximumItemNameUTF8Bytes
        if title.count <= length, title.utf8.count <= bytes { return title }
        var count = min(title.count, length) - 1
        while count > 0 {
            let shortened = "\(title.prefix((count + 1) / 2))…\(title.suffix(count / 2))"
            if shortened.utf8.count <= bytes { return shortened }
            count -= 1
        }
        return "…"
    }

    /// A known price split identifies a specific edition. Otherwise a
    /// changed price on the menu alone does not make a second want.
    func existing(in circle: SharedPlanBoard.Circle?, me: String) -> SharedPlanItemReference? {
        guard let circle else { return nil }
        let matches = circle.items.filter { $0.key == key }
        let split = unitPrice.flatMap { price in matches.first { $0.splitPrice == price } }
        func mine(_ item: SharedPlanBoard.Item) -> Bool {
            item.wants.contains { $0.requesterUserID == me }
        }
        guard let item = split ?? matches.first(where: mine), mine(item) else { return nil }
        return SharedPlanItemReference(wcID: circle.key.wcID, hash: item.hash)
    }

    func writes(
        at key: SharedPlanCircleKey, circle: SharedPlanBoard.Circle?, me: String,
        retained: SharedPlanBoardSource.Circle? = nil
    ) throws -> SharedPlanWritePlan {
        guard circle?.isCombining != true, retained != nil || circle?.isRemovedPendingDecision != true else {
            throw SharedPlanWritePlanError.combining
        }
        let need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: me, itemName: name, unitPrice: unitPrice, wantedQuantity: 1
        )
        var plan = SharedPlanWritePlan(circle: key)
        if circle == nil || retained != nil {
            plan.steps.append(.init(mutation: .setCirclePresence(key, .active), undo: .activatedCircle(previous: retained)))
            if existing(in: circle, me: me) != nil { return plan }
        }
        plan.steps.append(.init(mutation: .createNeed(need, circle: key), undo: .createdNeed(needID: need.id)))
        return plan
    }
}
