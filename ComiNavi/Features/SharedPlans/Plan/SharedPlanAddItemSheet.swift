import SwiftUI

/// Add an Item at a circle already in the plan (design §5.9).
struct SharedPlanAddItemSheet: View {
    let model: SharedPlanPlanModel
    let wcID: Int
    @State private var actions: SharedPlanActionCenter
    @State private var name = ""
    @State private var quantity = 1
    @State private var price = ""
    @State private var isAdding = false
    @FocusState private var nameIsFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: SharedPlanPlanModel, wcID: Int) {
        self.model = model
        self.wcID = wcID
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

    private var similar: [SharedPlanBoard.Item] {
        guard trimmedName.count >= 1, let circle else { return [] }
        return circle.items.filter { SharedPlanItemKey.looselyMatches($0.sourceName, trimmedName) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $name) {
                        Text("Item name", tableName: "SharedPlans", comment: "Placeholder")
                    }
                    .focused($nameIsFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("shared-plan-add-item-name")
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
                Section {
                    Stepper(value: $quantity, in: 1 ... SharedPlanWritePlanner.maximumQuantity) {
                        Text(verbatim: quantity.formatted())
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(quantity)))
                    }
                } header: {
                    Text("How Many", tableName: "SharedPlans", comment: "Section header")
                }
                Section {
                    HStack(spacing: 4) {
                        Text(verbatim: "¥").foregroundStyle(.secondary)
                        TextField(text: $price) {
                            Text("Optional", tableName: "SharedPlans", comment: "Placeholder of the price field")
                        }
                        .keyboardType(.numberPad)
                    }
                } header: {
                    Text("Price", tableName: "SharedPlans", comment: "Section header")
                } footer: {
                    Text("The price per item, if you know it. Used for who owes whom.", tableName: "SharedPlans", comment: "Footer of the price field")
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
                            if let circle, SharedPlanBoardRows.showsMeToo(item, in: circle, me: model.me) {
                                Button {
                                    actions.meToo(item, in: circle)
                                    dismiss()
                                } label: {
                                    Text("Me Too Instead", tableName: "SharedPlans", comment: "Add an Item: add yourself to an existing item instead")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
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
            .navigationTitle(String(localized: "Add an Item", table: "SharedPlans", comment: "Row and sheet title: add an item at this circle"))
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SharedPlanAddItemSubtitle(text: model.circleName(wcID)))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Cancel", tableName: "SharedPlans", comment: "Button")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: add) {
                        Text("Add", tableName: "SharedPlans", comment: "Button")
                    }
                    .disabled(trimmedName.isEmpty || isAdding || model.disabledReason != nil)
                    .accessibilityIdentifier("shared-plan-add-item-confirm")
                }
            }
            .onAppear { nameIsFocused = true }
        }
        .sharedPlanActions(actions)
    }

    private func chipTitle(_ preset: (term: String, meaning: String?)) -> String {
        guard let meaning = preset.meaning,
              Locale.current.language.languageCode?.identifier != "ja"
        else { return preset.term }
        return meaning + SharedPlanText.separator + preset.term
    }

    private func add() {
        guard !trimmedName.isEmpty, !isAdding, let me = model.me, let circle else { return }
        isAdding = true
        let need = SharedPlanPurchaseNeed(
            id: UUID(),
            requesterUserID: me,
            itemName: trimmedName,
            unitPrice: unitPrice,
            wantedQuantity: quantity,
            buyerAllocations: [:],
            fulfilledQuantity: 0
        )
        let store = model.store
        let planID = model.planID
        Task {
            do {
                _ = try await store.createPurchaseNeed(need, circle: circle.key, planID: planID)
                dismiss()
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
