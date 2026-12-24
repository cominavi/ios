import SwiftUI

/// A member's page (design §5.13): what they want and what they are buying,
/// circle by circle in walking order. Your own page is Your wants. The
/// owner can make someone else the owner or remove them.
struct SharedPlanPersonScreen: View {
    let model: SharedPlanPlanModel
    let userID: String
    let openCircle: (Int) -> Void
    var features: SharedPlanPresentationFeatures = .production
    /// Opens Who Owes Whom, or one debt's items (§5.13 Money).
    var openOwes: (String?) -> Void = { _ in }

    @State private var actions: SharedPlanActionCenter
    @State private var management: SharedPlanManagementModel
    @State private var openItem: SharedPlanItemReference?
    @State private var confirmation: Confirmation?
    @Environment(\.dismiss) private var dismiss

    private enum Confirmation: String, Identifiable {
        case makeOwner
        case remove
        var id: String { rawValue }
    }

    init(
        model: SharedPlanPlanModel,
        userID: String,
        features: SharedPlanPresentationFeatures = .production,
        openOwes: @escaping (String?) -> Void = { _ in },
        openCircle: @escaping (Int) -> Void
    ) {
        self.model = model
        self.userID = userID
        self.features = features
        self.openOwes = openOwes
        self.openCircle = openCircle
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
        _management = State(initialValue: SharedPlanManagementModel(planID: model.planID, features: features))
    }

    private var isMe: Bool { userID == model.me }
    private var member: SharedPlanMember? {
        model.store.membersByPlanID[model.planID]?.first { $0.userID == userID }
    }

    var body: some View {
        Group {
            if let board = model.board {
                SharedPlanList(
                    content: content(board),
                    handlers: handlers(board),
                    accessibilityIdentifier: isMe ? "shared-plan-your-wants" : "shared-plan-person"
                )
                .ignoresSafeArea(.container, edges: .vertical)
            } else {
                SharedPlanSkeleton()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(isMe
            ? String(localized: "Your wants", table: "SharedPlans", comment: "Row and page title: the items you want")
            : member?.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .sharedPlanActions(actions)
        .sheet(item: $openItem) { reference in
            SharedPlanItemSheet(model: model, reference: reference)
        }
        .task(id: model.planID) {
            if !isMe { await management.load(using: model.store) }
        }
        // An alert, not a confirmation dialog: on iOS 26 a dialog is a
        // popover, and these actions come from swipes and list rows it
        // cannot point at.
        .alert(
            confirmationTitle,
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { item in
            confirmationActions(item)
        } message: { item in
            Text(verbatim: confirmationMessage(item))
        }
        .onChange(of: member?.membershipStatus) { _, status in
            if status == .removed { dismiss() }
        }
    }

    // MARK: Rows

    private func wants(in circle: SharedPlanBoard.Circle) -> [SharedPlanBoard.Item] {
        circle.items.filter { $0.wants.contains { $0.requesterUserID == userID } }
    }

    private func errands(in circle: SharedPlanBoard.Circle) -> [SharedPlanBoard.Item] {
        circle.items.filter { $0.wants.contains { ($0.buyer(userID)?.allocation ?? 0) > 0 } }
    }

    private func content(_ board: SharedPlanBoard) -> SharedPlanListContent {
        let context = model.context
        var sections: [SharedPlanListContent.Section] = [
            .init(id: "header", kind: .header, rows: [
                .init(id: "header", content: .custom(id: "header", version: headerVersion), isNavigable: false),
            ]),
        ]
        let wanted = board.circles.reduce(0) { $0 + wants(in: $1).count }
        let buying = board.circles.reduce(0) { $0 + errands(in: $1).count }

        sections.append(title("wants", String(localized: "Wants · \(wanted)", table: "SharedPlans", comment: "Person page section header; the argument is a number of items")))
        if wanted == 0 {
            sections.append(.init(id: "wants-none", kind: .card, rows: [line(
                "wants-none",
                isMe
                    ? String(localized: "You don't want anything yet", table: "SharedPlans", comment: "Person page with no wants")
                    : String(localized: "Nothing wanted yet", table: "SharedPlans", comment: "Person page with no wants")
            )]))
        }
        for circle in board.circles {
            let items = wants(in: circle)
            guard !items.isEmpty else { continue }
            sections.append(circleSection("wants", circle: circle, board: board, rows: items.map {
                let data = SharedPlanBoardRows.itemRow($0, in: circle, board: board, context: context)
                return .init(id: data.id, content: .item(data), isNavigable: false)
            }))
        }

        sections.append(title("buying", String(localized: "Buying · \(buying)", table: "SharedPlans", comment: "Person page section header; the argument is a number of items")))
        if buying == 0 {
            sections.append(.init(id: "buying-none", kind: .card, rows: [line(
                "buying-none",
                String(localized: "Not buying anything yet", table: "SharedPlans", comment: "Person page with no errands")
            )]))
        }
        for circle in board.circles {
            let items = errands(in: circle)
            guard !items.isEmpty else { continue }
            sections.append(circleSection("buying", circle: circle, board: board, rows: items.map {
                let data = SharedPlanBoardRows.itemRow($0, in: circle, board: board, context: context)
                // The same item can be in both sections; IDs stay unique.
                return .init(id: "buying:" + data.id, content: .item(data), isNavigable: false)
            }))
        }

        if let money = moneyRow(board) {
            sections.append(title("money", String(localized: "Money", table: "SharedPlans", comment: "Person page section header: what you owe each other")))
            sections.append(.init(id: "money", kind: .card, rows: [money]))
        }

        if canAdminister {
            sections.append(.init(id: "owner", kind: .card, rows: [
                .init(id: "action:make-owner", content: .line(SharedPlanLineRowData(
                    symbol: "crown",
                    text: String(localized: "Make Owner…", table: "SharedPlans", comment: "Person page action"),
                    isAccent: true,
                    isSecondary: false
                )), isNavigable: false),
                .init(id: "action:remove", content: .line(SharedPlanLineRowData(
                    symbol: "person.badge.minus",
                    text: String(localized: "Remove from Plan…", table: "SharedPlans", comment: "Action on a person or a circle"),
                    isAccent: false,
                    isSecondary: false,
                    isDestructive: true
                )), isNavigable: false),
            ]))
        }
        return SharedPlanListContent(sections: sections)
    }

    /// "You owe Aoi · ¥2,000" on someone's page, your total on your own;
    /// nothing when it is zero.
    private func moneyRow(_ board: SharedPlanBoard) -> SharedPlanListContent.Row? {
        let settlement = SharedPlanSettlement.make(board: board)
        let text: String
        if isMe {
            guard let total = SharedPlanOwesScreen.total(for: board.me, in: settlement) else { return nil }
            text = total
        } else {
            guard let me = board.me, let debt = settlement.debt(between: me, and: userID) else { return nil }
            text = SharedPlanOwesScreen.title(debt, board: board) + SharedPlanText.separator + SharedPlanText.yen(debt.amount)
        }
        return .init(
            id: "money",
            content: .line(SharedPlanLineRowData(symbol: "yensign.circle", text: text, isAccent: false, isSecondary: false)),
            isNavigable: true
        )
    }

    private var canAdminister: Bool {
        !isMe
            && management.permitsMembershipAdministration
            && member?.membershipStatus == .active
            && member?.role != .owner
    }

    private func title(_ id: String, _ text: String) -> SharedPlanListContent.Section {
        .init(id: "\(id)-title", kind: .header, rows: [
            .init(id: "\(id)-title", content: .hallHeader(text), isNavigable: false),
        ])
    }

    private func line(_ id: String, _ text: String) -> SharedPlanListContent.Row {
        .init(id: id, content: .line(SharedPlanLineRowData(symbol: nil, text: text, isAccent: false, isSecondary: true)), isNavigable: false)
    }

    private func circleSection(
        _ prefix: String,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        rows: [SharedPlanListContent.Row]
    ) -> SharedPlanListContent.Section {
        let wcID = circle.key.wcID
        let name = model.circleName(wcID)
        let circleRow = SharedPlanListContent.Row(
            id: "\(prefix):circle:\(wcID)",
            content: .circle(SharedPlanCircleRowData(
                wcID: wcID,
                name: name,
                detail: SharedPlanBoardRows.circleDetail(model.catalog(wcID), otherComiket: model.otherComiket),
                isSoldOut: circle.soldOut != nil,
                itemCount: circle.items.count,
                hasCut: model.directory.cuts[wcID] != nil,
                accessibilityLabel: name
            )),
            isNavigable: true
        )
        return .init(id: "\(prefix):\(wcID)", kind: .card, rows: [circleRow] + rows)
    }

    private var headerVersion: Int {
        var hasher = Hasher()
        hasher.combine(member?.displayName)
        hasher.combine(member?.role == .owner)
        hasher.combine(member?.avatarURL)
        return hasher.finalize()
    }

    private func handlers(_ board: SharedPlanBoard) -> SharedPlanListHandlers {
        var handlers = SharedPlanItemHandlers.make(model: model, actions: actions) { openItem = $0 }
        // An item in Buying has the same row as in Wants, under another ID.
        let itemID: (String) -> String = { id in
            id.hasPrefix("buying:") ? String(id.dropFirst("buying:".count)) : id
        }
        let itemSelect = handlers.select
        let leading = handlers.leadingSwipe
        let trailing = handlers.trailingSwipe
        handlers.leadingSwipe = { leading(itemID($0)) }
        handlers.trailingSwipe = { trailing(itemID($0)) }
        handlers.contextMenu = { id in
            SharedPlanItemHandlers.itemMenu(id: itemID(id), model: model, actions: actions) { openItem = $0 }
        }
        handlers.select = { id in
            if id.contains(":circle:"), let wcID = Int(id.split(separator: ":").last ?? "") {
                openCircle(wcID)
            } else if id == "money" {
                guard let me = board.me, !isMe,
                      let debt = SharedPlanSettlement.make(board: board).debt(between: me, and: userID)
                else { return openOwes(nil) }
                openOwes(debt.id)
            } else if id == "action:make-owner" {
                confirmation = .makeOwner
            } else if id == "action:remove" {
                confirmation = .remove
            } else {
                itemSelect(itemID(id))
            }
        }
        handlers.custom = { id in
            guard id == "header" else { return AnyView(EmptyView()) }
            return AnyView(SharedPlanPersonHeader(
                face: board.member(userID),
                name: member?.displayName ?? board.member(userID)?.displayName ?? "",
                detail: member.map(Self.headerDetail) ?? ""
            ))
        }
        return handlers
    }

    /// "Joined Aug 2 · Owner".
    private static func headerDetail(_ member: SharedPlanMember) -> String {
        let date = member.joinedAt.formatted(.dateTime.month(.abbreviated).day())
        var parts = [String(localized: "Joined \(date)", table: "SharedPlans", comment: "When a person joined the plan; the argument is a date")]
        if member.role == .owner {
            parts.append(String(localized: "Owner", table: "SharedPlans", comment: "The plan's owner"))
        }
        return parts.joined(separator: SharedPlanText.separator)
    }

    // MARK: Confirmations

    private var confirmationTitle: String {
        let name = member?.displayName ?? ""
        switch confirmation {
        case .makeOwner:
            return String(localized: "Make \(name) the owner?", table: "SharedPlans", comment: "Confirmation title; the argument is a person")
        case .remove:
            return String(localized: "Remove \(name) from \(model.plan?.name ?? "")?", table: "SharedPlans", comment: "Confirmation title; the arguments are a person or a circle, and the plan name")
        case nil:
            return ""
        }
    }

    private func confirmationMessage(_ item: Confirmation) -> String {
        switch item {
        case .makeOwner:
            String(localized: "You become an editor. Only the owner can rename or archive the plan and remove people.", table: "SharedPlans", comment: "Confirmation message for Make Owner")
        case .remove:
            member.map { SharedPlanPeopleText.removalMessage(member: $0, board: model.board) } ?? ""
        }
    }

    @ViewBuilder
    private func confirmationActions(_ item: Confirmation) -> some View {
        if let member {
            switch item {
            case .makeOwner:
                Button {
                    Task {
                        await management.performConfirmed(
                            .transferOwnership(userID: member.userID, displayName: member.displayName),
                            using: model.store
                        )
                    }
                } label: {
                    Text("Make Owner", tableName: "SharedPlans", comment: "Confirmation button")
                }
            case .remove:
                Button(role: .destructive) {
                    Task {
                        await management.performConfirmed(
                            .revokeMember(userID: member.userID, displayName: member.displayName),
                            using: model.store
                        )
                    }
                } label: {
                    Text("Remove from Plan", tableName: "SharedPlans", comment: "Confirmation button")
                }
            }
        }
        Button(role: .cancel) {} label: {
            Text("Cancel", tableName: "SharedPlans", comment: "Button")
        }
    }
}

/// The Person page's header: a 72 pt face, the name, and when they joined.
private struct SharedPlanPersonHeader: View {
    let face: SharedPlanBoard.Member?
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            SharedPlanFace(member: face, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name)
                    .font(.title2.bold())
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// People the owner removed, each with Add Back (design §5.12).
struct SharedPlanRemovedPeopleScreen: View {
    let model: SharedPlanPlanModel
    var features: SharedPlanPresentationFeatures = .production
    @State private var management: SharedPlanManagementModel

    init(model: SharedPlanPlanModel, features: SharedPlanPresentationFeatures = .production) {
        self.model = model
        self.features = features
        _management = State(initialValue: SharedPlanManagementModel(planID: model.planID, features: features))
    }

    private var removed: [SharedPlanMember] {
        management.members
            .filter { $0.membershipStatus == .removed }
            .sorted { ($0.removedAt ?? .distantPast) > ($1.removedAt ?? .distantPast) }
    }

    var body: some View {
        List {
            Section {
                ForEach(removed) { member in
                    HStack {
                        SharedPlanMemberLine(
                            face: SharedPlanBoard.Member.identities(of: management.members)[member.userID],
                            name: member.displayName,
                            detail: member.removedAt.map {
                                String(localized: "Removed on \($0.formatted(.dateTime.month(.abbreviated).day()))", table: "SharedPlans", comment: "When a person was removed; the argument is a date")
                            } ?? ""
                        )
                        Button {
                            Task {
                                await management.perform(
                                    .reinstateMember(userID: member.userID, displayName: member.displayName),
                                    using: model.store
                                )
                            }
                        } label: {
                            Text("Add Back", tableName: "SharedPlans", comment: "Button: let a removed person into the plan again")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        .disabled(!management.permitsMembershipAdministration || management.isPerformingAction)
                    }
                }
            } footer: {
                Text("A person you add back sees the plan again and can edit it.", tableName: "SharedPlans", comment: "Footer of the removed people list")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Removed", tableName: "SharedPlans", comment: "Screen title: people removed from the plan"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.planID) { await management.load(using: model.store) }
    }
}
