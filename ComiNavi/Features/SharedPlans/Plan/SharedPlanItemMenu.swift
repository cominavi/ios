import Foundation

/// One circle's lists, in post order even if only some are on disk.
@MainActor
enum SharedPlanItemMenu {
    /// Publish all cached rows before asking for the first current list.
    /// A withdrawn list disappears, but a failed refresh keeps its rows.
    static func load(
        eventNumber: Int, postIDs: [String], store: ShinagakiAnalysisStore = .shared,
        publish: ([ShinagakiItemList.Item]) -> Void
    ) async {
        var lists = await store.storedLists(eventNumber: eventNumber, postIDs: postIDs)
        func rows() -> [ShinagakiItemList.Item] {
            var seen = Set<ShinagakiItemList.Item>()
            return postIDs.flatMap { lists[$0]?.items ?? [] }.filter { seen.insert($0).inserted }
        }
        guard !Task.isCancelled else { return }
        publish(rows())
        for id in postIDs {
            let list = await store.currentList(eventNumber: eventNumber, postID: id)
            guard !Task.isCancelled else { return }
            if lists[id] != list {
                lists[id] = list
                publish(rows())
            }
        }
    }
}

extension ShinagakiItemList.Item {
    /// The contents distinguish unnamed sets, in every member's language.
    var planName: String { name ?? ShinagakiItemText.names(contents) }

    enum PlanAction: Equatable {
        case add
        case meToo(SharedPlanBoard.Item)
        case inPlan
    }

    func planAction(in circle: SharedPlanBoard.Circle?, me: String?) -> PlanAction {
        let key = SharedPlanItemKey.key(for: planName)
        // Follow the board's grouping: distinct known prices split an item.
        // An unpriced want joins the oldest group with this exact key.
        guard let item = circle?.items.first(where: {
            $0.key == key && (priceJPY == nil || $0.listedPrice == nil || $0.listedPrice == priceJPY)
        }) else { return .add }
        return item.wants.contains { $0.requesterUserID == me } ? .inPlan : .meToo(item)
    }
}
