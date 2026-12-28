import Foundation

/// A purchase from a parsed item list. Unnamed sets use the Japanese contents
/// when possible so different sets (and different app languages) stay distinct.
struct SharedPlanMenuItem: Equatable {
    let name: String
    let unitPrice: Int?
    let key: String

    init?(_ item: ShinagakiItemList.Item) {
        guard !item.isBonus || item.priceJPY != nil else { return nil }
        let title = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty {
            name = Self.planName(title)
        } else {
            let contents = item.contents.map {
                $0.quantity > 1 ? "\($0.name) ×\($0.quantity)" : $0.name
            }.joined(separator: " + ").trimmingCharacters(in: .whitespacesAndNewlines)
            name = contents.isEmpty
                ? String(localized: "Set", comment: "Several items sold together; shown when the item list gives the set no name")
                : Self.planName(contents)
        }
        unitPrice = item.priceJPY.flatMap { $0 > 0 ? $0 : nil }
        key = SharedPlanItemKey.key(for: name)
    }

    /// The parsed title can exceed the plan's limits. Keep both ends so
    /// volume numbers at the end of long titles still distinguish them.
    private static func planName(_ title: String) -> String {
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

    /// A price split has its own sheet. Prefer the matching split if I have
    /// several, but never add a second want just because the price changed.
    func existing(in circle: SharedPlanBoard.Circle?, me: String) -> SharedPlanItemReference? {
        guard let circle else { return nil }
        let matches = circle.items.filter {
            $0.key == key && $0.wants.contains { $0.requesterUserID == me }
        }
        guard let item = matches.first(where: { $0.splitPrice == unitPrice }) ?? matches.first else { return nil }
        return SharedPlanItemReference(wcID: circle.key.wcID, hash: item.hash)
    }

    func writes(at key: SharedPlanCircleKey, circle: SharedPlanBoard.Circle?, me: String) throws -> SharedPlanWritePlan {
        guard circle?.isCombining != true, circle?.isRemovedPendingDecision != true else {
            throw SharedPlanWritePlanError.combining
        }
        let need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: me, itemName: name, unitPrice: unitPrice, wantedQuantity: 1
        )
        var plan = SharedPlanWritePlan(circle: key)
        if circle == nil {
            plan.steps.append(.init(mutation: .setCirclePresence(key, .active), undo: .createdCircle))
        }
        plan.steps.append(.init(mutation: .createNeed(need, circle: key), undo: .createdNeed(needID: need.id)))
        return plan
    }
}
