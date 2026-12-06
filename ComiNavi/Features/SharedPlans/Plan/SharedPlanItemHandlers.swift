import SwiftUI

/// Row handlers shared by every list of item rows.
@MainActor
enum SharedPlanItemHandlers {
    static func make(
        model: SharedPlanPlanModel,
        actions: SharedPlanActionCenter,
        openItem: @escaping (SharedPlanItemReference) -> Void,
        openDecision: ((SharedPlanDecideReference) -> Void)? = nil
    ) -> SharedPlanListHandlers {
        var handlers = SharedPlanListHandlers()
        handlers.select = { id in
            guard let reference = reference(id) else { return }
            openItem(reference)
        }
        handlers.itemActions = { data in
            SharedPlanItemRowActions(
                tick: { withItem(data, model) { actions.tick($0, in: $1) } },
                meToo: { withItem(data, model) { actions.meToo($0, in: $1) } },
                verb: {
                    switch data.verb {
                    case .illBuy: withItem(data, model) { actions.illBuy($0, in: $1) }
                    case .decide:
                        // A removal that settles itself has no question;
                        // the item sheet says what is going on.
                        if let openDecision,
                           let decision = model.openDecision(wcID: data.wcID, hash: data.hash)
                        {
                            openDecision(SharedPlanDecideReference(id: decision.id))
                        } else {
                            openItem(SharedPlanItemReference(wcID: data.wcID, hash: data.hash))
                        }
                    case nil: openItem(SharedPlanItemReference(wcID: data.wcID, hash: data.hash))
                    }
                },
                addPrice: { withItem(data, model) { actions.addPrice($0, in: $1) } },
                changeQuantity: { openItem(SharedPlanItemReference(wcID: data.wcID, hash: data.hash)) },
                soldOut: { withItem(data, model) { actions.setSoldOut($0, in: $1, true) } },
                explainDisabled: { actions.explain($0) }
            )
        }
        handlers.leadingSwipe = { id in
            guard let (item, _) = lookup(id, model), model.disabledReason == nil else { return [] }
            let ticked = SharedPlanBoardRows.isTicked(item, me: model.me)
            return [SharedPlanRowAction(
                title: ticked
                    ? String(localized: "Not Bought", table: "SharedPlans", comment: "Un-ticks an item: a swipe action, and the confirmation for someone else's purchase")
                    : String(localized: "Bought", table: "SharedPlans", comment: "Swipe action: tick"),
                systemImage: ticked ? "arrow.uturn.backward.circle" : "checkmark.circle",
                style: ticked ? .normal : .accent
            ) {
                guard let (item, circle) = lookup(id, model) else { return }
                actions.tick(item, in: circle)
            }]
        }
        handlers.trailingSwipe = { id in
            guard let (item, circle) = lookup(id, model), model.disabledReason == nil else { return [] }
            let soldOut = item.soldOut != nil
            return [SharedPlanRowAction(
                title: soldOut
                    ? String(localized: "Available Again", table: "SharedPlans", comment: "Action: clear sold out")
                    : String(localized: "Sold Out", table: "SharedPlans", comment: "Item sheet section and swipe action"),
                systemImage: soldOut ? "arrow.uturn.backward" : "xmark.circle",
                isEnabled: soldOut || circle.canAddMark || circle.communication[item.soldOutKey] != nil
            ) {
                guard let (item, circle) = lookup(id, model) else { return }
                actions.setSoldOut(item, in: circle, item.soldOut == nil)
            }]
        }
        handlers.contextMenu = { id in
            itemMenu(id: id, model: model, actions: actions, openItem: openItem)
        }
        handlers.cut = { model.directory.cuts[$0] }
        return handlers
    }

    static func itemMenu(
        id: String,
        model: SharedPlanPlanModel,
        actions: SharedPlanActionCenter,
        openItem: @escaping (SharedPlanItemReference) -> Void
    ) -> [SharedPlanRowAction] {
        guard let (item, circle) = lookup(id, model), let board = model.board else { return [] }
        let canEdit = model.disabledReason == nil && !circle.isCombining
        var menu: [SharedPlanRowAction] = []
        let ticked = SharedPlanBoardRows.isTicked(item, me: board.me)
        menu.append(SharedPlanRowAction(
            title: ticked
                ? String(localized: "Mark as Not Bought", table: "SharedPlans", comment: "Action")
                : String(localized: "Mark as Bought", table: "SharedPlans", comment: "Action"),
            systemImage: ticked ? "arrow.uturn.backward.circle" : "checkmark.circle",
            isEnabled: canEdit
        ) { actions.tick(item, in: circle) })
        if SharedPlanBoardRows.verb(for: item, in: circle) == .illBuy {
            menu.append(SharedPlanRowAction(
                title: String(localized: "I'll Buy", table: "SharedPlans", comment: "Verb: you will buy the item"),
                systemImage: "bag",
                isEnabled: canEdit
            ) { actions.illBuy(item, in: circle) })
        }
        if SharedPlanBoardRows.showsMeToo(item, in: circle, me: board.me) {
            menu.append(SharedPlanRowAction(
                title: String(localized: "Me Too", table: "SharedPlans", comment: "Verb: you want the item too"),
                systemImage: "plus",
                isEnabled: canEdit
            ) { actions.meToo(item, in: circle) })
        }
        menu.append(SharedPlanRowAction(
            title: item.soldOut == nil
                ? String(localized: "Mark as Sold Out", table: "SharedPlans", comment: "Action")
                : String(localized: "Available Again", table: "SharedPlans", comment: "Action: clear sold out"),
            systemImage: item.soldOut == nil ? "xmark.circle" : "arrow.uturn.backward",
            isEnabled: canEdit
        ) { actions.setSoldOut(item, in: circle, item.soldOut == nil) })
        menu.append(SharedPlanRowAction(
            title: String(localized: "Open Item", table: "SharedPlans", comment: "Action"),
            systemImage: "info.circle"
        ) { openItem(SharedPlanItemReference(wcID: circle.key.wcID, hash: item.hash)) })
        return menu
    }

    /// A circle row's context menu (§5.2.6): the circle page and the map
    /// when the circle is in the open catalog, then the circle's actions.
    static func circleMenu(
        wcID: Int,
        model: SharedPlanPlanModel,
        actions: SharedPlanActionCenter,
        openCirclePage: @escaping (Int) -> Void
    ) -> [SharedPlanRowAction] {
        guard let board = model.board, let circle = board.circle(wcID) else { return [] }
        let canEdit = model.disabledReason == nil && !circle.isCombining
        let name = model.circleName(wcID)
        var menu: [SharedPlanRowAction] = []
        if model.hasCirclePage(wcID) {
            menu.append(SharedPlanRowAction(
                title: String(localized: "Circle Page", table: "SharedPlans", comment: "The circle's catalog page: the Circle screen header's label and a circle row's menu item"),
                systemImage: "doc.text"
            ) { openCirclePage(wcID) })
            menu.append(SharedPlanRowAction(
                title: String(localized: "Show on Map", table: "SharedPlans", comment: "Circle screen menu item: switch to the Map tab at this circle's space"),
                systemImage: "map"
            ) { model.showOnMap(wcID) })
        }
        menu.append(SharedPlanRowAction(
            title: circle.soldOut == nil
                ? String(localized: "Everything Here Sold Out", table: "SharedPlans", comment: "Circle action")
                : String(localized: "Available Again", table: "SharedPlans", comment: "Action: clear sold out"),
            systemImage: circle.soldOut == nil ? "xmark.circle" : "arrow.uturn.backward",
            isEnabled: canEdit,
            startsGroup: !menu.isEmpty
        ) { actions.setEverythingSoldOut(circle, circleName: name, circle.soldOut == nil) })
        if let me = board.me,
           circle.items.contains(where: { $0.wants.contains { ($0.buyer(me)?.unbought ?? 0) > 0 } })
        {
            menu.append(SharedPlanRowAction(
                title: String(localized: "I Can't Get My Items Here", table: "SharedPlans", comment: "Circle menu item"),
                systemImage: "bag.badge.minus",
                style: .destructive,
                isEnabled: canEdit
            ) { actions.cantGetHere(circle, circleName: name) })
        }
        return menu
    }

    static func reference(_ id: String) -> SharedPlanItemReference? {
        let parts = id.split(separator: ":")
        guard parts.count == 3, parts[0] == "item", let wcID = Int(parts[1]) else { return nil }
        return SharedPlanItemReference(wcID: wcID, hash: String(parts[2]))
    }

    static func lookup(
        _ id: String,
        _ model: SharedPlanPlanModel
    ) -> (SharedPlanBoard.Item, SharedPlanBoard.Circle)? {
        guard let reference = reference(id),
              let circle = model.board?.circle(reference.wcID),
              let item = circle.items.first(where: { $0.hash == reference.hash })
        else { return nil }
        return (item, circle)
    }

    private static func withItem(
        _ data: SharedPlanItemRowData,
        _ model: SharedPlanPlanModel,
        _ perform: (SharedPlanBoard.Item, SharedPlanBoard.Circle) -> Void
    ) {
        guard let (item, circle) = lookup(data.id, model) else { return }
        perform(item, circle)
    }
}
