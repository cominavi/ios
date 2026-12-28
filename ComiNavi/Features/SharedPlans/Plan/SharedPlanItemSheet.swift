import SwiftUI

/// Where an item sheet points: an item of one circle.
struct SharedPlanItemReference: Identifiable, Hashable {
    let wcID: Int
    let hash: String
    var id: String { SharedPlanBoardRows.itemID(wcID: wcID, hash: hash) }
}

/// Everything about one item, with every action visible (design §5.6).
struct SharedPlanItemSheet: View {
    let model: SharedPlanPlanModel
    let reference: SharedPlanItemReference

    @State private var actions: SharedPlanActionCenter
    @State private var editing: EditTarget?
    @State private var showsUnsentChanges = false
    @State private var isRetrying = false
    @State private var retryFailure: String?
    @State private var correctsBoughtCount = false
    @State private var decide: SharedPlanDecideReference?
    /// The bottom bar's measured height. At accessibility sizes its
    /// capsules stack and grow, and the toast must clear them.
    @State private var barHeight: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct EditTarget: Identifiable {
        let want: SharedPlanBoard.Want
        var id: UUID { want.needID }
    }

    init(model: SharedPlanPlanModel, reference: SharedPlanItemReference) {
        self.model = model
        self.reference = reference
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    private var board: SharedPlanBoard? { model.board }
    private var circle: SharedPlanBoard.Circle? { board?.circle(reference.wcID) }
    private var item: SharedPlanBoard.Item? {
        circle?.items.first { $0.hash == reference.hash }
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
        .sheet(item: $editing) { target in
            if let item, let circle {
                SharedPlanEditNameSheet(
                    want: target.want,
                    item: item,
                    isOnlyWant: item.wants.count == 1
                ) { name, price in
                    actions.editNameAndPrice(of: target.want, item: item, in: circle, name: name, price: price)
                }
            }
        }
        .sheet(item: $decide) { reference in
            SharedPlanDecideSheet(model: model, actions: actions, decisionID: reference.id)
        }
        .sheet(isPresented: $correctsBoughtCount) {
            if let item, let circle, let board {
                SharedPlanCorrectCountSheet(item: item, board: board) { want, quantity in
                    actions.correctBoughtCount(of: want, to: quantity, in: circle)
                }
            }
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

    /// The shorter detent fits the summary, a few wants and the bottom
    /// capsule; `.medium` hid the want the capsule acts on (§5.6).
    static let detents: Set<PresentationDetent> = [.fraction(0.64), .large]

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
                if want.requesterUserID == board.me {
                    myWant(want, item: item, circle: circle, board: board)
                } else {
                    wantRow(want, board: board)
                }
            }
            // When I Want This Too is the bottom action, it is not repeated here.
            if SharedPlanBoardRows.showsMeToo(item, in: circle, me: board.me),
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

    private func wantRow(_ want: SharedPlanBoard.Want, board: SharedPlanBoard) -> some View {
        HStack(spacing: 12) {
            SharedPlanFace(member: board.member(want.requesterUserID), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: SharedPlanText.name(want.requesterUserID, in: board))
                    .font(.body)
                Text(verbatim: SharedPlanText.wantLine(want, in: board))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let suffix = SharedPlanText.quantitySuffix(want.wanted) {
                Text(verbatim: suffix)
                    .font(.body.monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func myWant(
        _ want: SharedPlanBoard.Want,
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        Group {
            HStack(spacing: 12) {
                SharedPlanFace(member: board.member(want.requesterUserID), size: 32)
                // A disabled system stepper still draws its + at full
                // strength, so a read-only sheet shows the quantity alone;
                // the reason sits above the bottom capsule.
                if canEdit {
                    Stepper(
                        value: Binding(
                            get: { want.wanted },
                            set: { actions.changeQuantity(of: want, to: $0, item: item, in: circle) }
                        ),
                        in: max(1, want.bought) ... SharedPlanWritePlanner.maximumQuantity
                    ) {
                        myQuantity(want, board: board)
                    }
                    .accessibilityIdentifier("shared-plan-my-quantity")
                } else {
                    myQuantity(want, board: board)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("shared-plan-my-quantity")
                }
            }
            // Once something is bought for you, the stepper's subtitle says
            // by whom and its minimum keeps the count; there is no removal.
            if want.bought == 0 {
                Button(role: .destructive) {
                    actions.removeMyWant(want, item: item, in: circle)
                } label: {
                    Text("Remove My Want", tableName: "SharedPlans", comment: "Button")
                }
                .disabled(!canEdit)
            }
        }
    }

    private func myQuantity(_ want: SharedPlanBoard.Want, board: SharedPlanBoard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("You · ×\(want.wanted)", tableName: "SharedPlans", comment: "Item sheet: your quantity")
                .font(.body)
                .contentTransition(.numericText(value: Double(want.wanted)))
            Text(verbatim: SharedPlanText.wantLine(want, in: board))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func buyingSection(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        // Keep the rows in place while people tap + on several of them.
        let members = board.members.values.filter(\.isActive).sorted {
            ($0.userID == board.me ? 0 : 1, $0.colorIndex, $0.userID)
                < ($1.userID == board.me ? 0 : 1, $1.colorIndex, $1.userID)
        }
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
            if let board, let item, let circle {
                Menu {
                    moreMenu(item: item, circle: circle, board: board)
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
    private func moreMenu(
        item: SharedPlanBoard.Item,
        circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) -> some View {
        if let mine = item.wants.first(where: { $0.requesterUserID == board.me }) {
            Button {
                editing = EditTarget(want: mine)
            } label: {
                Label {
                    item.wants.count == 1
                        ? Text("Edit Name and Price", tableName: "SharedPlans", comment: "Item sheet menu")
                        : Text("Fix My Name and Price", tableName: "SharedPlans", comment: "Item sheet menu, when others want the item too")
                } icon: {
                    Image(systemName: "pencil")
                }
            }
            .disabled(!canEdit)
        }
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
        if item.bought > 0 || item.wants.contains(where: { $0.bought > 0 }) {
            Button {
                correctsBoughtCount = true
            } label: {
                Label {
                    Text("Correct Bought Count…", tableName: "SharedPlans", comment: "Item sheet menu")
                } icon: {
                    Image(systemName: "number")
                }
            }
            .disabled(!canEdit)
        }
        Divider()
        let anyBought = item.wants.contains { $0.bought > 0 }
        Button(role: .destructive) {
            actions.removeForEveryone(item, in: circle)
        } label: {
            // A menu row shows a second Text as its subtitle only when the
            // Texts are the label's direct children; inside a Label's title
            // the reason is dropped and the row is greyed out with no why.
            Text("Remove for Everyone…", tableName: "SharedPlans", comment: "Item sheet menu")
            if anyBought {
                Text("Already bought, so it stays.", tableName: "SharedPlans", comment: "Error: a bought item cannot be removed")
            }
            Image(systemName: "trash")
        }
        .disabled(!canEdit || anyBought)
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

/// "Edit Name and Price" / "Fix My Name and Price" (§3.4): your own want.
struct SharedPlanEditNameSheet: View {
    let want: SharedPlanBoard.Want
    let item: SharedPlanBoard.Item
    let isOnlyWant: Bool
    let save: (String, Int?) -> Void
    @State private var name: String
    @State private var price: String
    @Environment(\.dismiss) private var dismiss

    init(want: SharedPlanBoard.Want, item: SharedPlanBoard.Item, isOnlyWant: Bool, save: @escaping (String, Int?) -> Void) {
        self.want = want
        self.item = item
        self.isOnlyWant = isOnlyWant
        self.save = save
        _name = State(initialValue: want.itemName)
        _price = State(initialValue: want.unitPrice.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $name) {
                        Text("Item name", tableName: "SharedPlans", comment: "Placeholder")
                    }
                } footer: {
                    if !isOnlyWant {
                        Text("Your want moves to its own row unless the new name matches.", tableName: "SharedPlans", comment: "Footer of Fix My Name and Price")
                    }
                }
                Section {
                    HStack(spacing: 4) {
                        Text(verbatim: "¥").foregroundStyle(.secondary)
                        TextField(text: $price) {
                            Text("Optional", tableName: "SharedPlans", comment: "Placeholder of the price field")
                        }
                        .keyboardType(SharedPlanDigitsKeyboard.current)
                    }
                } header: {
                    Text("Price", tableName: "SharedPlans", comment: "Section header")
                }
            }
            .navigationTitle(isOnlyWant
                ? String(localized: "Edit Name and Price", table: "SharedPlans", comment: "Item sheet menu")
                : String(localized: "Fix My Name and Price", table: "SharedPlans", comment: "Item sheet menu, when others want the item too"))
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

// MARK: Correct Bought Count

/// One stepper per want: "Aoi · Bought 1 of 2" (§3.4).
struct SharedPlanCorrectCountSheet: View {
    let item: SharedPlanBoard.Item
    let board: SharedPlanBoard
    let save: (SharedPlanBoard.Want, Int) -> Void
    @State private var counts: [UUID: Int]
    @Environment(\.dismiss) private var dismiss

    init(item: SharedPlanBoard.Item, board: SharedPlanBoard, save: @escaping (SharedPlanBoard.Want, Int) -> Void) {
        self.item = item
        self.board = board
        self.save = save
        _counts = State(initialValue: Dictionary(uniqueKeysWithValues: item.wants.map { ($0.needID, $0.bought) }))
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(item.wants) { want in
                    let count = counts[want.needID] ?? want.bought
                    Stepper(value: Binding(
                        get: { count },
                        set: { counts[want.needID] = $0 }
                    ), in: 0 ... want.wanted) {
                        Text("\(SharedPlanText.name(want.requesterUserID, in: board)) · Bought \(count) of \(want.wanted)", tableName: "SharedPlans", comment: "Correct Bought Count row")
                            .contentTransition(.numericText(value: Double(count)))
                    }
                }
            }
            .navigationTitle(String(localized: "Correct Bought Count…", table: "SharedPlans", comment: "Item sheet menu"))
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
                        for want in item.wants where counts[want.needID] != want.bought {
                            save(want, counts[want.needID] ?? want.bought)
                        }
                        dismiss()
                    } label: {
                        Text("Save", tableName: "SharedPlans", comment: "Button")
                    }
                }
            }
        }
        .sharedPlanSheetDetents([.medium])
    }
}
