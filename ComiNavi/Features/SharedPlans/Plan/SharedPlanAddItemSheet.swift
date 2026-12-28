import SwiftUI

/// Add an Item (design §5.9). A circle not in the plan yet is added with
/// the item in one batch: this sheet never adds a circle without an item.
struct SharedPlanAddItemSheet: View {
    enum Prompt {
        /// "Add an Item", with the circle's name under it.
        case addItem
        /// "What do you want at QP:flapper?" with Not Now, right after the
        /// circle was added (§5.8).
        case firstWant
    }

    let model: SharedPlanPlanModel
    let wcID: Int
    var prompt: Prompt = .addItem
    /// Pushed inside another sheet's navigation stack, so no stack of its own.
    var isPushed = false
    /// Ends the whole flow; the sheet dismisses itself when this is nil.
    var onFinish: (() -> Void)?
    /// Opened from circle detail, where the circle is known: the subtitle
    /// names the plan instead, and with several plans the title is a menu
    /// that picks another (§5.10).
    var planChoice: SharedPlanAddItemPlanChoice?
    @State private var actions: SharedPlanActionCenter
    @State private var name = ""
    @State private var requesterID: String?
    @State private var quantity = 1
    @State private var price = ""
    @State private var isAdding = false
    @State private var menuItems: [ShinagakiItemList.Item]?
    @State private var showsAllItems = false
    @FocusState private var nameIsFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        model: SharedPlanPlanModel,
        wcID: Int,
        prompt: Prompt = .addItem,
        isPushed: Bool = false,
        onFinish: (() -> Void)? = nil,
        planChoice: SharedPlanAddItemPlanChoice? = nil
    ) {
        self.model = model
        self.wcID = wcID
        self.prompt = prompt
        self.isPushed = isPushed
        self.onFinish = onFinish
        self.planChoice = planChoice
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    /// Common items. A chip always inserts the Japanese term, so items added
    /// by people in different languages group together.
    private static let presets: [(term: String, meaning: String?)] = [
        ("新刊セット", String(localized: "New-release set", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("新刊", String(localized: "New release", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("既刊", String(localized: "Back issue", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("アクスタ", String(localized: "Acrylic stand", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("アクキー", String(localized: "Acrylic keychain", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("ステッカー", String(localized: "Sticker", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
        ("CD", nil),
        ("グッズセット", String(localized: "Goods set", table: "SharedPlans", comment: "Meaning of an item preset")), // l10n-allow-cjk
    ]

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var unitPrice: Int? { Int(price.filter(\.isNumber)) }
    private var circle: SharedPlanBoard.Circle? { model.board?.circle(wcID) }
    private var circleKey: SharedPlanCircleKey? {
        circle?.key ?? model.plan.flatMap { SharedPlanCircleKey(comiketNo: $0.comiketNo, wcID: wcID) }
    }

    private var similar: [SharedPlanBoard.Item] {
        guard trimmedName.count >= 1, let circle else { return [] }
        return circle.items.filter { SharedPlanItemKey.looselyMatches($0.sourceName, trimmedName) }
    }

    var body: some View {
        if isPushed {
            form.sharedPlanActions(actions)
        } else {
            NavigationStack { form }
                .sharedPlanActions(actions)
        }
    }

    private var title: String {
        switch prompt {
        case .addItem:
            String(localized: "Add an Item", table: "SharedPlans", comment: "Row and sheet title: add an item at this circle")
        case .firstWant:
            String(localized: "What do you want at \(model.circleName(wcID))?", table: "SharedPlans", comment: "Add an Item title right after adding a circle; the argument is the circle's name")
        }
    }

    private var subtitle: String {
        guard prompt == .addItem else { return "" }
        if planChoice != nil { return model.plan?.name ?? "" }
        return model.circleName(wcID)
    }

    private func finish() {
        if let onFinish { onFinish() } else { dismiss() }
    }

    private var form: some View {
        ScrollViewReader { scroll in
            Form {
                Section {
                    TextField(text: $name) {
                        Text("Item name", tableName: "SharedPlans", comment: "Placeholder")
                    }
                    .focused($nameIsFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("shared-plan-add-item-name")
                    .id("name")
                    if let menuItems, menuItems.isEmpty {
                        presetButtons
                    } else if menuItems != nil {
                        LabeledContent {
                            priceField
                        } label: {
                            Text("Price", tableName: "SharedPlans", comment: "Section header")
                        }
                        requesterPicker
                        Stepper(value: $quantity, in: 1 ... SharedPlanWritePlanner.maximumQuantity) {
                            LabeledContent {
                                quantityLabel
                            } label: {
                                Text("How Many", tableName: "SharedPlans", comment: "Section header")
                            }
                        }
                    }
                } header: {
                    if prompt == .firstWant {
                        // The question names the circle, so it wraps here
                        // instead of being cut off between the bar buttons.
                        Text(verbatim: title)
                            .font(.title2.bold())
                            .foregroundStyle(Color.primary)
                            .textCase(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                            .accessibilityAddTraits(.isHeader)
                    }
                } footer: {
                    // Editing can stop while the sheet is open; Add is off
                    // then, and this says why (§8.1).
                    if let reason = model.disabledReason {
                        Label {
                            Text(verbatim: reason)
                        } icon: {
                            Image(systemName: "pencil.slash")
                        }
                        .accessibilityIdentifier("shared-plan-add-item-disabled-reason")
                    }
                }
                if let menuItems, menuItems.isEmpty {
                    Section {
                        requesterPicker
                        Stepper(value: $quantity, in: 1 ... SharedPlanWritePlanner.maximumQuantity) {
                            quantityLabel
                        }
                    } header: {
                        Text("How Many", tableName: "SharedPlans", comment: "Section header")
                    }
                    Section {
                        priceField
                    } header: {
                        Text("Price", tableName: "SharedPlans", comment: "Section header")
                    } footer: {
                        Text("The price per item, if you know it. Used for who owes whom.", tableName: "SharedPlans", comment: "Footer of the price field")
                    }
                } else if let menuItems {
                    menuSection(menuItems, scroll: scroll)
                    Section { presetButtons }
                }
                Section {
                    ForEach(similar) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.name)
                                    .font(.body.weight(.semibold))
                                if let board = model.board {
                                    Text(verbatim: SharedPlanText.wanterNames(item, in: board).formatted(.list(type: .and)))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if requesterID == nil, let circle, let me = model.me,
                               SharedPlanBoardRows.showsMeToo(item, in: circle, me: me) {
                                Button {
                                    join(item, in: circle, for: me)
                                } label: {
                                    Text("Me Too Instead", tableName: "SharedPlans", comment: "Add an Item: add yourself to an existing item instead")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .disabled(isAdding || model.disabledReason != nil)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .tint(.primary)
                            }
                        }
                    }
                } header: {
                    if !similar.isEmpty {
                        Text("Similar items here", tableName: "SharedPlans", comment: "Add an Item section")
                    }
                }
            }
            .navigationTitle(prompt == .addItem ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(isPushed)
            .modifier(SharedPlanAddItemSubtitle(text: subtitle))
            .modifier(SharedPlanAddItemPlanMenu(choice: planChoice, planID: model.planID))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: finish) {
                        switch prompt {
                        case .addItem:
                            Text("Cancel", tableName: "SharedPlans", comment: "Button")
                        case .firstWant:
                            Text("Not Now", tableName: "SharedPlans", comment: "Button: leave without joining")
                        }
                    }
                    .accessibilityIdentifier("shared-plan-add-item-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: add) {
                        Text("Add", tableName: "SharedPlans", comment: "Button")
                    }
                    .disabled(trimmedName.isEmpty || isAdding || model.disabledReason != nil)
                    .accessibilityIdentifier("shared-plan-add-item-confirm")
                }
            }
        }
        .onChange(of: model.planID) { requesterID = nil }
        .onChange(of: model.board?.activeMembers.map(\.userID)) { _, members in
            if let requesterID, let members, !members.contains(requesterID) {
                self.requesterID = nil
            }
        }
        .task(id: model.openCatalog.map(ObjectIdentifier.init)) {
            guard let catalog = model.openCatalog, let key = circleKey else {
                menuItems = []
                nameIsFocused = true
                return
            }
            let generations = await catalog.storedFeedGenerations()
            await loadMenu(for: key, in: catalog, opening: true)
            guard let generations else { return }
            for await _ in generations {
                guard !Task.isCancelled else { return }
                await loadMenu(for: key, in: catalog, opening: false)
            }
        }
    }

    private func loadMenu(for key: SharedPlanCircleKey, in catalog: CirclemsDataSource, opening: Bool) async {
        let ids = await catalog.itemListPostIDs(for: key)
        guard !Task.isCancelled else { return }
        // Don't focus over an uncached menu either.
        if opening && ids.isEmpty { nameIsFocused = true }
        await SharedPlanItemMenu.load(eventNumber: key.comiketNo, postIDs: ids) { items in
            menuItems = items
        }
    }

    private func menuSection(_ menuItems: [ShinagakiItemList.Item], scroll: ScrollViewProxy) -> some View {
        let board = model.board
        let circle = board?.circle(wcID)
        let canAdd = !isAdding && model.disabledReason == nil && board != nil && model.me != nil && circle?.isCombining != true
        let previewCount = 5
        return Section {
            ForEach(menuItems.prefix(showsAllItems ? menuItems.count : previewCount), id: \.self) { item in
                SharedPlanMenuRow(
                    item: item,
                    action: item.planAction(in: circle, me: requesterID ?? model.me),
                    addingForTeammate: requesterID != nil,
                    canAdd: canAdd,
                    customize: {
                        name = item.planName
                        price = item.priceJPY.map(String.init) ?? ""
                        scroll.scrollTo("name", anchor: .top)
                        nameIsFocused = true
                    },
                    add: { add(item) }
                )
            }
            if menuItems.count > previewCount {
                Button {
                    showsAllItems.toggle()
                } label: {
                    if showsAllItems { Text("Show less") } else { Text("Show more") }
                }
            }
        } header: {
            Text("From Item List", tableName: "SharedPlans", comment: "Add an Item section with items read from the circle's pictures")
        } footer: {
            Text("Read automatically from the picture. It may contain mistakes or miss items. If in doubt, go by the picture.")
        }
    }

    @ViewBuilder
    private var requesterPicker: some View {
        if let board = model.board, board.activeMembers.count > 1 {
            Picker(selection: $requesterID) {
                ForEach(board.activeMembers) { member in
                    Text(verbatim: SharedPlanText.name(member.userID, in: board))
                        .tag(member.userID == board.me ? nil : Optional(member.userID))
                }
            } label: {
                Text("Who Wants It", tableName: "SharedPlans", comment: "Item sheet section")
            }
            .accessibilityIdentifier("shared-plan-requester")
        }
    }

    private var presetButtons: some View {
        SharedPlanFlowLayout(spacing: 8) {
            ForEach(Self.presets, id: \.term) { preset in
                Button {
                    name = preset.term + " "
                    nameIsFocused = true
                } label: {
                    Text(verbatim: chipTitle(preset))
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(.primary)
            }
        }
        .padding(.vertical, 4)
    }

    private var priceField: some View {
        HStack(spacing: 4) {
            Text(verbatim: "¥").foregroundStyle(.secondary)
            TextField(text: $price) {
                Text("Optional", tableName: "SharedPlans", comment: "Placeholder of the price field")
            }
            .keyboardType(SharedPlanDigitsKeyboard.current)
            .accessibilityIdentifier("shared-plan-add-item-price")
        }
    }

    private var quantityLabel: some View {
        Text(verbatim: quantity.formatted())
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(quantity)))
    }

    private func chipTitle(_ preset: (term: String, meaning: String?)) -> String {
        guard let meaning = preset.meaning,
              Locale.current.language.languageCode?.identifier != "ja"
        else { return preset.term }
        return meaning + SharedPlanText.separator + preset.term
    }

    private func add(_ item: ShinagakiItemList.Item) {
        guard !isAdding, model.disabledReason == nil, let me = model.me, let board = model.board else { return }
        let circle = board.circle(wcID)
        guard circle?.isCombining != true else { return }
        let requester = requesterID ?? me
        switch item.planAction(in: circle, me: requester) {
        case .inPlan:
            return
        case .meToo(let match):
            guard let circle else { return }
            join(match, in: circle, for: requester)
        case .add:
            add(name: item.planName, price: item.priceJPY, quantity: 1)
        }
    }

    private func join(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle, for requester: String) {
        guard !isAdding, model.disabledReason == nil else { return }
        isAdding = true
        Task {
            let added = await actions.addWant(for: requester, item: item, in: circle)?.value == true
            if added { finish() } else { isAdding = false }
        }
    }

    private func add() {
        add(name: trimmedName, price: unitPrice, quantity: quantity)
    }

    private func add(name: String, price: Int?, quantity: Int) {
        guard !name.isEmpty, !isAdding, model.disabledReason == nil, let me = model.me, let key = circleKey else { return }
        isAdding = true
        let need = SharedPlanPurchaseNeed(
            id: UUID(),
            requesterUserID: requesterID ?? me,
            itemName: name,
            unitPrice: price,
            wantedQuantity: quantity,
            buyerAllocations: [:],
            fulfilledQuantity: 0
        )
        let store = model.store
        let planID = model.planID
        let isInPlan = circle != nil
        Task {
            do {
                if isInPlan {
                    _ = try await store.createPurchaseNeed(need, circle: key, planID: planID)
                } else {
                    // The circle and the want in one batch (§5.9).
                    try await store.addCircles([key], wanting: need, at: key, to: planID)
                }
                finish()
            } catch {
                isAdding = false
                AppToast.showError(
                    String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }
}

/// The plans Add an Item can add to when it is opened outside a plan.
struct SharedPlanAddItemPlanChoice {
    let plans: [SharedPlan]
    let select: (String) -> Void
}

private struct SharedPlanAddItemPlanMenu: ViewModifier {
    let choice: SharedPlanAddItemPlanChoice?
    let planID: String

    func body(content: Content) -> some View {
        if let choice, choice.plans.count > 1 {
            content.toolbarTitleMenu {
                Picker(selection: Binding(get: { planID }, set: choice.select)) {
                    ForEach(choice.plans) { plan in
                        Text(verbatim: plan.name).tag(plan.id)
                    }
                } label: {
                    Text("Plan", tableName: "SharedPlans", comment: "Add an Item: the picker of the plan to add to")
                }
                .pickerStyle(.inline)
            }
        } else {
            content
        }
    }
}

private struct SharedPlanAddItemSubtitle: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *), !text.isEmpty {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}
