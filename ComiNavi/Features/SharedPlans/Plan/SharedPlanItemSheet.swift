import SwiftUI

/// Where an item sheet points: an item of one circle.
struct SharedPlanItemReference: Identifiable, Hashable {
    let wcID: Int
    let hash: String
    var id: String { SharedPlanBoardRows.itemID(wcID: wcID, hash: hash) }
}

/// Keep the original wants first through a merge and Undo. Removing a
/// priced want can also change the hash of the surviving, unpriced wants.
struct SharedPlanItemSelection {
    private var hash: String
    private var needIDs: [UUID] = []

    init(hash: String) { self.hash = hash }

    func item(in circle: SharedPlanBoard.Circle) -> SharedPlanBoard.Item? {
        for id in needIDs {
            if let item = circle.items.first(where: { $0.wants.contains { $0.needID == id } }) {
                return item
            }
        }
        return circle.items.first { $0.hash == hash }
    }

    mutating func follow(_ item: SharedPlanBoard.Item) {
        hash = item.hash
        let current = item.wants.map(\.needID)
        let visible = Set(current)
        let previous = Set(needIDs)
        needIDs = needIDs.filter(visible.contains) + current.filter { !previous.contains($0) }
    }
}

/// Everything about one item, with every action visible (design §5.6).
struct SharedPlanItemSheet: View {
    let model: SharedPlanPlanModel
    let reference: SharedPlanItemReference

    @State private var actions: SharedPlanActionCenter
    @State private var editing = false
    @State private var selection: SharedPlanItemSelection
    @State private var showsUnsentChanges = false
    @State private var isRetrying = false
    @State private var retryFailure: String?
    @State private var decide: SharedPlanDecideReference?
    /// The bottom bar's measured height. At accessibility sizes its
    /// capsules stack and grow, and the toast must clear them.
    @State private var barHeight: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(model: SharedPlanPlanModel, reference: SharedPlanItemReference) {
        self.model = model
        self.reference = reference
        _selection = State(initialValue: SharedPlanItemSelection(hash: reference.hash))
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    private var board: SharedPlanBoard? { model.board }
    private var circle: SharedPlanBoard.Circle? { board?.circle(reference.wcID) }
    private var item: SharedPlanBoard.Item? {
        guard let circle else { return nil }
        return selection.item(in: circle)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let board, let circle, let item {
                    content(item: item, circle: circle, board: board)
                } else {
                    removed
                }
            }
            .navigationTitle(item?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SharedPlanItemSubtitle(text: subtitle))
            .toolbar { toolbar }
            .navigationDestination(isPresented: $showsUnsentChanges) {
                SharedPlanUnsentScreen(model: model)
            }
        }
        .sharedPlanSheetDetents(Self.detents)
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        // The toast sits above the bottom bar: the capsule row, 50 pt and
        // its 8 pt margin, and the reason line above it.
        .sharedPlanActions(actions, toastClearance: toastClearance)
        .onChange(of: item, initial: true) { _, item in
            if let item { selection.follow(item) }
        }
        .sheet(isPresented: $editing) {
            if let item, let circle {
                SharedPlanEditNameSheet(item: item) { name, price in
                    actions.editNameAndPrice(of: item, in: circle, name: name, price: price)
                }
                .disabled(!canEdit)
            }
        }
        .sheet(item: $decide) { reference in
            SharedPlanDecideSheet(model: model, actions: actions, decisionID: reference.id)
        }
    }

    private var toastClearance: CGFloat {
        guard let board, let circle, let item else { return 0 }
        let bar = bottomBar(item: item, circle: circle, board: board)
        let fixed = Self.toastClearance(hasStep: bar.step != .none, showsSoldOut: bar.showsSoldOut, reason: bar.reason)
        // The bar sits 8 pt above the sheet's bottom.
        return fixed > 0 ? max(fixed, barHeight + 8) : 0
    }

    /// The capsules side by side; at accessibility sizes one above the
    /// other, so neither is pushed past the sheet's edge.
    private var capsuleLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    /// How far the Undo toast sits above the sheet's bottom: over the
    /// capsule row (a step, Sold Out, or both) and the reason line.
    static func toastClearance(hasStep: Bool, showsSoldOut: Bool, reason: String?) -> CGFloat {
        switch (hasStep || showsSoldOut, reason != nil) {
        case (true, false): 58
        case (true, true): 84
        case (false, true): 30
        case (false, false): 0
        }
    }

    private var subtitle: String {
        let name = model.circleName(reference.wcID)
        guard let space = model.catalog(reference.wcID)?.space else { return name }
        return name + SharedPlanText.separator + space
    }

    /// Leave room for both counts and the first buyer on a one-want item.
    static let detents: Set<PresentationDetent> = [.fraction(0.8), .large]

    private var canEdit: Bool {
        disabledReason == nil
    }

    /// Why the sheet's actions are off, shown above the bottom capsule.
    private var disabledReason: String? {
        if let reason = model.disabledReason { return reason }
        return circle?.isCombining == true ? SharedPlanBoardRows.combiningReason : nil
    }

    // MARK: Content

    private func content(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        List {
            summary(item: item, circle: circle, board: board)
            wantsSection(item: item, circle: circle, board: board)
            buyingSection(item: item, circle: circle, board: board)
        }
        .listStyle(.insetGrouped)
        // The summary sits right under the title, not a section gap below.
        .contentMargins(.top, 4, for: .scrollContent)
        .listSectionSpacing(.compact)
        .contentMargins(.bottom, max(0, actions.toastHeight - toastClearance), for: .scrollContent)
        .modifier(SharedPlanHardBottomEdge())
        .modifier(SharedPlanBottomBar {
            // With nothing to show the bar is empty: the summary at the top
            // already says the status, and rows never pass under a bar
            // that only repeats it.
            let bar = bottomBar(item: item, circle: circle, board: board)
            let step = bar.step
            let showsSoldOut = bar.showsSoldOut
            if case .rejectedLocalChanges = model.store.documentSnapshots[model.planID]?.syncIssue {
                recoveryBar
                    .padding(.top, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            } else if bar.reason != nil || step != .none || showsSoldOut {
                VStack(spacing: 6) {
                    if let reason = bar.reason {
                        Text(verbatim: reason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    capsuleLayout {
                        bottomAction(step, item: item, circle: circle)
                        if showsSoldOut {
                            soldOutButton(
                                item: item,
                                circle: circle,
                                isAlone: step == .none || dynamicTypeSize.isAccessibilitySize
                            )
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            }
        })
    }

    private var recoveryBar: some View {
        VStack(spacing: 8) {
            Text("The server couldn’t verify a change. Your edits are still on this device.", tableName: "SharedPlans", comment: "Why plan editing paused after a rejected change")
                .font(.footnote)
                .multilineTextAlignment(.center)
            if let retryFailure {
                Text(verbatim: retryFailure).font(.footnote).foregroundStyle(.secondary)
            }
            capsuleLayout {
                SharedPlanPrimaryButton(
                    title: String(localized: "Retry Sharing", table: "SharedPlans", comment: "Reapply unsent changes to the latest plan"),
                    systemImage: "arrow.clockwise", isEnabled: !isRetrying
                ) {
                    isRetrying = true
                    retryFailure = nil
                    Task {
                        defer { isRetrying = false }
                        do {
                            try await model.store.rebaseUnsyncedContent(planID: model.planID)
                        } catch {
                            guard !SharedPlanErrorHandling.isCancellation(error) else { return }
                            retryFailure = error.localizedDescription
                        }
                    }
                }
                SharedPlanSecondaryButton(
                    title: String(localized: "Details", table: "SharedPlans", comment: "Open recovery options for unsent changes"),
                    isEnabled: !isRetrying
                ) { showsUnsentChanges = true }
                .accessibilityIdentifier("shared-plan-recovery-details")
            }
        }
    }

    /// What the bottom bar shows. The toast clearance reads the same
    /// values, so the Undo toast never covers the bar.
    private func bottomBar(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> (step: NextStep, showsSoldOut: Bool, reason: String?) {
        (
            nextStep(item: item, circle: circle, board: board),
            !SharedPlanBoardRows.isSoldOut(item, in: circle),
            disabledReason ?? marksFullReason(item: item, circle: circle)
        )
    }

    private func summary(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: amounts(item))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                // The status keeps two lines' room, so a longer sentence
                // after I'll Buy never pushes the wants down while you tap
                // in the sheet (§7.4). The room sits last, above the next
                // section, where it reads as spacing.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: SharedPlanText.glyph(for: item.status).systemName)
                        .foregroundStyle(glyphColor(item.status))
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(verbatim: SharedPlanText.status(of: item, wcID: circle.key.wcID, in: board))
                            .font(.headline)
                    } else {
                        Text(verbatim: SharedPlanText.status(of: item, wcID: circle.key.wcID, in: board))
                            .font(.headline)
                            .lineLimit(2, reservesSpace: true)
                    }
                }
                if item.price == nil, item.bought > 0 {
                    Button {
                        actions.addPrice(item, in: circle)
                    } label: {
                        Text("Add Price", tableName: "SharedPlans")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canEdit)
                    .padding(.top, 4)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
            .accessibilityElement(children: .combine)
        }
    }

    /// "¥500 × 3 · ¥1,500 in all": the price and the count with no counter
    /// word, which no one word fits for every item (§5.6).
    private func amounts(_ item: SharedPlanBoard.Item) -> String {
        var parts: [String] = []
        if let price = item.price {
            parts.append(String(localized: "\(SharedPlanText.yen(price)) × \(item.wanted)", table: "SharedPlans", comment: "Item sheet: the price of one copy times how many are wanted, like ¥500 × 3"))
        } else {
            parts.append(String(localized: "\(item.wanted) wanted", table: "SharedPlans", comment: "Item sheet: how many copies are wanted, when the item has no price"))
        }
        if let price = item.price, item.wanted > 1 {
            parts.append(String(localized: "\(SharedPlanText.yen(price * item.wanted)) in all", table: "SharedPlans", comment: "Item sheet: the price of every copy"))
        }
        return parts.joined(separator: SharedPlanText.separator)
    }

    private func wantsSection(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        Section {
            ForEach(item.wants) { want in
                wantRow(want, item: item, circle: circle, board: board)
            }
            let requesters = Set(item.wants.map(\.requesterUserID))
            let others = board.activeMembers.filter { $0.userID != board.me && !requesters.contains($0.userID) }
            if !others.isEmpty {
                Menu {
                    ForEach(others) { member in
                        Button {
                            actions.addWant(for: member.userID, item: item, in: circle)
                        } label: {
                            Text(verbatim: member.displayName)
                        }
                    }
                } label: {
                    Label {
                        Text("Add for Someone…", tableName: "SharedPlans", comment: "Item sheet: choose a teammate to add a want for")
                    } icon: {
                        Image(systemName: "person.badge.plus")
                    }
                    .foregroundStyle(Color.sharedPlanAccentText)
                }
                .accessibilityIdentifier("shared-plan-add-for-someone")
                .disabled(!canEdit)
            }
            // When I Want This Too is the bottom action, it is not repeated here.
            if let me = board.me, !requesters.contains(me),
               nextStep(item: item, circle: circle, board: board) != .wantToo {
                Button {
                    actions.meToo(item, in: circle)
                } label: {
                    Label {
                        Text("I Want This Too", tableName: "SharedPlans", comment: "Item sheet: add a want for yourself")
                    } icon: {
                        Image(systemName: "plus.circle")
                    }
                    .foregroundStyle(Color.sharedPlanAccentText)
                }
                .disabled(!canEdit)
            }
        } header: {
            Text("Who Wants It", tableName: "SharedPlans", comment: "Item sheet section")
        }
    }

    private func wantRow(
        _ want: SharedPlanBoard.Want,
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        let name = SharedPlanText.name(want.requesterUserID, in: board)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SharedPlanFace(member: board.member(want.requesterUserID), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name)
                    Text(verbatim: SharedPlanText.wantLine(want, in: board))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if canEdit {
                    Button(role: .destructive) {
                        actions.removeWant(want, item: item, in: circle)
                    } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(want.requesterUserID == board.me
                        ? Text("Remove My Want", tableName: "SharedPlans", comment: "Button")
                        : Text("Remove \(name)'s Want", tableName: "SharedPlans", comment: "Remove one teammate's want"))
                    .accessibilityIdentifier("shared-plan-remove-want-\(want.needID)")
                }
            }
            layout {
                countControl(
                    .wanted, name: name, quantity: want.wanted,
                    range: 1 ... SharedPlanWritePlanner.maximumQuantity, want: want, item: item, circle: circle
                )
                countControl(
                    .bought, name: name, quantity: want.bought,
                    range: 0 ... want.wanted, want: want, item: item, circle: circle
                )
            }
        }
    }

    private func countControl(
        _ count: SharedPlanActionCenter.Count, name: String, quantity: Int, range: ClosedRange<Int>,
        want: SharedPlanBoard.Want, item: SharedPlanBoard.Item, circle: SharedPlanBoard.Circle
    ) -> some View {
        let label = count == .wanted
            ? Text("Wanted \(quantity)", tableName: "SharedPlans", comment: "Item sheet: number wanted")
            : Text("Bought \(quantity)", tableName: "SharedPlans", comment: "Item sheet: number bought")
        return VStack(spacing: 4) {
            label.font(.subheadline.weight(.medium)).monospacedDigit()
                .contentTransition(.numericText(value: Double(quantity)))
            if canEdit {
                Stepper(value: Binding(
                    get: { quantity },
                    set: { actions.adjust(count, by: $0 - quantity, for: want, item: item, in: circle) }
                ), in: range) {
                    if count == .wanted {
                        Text("Wanted by \(name)", tableName: "SharedPlans", comment: "Who wants the item")
                    } else {
                        Text("Bought for \(name)", tableName: "SharedPlans", comment: "How many were bought for this member")
                    }
                }
                .labelsHidden()
                .accessibilityValue(Text(verbatim: quantity.formatted()))
                .accessibilityIdentifier("shared-plan-\(count)-\(want.needID)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func buyingSection(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        // Keep the rows in place while people tap + on several of them.
        let members = board.activeMembers
        let quantities = item.buyerQuantities
        return Section {
            ForEach(members) { member in
                SharedPlanBuyerRow(
                    member: member,
                    members: members,
                    board: board,
                    quantity: quantities[member.userID] ?? 0,
                    wanted: item.wanted,
                    canEdit: canEdit,
                    edit: { actions.editBuyer(member.userID, $0, of: item, in: circle) },
                    enterQuantity: { actions.enterBuyerQuantity(member.userID, of: item, in: circle) }
                )
            }
        } header: {
            HStack {
                Text("Buying", tableName: "SharedPlans", comment: "Item sheet section")
                Spacer()
                Text(verbatim: "\(quantities.values.reduce(0, +)) / \(item.wanted)")
                    .monospacedDigit()
            }
        }
    }

    // MARK: Bottom action

    /// The circle has no room for one more mark, so Sold Out is off.
    private func marksFullReason(item: SharedPlanBoard.Item, circle: SharedPlanBoard.Circle) -> String? {
        guard !SharedPlanBoardRows.isSoldOut(item, in: circle), !canMarkSoldOut(item: item, circle: circle) else { return nil }
        return String(localized: "This circle can't hold more marks.", table: "SharedPlans", comment: "Error: the circle's mark budget is full")
    }

    private func canMarkSoldOut(item: SharedPlanBoard.Item, circle: SharedPlanBoard.Circle) -> Bool {
        circle.canAddMark || circle.communication[item.soldOutKey] != nil
    }

    /// The secondary capsule beside the next step (§5.6 Bottom): grey, so
    /// the next step stays the one lime action. It asks before marking.
    private func soldOutButton(item: SharedPlanBoard.Item, circle: SharedPlanBoard.Circle, isAlone: Bool) -> some View {
        SharedPlanSecondaryButton(
            title: String(localized: "Sold Out", table: "SharedPlans", comment: "Item sheet section and swipe action"),
            systemImage: "xmark.circle",
            fillsWidth: isAlone,
            isEnabled: canEdit && canMarkSoldOut(item: item, circle: circle)
        ) { actions.setSoldOut(item, in: circle, true) }
        .accessibilityIdentifier("shared-plan-item-sold-out")
    }

    private enum NextStep: Equatable { case decide(String), markBought, illBuy, wantToo, none }

    /// The item's next step for you, first match wins (§5.6 Bottom).
    private func nextStep(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> NextStep {
        if let decision = model.openDecision(wcID: circle.key.wcID, hash: item.hash) {
            return .decide(decision.id)
        }
        let capacity = SharedPlanWritePlanner.boughtCapacity(item, me: board.me ?? "")
        if capacity.ownUnbought > 0 { return .markBought }
        if !item.wantsNeedingBuyer.isEmpty, !SharedPlanBoardRows.isSoldOut(item, in: circle) { return .illBuy }
        if SharedPlanBoardRows.showsMeToo(item, in: circle, me: board.me) { return .wantToo }
        return .none
    }

    @ViewBuilder
    private func bottomAction(
        _ step: NextStep,
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle
    ) -> some View {
        switch step {
        case .decide(let id):
            SharedPlanPrimaryButton(
                title: String(localized: "Decide", table: "SharedPlans", comment: "Verb: settle a disagreement about the item"),
                systemImage: "exclamationmark.triangle",
                isEnabled: true
            ) { decide = SharedPlanDecideReference(id: id) }
        case .markBought:
            SharedPlanPrimaryButton(
                title: String(localized: "Mark as Bought", table: "SharedPlans", comment: "Action"),
                systemImage: "checkmark.circle",
                isEnabled: canEdit
            ) { actions.tick(item, in: circle) }
        case .illBuy:
            SharedPlanPrimaryButton(
                title: String(localized: "I'll Buy", table: "SharedPlans", comment: "Verb: you will buy the item"),
                systemImage: "bag",
                isEnabled: canEdit
            ) { actions.illBuy(item, in: circle) }
        case .wantToo:
            SharedPlanPrimaryButton(
                title: String(localized: "I Want This Too", table: "SharedPlans", comment: "Item sheet: add a want for yourself"),
                systemImage: "plus",
                isEnabled: canEdit
            ) { actions.meToo(item, in: circle) }
        case .none:
            EmptyView()
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            SheetCloseButton { dismiss() }
        }
        ToolbarItem(placement: .primaryAction) {
            if let item, let circle {
                Menu {
                    moreMenu(item: item, circle: circle)
                } label: {
                    Label {
                        Text("More", tableName: "SharedPlans", comment: "Menu button")
                    } icon: {
                        Image(systemName: "ellipsis")
                    }
                }
                .accessibilityIdentifier("shared-plan-item-more")
            }
        }
    }

    @ViewBuilder
    private func moreMenu(item: SharedPlanBoard.Item, circle: SharedPlanBoard.Circle) -> some View {
        Button {
            editing = true
        } label: {
            Label {
                Text("Edit Name and Price", tableName: "SharedPlans", comment: "Item sheet menu")
            } icon: {
                Image(systemName: "pencil")
            }
        }
        .accessibilityIdentifier("shared-plan-edit-item")
        .disabled(!canEdit)
        if item.soldOut != nil {
            Button {
                actions.setSoldOut(item, in: circle, false)
            } label: {
                Label {
                    Text("Available Again", tableName: "SharedPlans", comment: "Action: clear sold out")
                } icon: {
                    Image(systemName: "arrow.uturn.backward")
                }
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("shared-plan-item-available-again")
        }
        Divider()
        Button(role: .destructive) {
            actions.removeForEveryone(item, in: circle)
        } label: {
            Text("Remove for Everyone…", tableName: "SharedPlans", comment: "Item sheet menu")
            Image(systemName: "trash")
        }
        .disabled(!canEdit)
    }

    // MARK: Removed

    private var removed: some View {
        ContentUnavailableView {
            Label {
                Text("This item was removed", tableName: "SharedPlans", comment: "Item sheet after someone removed the item")
            } icon: {
                Image(systemName: "minus.circle")
            }
        }
    }

    private func glyphColor(_ status: SharedPlanBoard.Status) -> Color {
        switch SharedPlanText.glyph(for: status) {
        case .decision: .sharedPlanDecision
        case .bought: .sharedPlanAccentText
        case .soldOut, .needsBuyer: .secondary
        case .buying: .primary
        }
    }
}

private struct SharedPlanBuyerRow: View {
    let member: SharedPlanBoard.Member
    let members: [SharedPlanBoard.Member]
    let board: SharedPlanBoard
    let quantity: Int
    let wanted: Int
    let canEdit: Bool
    let edit: (SharedPlanWritePlanner.BuyerEdit) -> Void
    let enterQuantity: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var name: String { SharedPlanText.name(member.userID, in: board) }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 12) {
                SharedPlanFace(member: member, size: 32)
                if canEdit, quantity > 0, members.count > 1 {
                    changeBuyer
                } else {
                    Text(verbatim: name)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if canEdit {
                HStack(spacing: 8) {
                    quantityMenu
                    Stepper(value: Binding(
                        get: { quantity },
                        set: { edit(.adjust(by: $0 - quantity)) }
                    ), in: 0 ... max(wanted, quantity)) {
                        Text(verbatim: name)
                    }
                    .labelsHidden()
                    .accessibilityValue(Text(verbatim: quantity.formatted()))
                    .accessibilityIdentifier("shared-plan-buyer-stepper-\(member.userID)")
                }
                .fixedSize()
            } else {
                count
            }
        }
    }

    private var changeBuyer: some View {
        Menu {
            Section {
                ForEach(members) { other in
                    if other.userID != member.userID {
                        Button {
                            edit(.move(to: other.userID))
                        } label: {
                            Text(verbatim: SharedPlanText.name(other.userID, in: board))
                        }
                    }
                }
            } header: {
                Text("Change Buyer", tableName: "SharedPlans", comment: "Move this person's copies to another member")
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: name)
                Image(systemName: "arrow.left.arrow.right").font(.caption.weight(.semibold))
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Change Buyer", tableName: "SharedPlans", comment: "Move this person's copies to another member"))
        .accessibilityValue(Text(verbatim: name))
        .accessibilityIdentifier("shared-plan-change-buyer-\(member.userID)")
    }

    private var count: some View {
        Text(verbatim: "×\(quantity)")
            .monospacedDigit()
            .foregroundStyle(quantity > 0 ? Color.primary : Color.secondary)
            .contentTransition(.numericText(value: Double(quantity)))
    }

    private var quantityMenu: some View {
        Menu {
            ForEach(0 ... min(10, wanted), id: \.self) { value in
                Button {
                    edit(.set(value))
                } label: {
                    Text(verbatim: value.formatted())
                    if value == quantity { Image(systemName: "checkmark") }
                }
            }
            if wanted > 10 {
                Button {
                    edit(.set(wanted))
                } label: {
                    Text("All \(wanted)", tableName: "SharedPlans", comment: "Every copy of the item")
                }
                Button(action: enterQuantity) {
                    Text("Enter Quantity…", tableName: "SharedPlans", comment: "Enter a custom buying quantity")
                }
            }
        } label: {
            HStack(spacing: 4) {
                count
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Buying quantity for \(name)", tableName: "SharedPlans", comment: "Buyer quantity menu, including the member's name"))
        .accessibilityValue(Text(verbatim: quantity.formatted()))
        .accessibilityIdentifier("shared-plan-buyer-count-\(member.userID)")
    }
}

private struct SharedPlanItemSubtitle: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

/// On iOS 26, a hard scroll edge under the bottom capsule, so rows that
/// scroll under it never read through the glass.
struct SharedPlanHardBottomEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(.hard, for: .bottom)
        } else {
            content
        }
    }
}

/// How a Shared Plans sheet sits (§5.21): its own detents on iPhone in
/// portrait, `.large` in landscape where the height is short, and a form
/// sheet on iPad, where detents do not apply.
struct SharedPlanSheetSizing: ViewModifier {
    let detents: Set<PresentationDetent>
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    func body(content: Content) -> some View {
        content
            .presentationDetents(verticalSizeClass == .compact ? [.large] : detents)
            .presentationSizing(.form)
    }
}

extension View {
    func sharedPlanSheetDetents(_ detents: Set<PresentationDetent>) -> some View {
        modifier(SharedPlanSheetSizing(detents: detents))
    }
}

/// The one primary action at the bottom of a screen: a lime capsule with a
/// near-black label (§5). Always attached; its contents change.
struct SharedPlanBottomBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.safeAreaBar(edge: .bottom) {
                bar()
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                bar()
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(.bar)
                    .overlay(alignment: .top) { Divider() }
            }
        }
    }
}

struct SharedPlanPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label {
                        Text(verbatim: title)
                    } icon: {
                        Image(systemName: systemImage)
                    }
                } else {
                    Text(verbatim: title)
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.onAccentFill : Self.disabledLabel)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(.capsule)
        }
        .modifier(SharedPlanPrimaryButtonSurface(isEnabled: isEnabled))
        .disabled(!isEnabled)
        .accessibilityIdentifier("shared-plan-primary-action")
    }
}

/// A grey capsule beside the primary one, the same height, for a second
/// action that must stay one tap away (§5.6 Bottom).
struct SharedPlanSecondaryButton: View {
    let title: String
    var systemImage: String?
    var fillsWidth = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(verbatim: title)
            } icon: {
                if let systemImage { Image(systemName: systemImage) }
            }
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 20)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 50)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .disabled(!isEnabled)
    }
}

extension SharedPlanPrimaryButton {
    /// The forced near-black label belongs to the lime fill only; a capsule
    /// that is off draws a grey pair instead (§5).
    static let disabledLabel = Color(uiColor: UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? SharedPlanRGB.disabledLabelDark : SharedPlanRGB.disabledLabelLight
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    })
    static let disabledFill = Color(uiColor: UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? SharedPlanRGB.disabledFillDark : SharedPlanRGB.disabledFillLight
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    })
}

private struct SharedPlanPrimaryButtonSurface: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if !isEnabled {
            content
                .buttonStyle(.plain)
                .background(SharedPlanPrimaryButton.disabledFill, in: .capsule)
        } else if #available(iOS 26, *) {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .tint(Color.accentFill)
        } else {
            content
                .buttonStyle(.plain)
                .background(Color.accentFill, in: .capsule)
        }
    }
}

// MARK: Edit Name and Price

private struct SharedPlanEditNameSheet: View {
    let save: (String, Int?) -> Void
    @State private var name: String
    @State private var price: String
    @Environment(\.dismiss) private var dismiss

    init(item: SharedPlanBoard.Item, save: @escaping (String, Int?) -> Void) {
        self.save = save
        _name = State(initialValue: item.sourceName)
        _price = State(initialValue: item.listedPrice.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $name) {
                        Text("Item name", tableName: "SharedPlans", comment: "Placeholder")
                    }
                    .accessibilityIdentifier("shared-plan-edit-name")
                } footer: {
                    Text("The name and price change for everyone.", tableName: "SharedPlans", comment: "All wants share the edited item details")
                }
                Section {
                    HStack(spacing: 4) {
                        Text(verbatim: "¥").foregroundStyle(.secondary)
                        TextField(text: $price) {
                            Text("Optional", tableName: "SharedPlans", comment: "Placeholder of the price field")
                        }
                        .keyboardType(SharedPlanDigitsKeyboard.current)
                        .accessibilityIdentifier("shared-plan-edit-price")
                    }
                } header: {
                    Text("Price", tableName: "SharedPlans", comment: "Section header")
                }
            }
            .navigationTitle(String(localized: "Edit Name and Price", table: "SharedPlans", comment: "Item sheet menu"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Cancel", tableName: "SharedPlans", comment: "Button")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        save(trimmed, Int(price.filter(\.isNumber)))
                        dismiss()
                    } label: {
                        Text("Save", tableName: "SharedPlans", comment: "Button")
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .sharedPlanSheetDetents([.medium])
    }
}
