import SwiftUI

/// Shared Plans on a circle's catalog page (design §5.10): the Add to Plan
/// or In Plan control, an "In Summer run" section for each plan the circle
/// is in, and the sheets they open. Nothing here pushes a plan inside the
/// page's own stack; "Open in" goes to the Shared Plans tab.
@MainActor
@Observable
final class SharedPlanCircleDetailModel {
    enum Sheet: Identifiable {
        case addItem(planID: String)
        case newPlan(item: SharedPlanMenuItem?)
        case item(planID: String, reference: SharedPlanItemReference)

        var id: String {
            switch self {
            case let .addItem(planID): "add-item-\(planID)"
            case .newPlan: "new-plan"
            case let .item(planID, reference): "item-\(planID)-\(reference.id)"
            }
        }
    }

    let store: SharedPlanStore
    let me: String
    let key: SharedPlanCircleKey
    let circleName: String
    let catalogDataSource: CirclemsDataSource?
    let router: SharedPlanRouter
    var sheet: Sheet?
    /// The plan the circle is about to be removed from, while confirming.
    var removal: SharedPlan?

    @ObservationIgnored private var models: [String: SharedPlanPlanModel] = [:]
    @ObservationIgnored private var actionCenters: [String: SharedPlanActionCenter] = [:]
    @ObservationIgnored private let directory = SharedPlanCatalogDirectory()
    @ObservationIgnored private var createdPlan: (id: String, item: SharedPlanMenuItem?)?
    @ObservationIgnored weak var quickAddUndoManager: UndoManager?
    @ObservationIgnored private var lastQuickAdd: Task<Void, Never>?
    /// The regular action centers present inside their sections, which may
    /// be far above the item list. Quick adds present over the whole page.
    private(set) var quickAddActions: SharedPlanActionCenter?

    init(
        store: SharedPlanStore,
        me: String,
        key: SharedPlanCircleKey,
        circleName: String,
        catalogDataSource: CirclemsDataSource?,
        router: SharedPlanRouter = AppData.sharedPlanRouter
    ) {
        self.store = store
        self.me = me
        self.key = key
        self.circleName = circleName
        self.catalogDataSource = catalogDataSource
        self.router = router
    }

    /// Active plans for this circle's Comiket, most recently changed first.
    var plans: [SharedPlan] {
        store.activePlans(comiketNo: key.comiketNo).sorted { $0.updatedAt > $1.updatedAt }
    }

    /// The plan the Shared Plans tab shows for this Comiket (§4.3).
    var currentPlan: SharedPlan? {
        let plans = plans
        let stored = SharedPlanPrimaryPlanPreference().planID(userID: me, comiketNo: key.comiketNo)
        let planID = SharedPlanPrimaryPlanPreference.resolvedPlanID(
            stored,
            among: plans,
            openComiket: key.comiketNo
        )
        return plans.first { $0.id == planID }
    }

    func contains(planID: String) -> Bool {
        store.boardSources[planID]?.circles.contains { $0.key == key && $0.presence == .present } ?? false
    }

    var plansWithCircle: [SharedPlan] { plans.filter { contains(planID: $0.id) } }

    func model(_ planID: String) -> SharedPlanPlanModel {
        if let model = models[planID] { return model }
        let model = SharedPlanPlanModel(
            store: store,
            planID: planID,
            me: me,
            directory: directory,
            // The circle page belongs to one catalog and closes with it.
            catalogSource: { [catalogDataSource] in catalogDataSource }
        )
        models[planID] = model
        return model
    }

    func actions(_ planID: String) -> SharedPlanActionCenter {
        if let center = actionCenters[planID] { return center }
        let model = model(planID)
        let center = SharedPlanActionCenter(
            store: store,
            planID: planID,
            board: { [weak model] in model?.board }
        )
        actionCenters[planID] = center
        return center
    }

    /// Loads the plans of this Comiket and their boards, which say which
    /// plans have the circle; each section loads its own plan's details.
    func load() async {
        await store.load()
        for plan in plans {
            await store.loadBoard(planID: plan.id)
        }
    }

    /// Add to Plan: Add an Item in the current plan, or New Plan first when
    /// there is no plan for this Comiket.
    func add() {
        if let plan = currentPlan {
            sheet = .addItem(planID: plan.id)
        } else {
            sheet = .newPlan(item: nil)
        }
    }

    func open(_ planID: String) {
        router.open(.circle(planID: planID, wcID: key.wcID))
    }

    func planCreated(_ planID: String, item: SharedPlanMenuItem?) {
        createdPlan = (planID, item)
    }

    func sheetDismissed() {
        guard let createdPlan else { return }
        self.createdPlan = nil
        if let item = createdPlan.item {
            quickAdd(item, to: createdPlan.id)
        } else {
            sheet = .addItem(planID: createdPlan.id)
        }
    }

    func menuCircle(in planID: String) -> SharedPlanBoard.Circle? {
        store.board(planID: planID, me: me)?.circle(key.wcID)
    }

    /// Capture the destination at the tap, before a sync can change the order.
    @discardableResult
    func quickAdd(_ item: SharedPlanMenuItem, to target: String? = nil) -> Task<Void, Never>? {
        guard let planID = target ?? currentPlan?.id else {
            sheet = .newPlan(item: item)
            return nil
        }
        // Keep the user's order even when the first tap has to connect.
        let task = Task { [lastQuickAdd] in
            await lastQuickAdd?.value
            await addOrOpen(item, in: planID)
        }
        lastQuickAdd = task
        return task
    }

    private func addOrOpen(_ item: SharedPlanMenuItem, in planID: String) async {
        guard store.currentActorUserID == me, plans.contains(where: { $0.id == planID }) else { return }
        if store.boardSources[planID] == nil { await store.loadBoard(planID: planID) }

        // A new plan, or one never opened on this device, has no offline
        // editing lease and no circle section holding its connection yet.
        var sync: Task<Void, Never>?
        defer { sync?.cancel() }
        if !store.permitsContentMutations(planID: planID),
           item.existing(in: menuCircle(in: planID), me: me) == nil {
            sync = Task { await store.holdSync(planID: planID) }
            await waitForFirstSync(planID)
        }
        guard store.currentActorUserID == me, plans.contains(where: { $0.id == planID }) else { return }
        let actions = SharedPlanActionCenter(store: store, planID: planID) { [weak self] in
            self?.store.board(planID: planID, me: self?.me)
        }
        actions.undoManager = quickAddUndoManager
        if let reason = model(planID).disabledReason {
            if let reference = item.existing(in: menuCircle(in: planID), me: me) {
                sheet = .item(planID: planID, reference: reference)
            } else {
                actions.explain(reason)
                quickAddActions = actions
            }
            return
        }
        let message = String(localized: "Added \(item.name) for you", table: "SharedPlans", comment: "Undo toast after Me Too")
        await actions.send(undo: message) {
            switch try await store.addMenuItem(item, at: key, planID: planID, me: me) {
            case let .existing(reference):
                sheet = .item(planID: planID, reference: reference)
                return nil
            case let .added(outcome):
                return outcome
            }
        }
        if actions.undoOffer != nil { quickAddActions = actions }
    }

    /// Wait for the initial board before matching wants. A failed connection
    /// or an edit limit goes straight to the usual disabled reason.
    private func waitForFirstSync(_ planID: String) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(10))
            continuation.finish()
        }
        defer { timeout.cancel() }
        continuation.yield(())
        for await _ in changes {
            let waiting = withObservationTracking {
                guard store.localEditLimit(planID: planID) == nil,
                      store.documentSnapshots[planID]?.syncIssue == nil else { return false }
                switch store.syncStatuses[planID] {
                case .idle, .connecting, .connected, nil: return true
                case .synchronized, .reconnecting, .quarantined: return false
                }
            } onChange: { continuation.yield(()) }
            if !waiting { return }
        }
    }

    func removalMessage(in planID: String) -> String? {
        model(planID).board?.circle(key.wcID)?.removalMessage
    }

    func remove(from plan: SharedPlan) {
        Task {
            do {
                try await store.removeCircle(key, from: plan.id)
                AppToast.showSuccess(
                    String(localized: "Removed from \(plan.name)", table: "SharedPlans", comment: "Toast after removing a circle from a plan; the argument is the plan's name"),
                    subtitle: nil
                )
            } catch {
                AppToast.showError(
                    String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }
}

// MARK: - Add to Plan / In Plan

/// The action row's plan control. Add to Plan and In Plan are two controls
/// that take the same slot, so the row never changes width (§5.10).
struct SharedPlanCircleDetailPlanControl: View {
    @Bindable var model: SharedPlanCircleDetailModel

    var body: some View {
        if let plan = model.currentPlan, model.contains(planID: plan.id) {
            Menu {
                Button {
                    model.sheet = .addItem(planID: plan.id)
                } label: {
                    Label {
                        Text("Add an Item", tableName: "SharedPlans", comment: "Row and sheet title: add an item at this circle")
                    } icon: {
                        Image(systemName: "plus")
                    }
                }
                Button {
                    model.open(plan.id)
                } label: {
                    Label {
                        Text("Open in \(plan.name)", tableName: "SharedPlans", comment: "Circle detail: open this circle in the plan; the argument is the plan's name")
                    } icon: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                }
                Divider()
                Button(role: .destructive) {
                    model.removal = plan
                } label: {
                    Label {
                        Text("Remove from Plan…", tableName: "SharedPlans", comment: "Action on a person or a circle")
                    } icon: {
                        Image(systemName: "minus.circle")
                    }
                }
                .disabled(model.model(plan.id).disabledReason != nil)
            } label: {
                LucideLabel(resource: LocalizedStringResource("In Plan", table: "SharedPlans", comment: "Add to Plan and circle detail: this circle is already in the plan"), icon: "checkmark.circle")
            }
            .buttonStyle(.secondaryAction)
            .accessibilityIdentifier("circle-in-plan-action")
            // Anchored to the control, so on iPad and in iOS 26 the dialog
            // points at what was tapped.
            .sharedPlanRemoveCircleConfirmation(
                plan: $model.removal,
                circleName: model.circleName,
                message: model.removalMessage(in: plan.id),
                remove: model.remove
            )
        } else {
            Button(action: model.add) {
                LucideLabel(resource: LocalizedStringResource("Add to Plan", table: "SharedPlans", comment: "Circle detail button"), icon: "cart.badge.plus")
            }
            .buttonStyle(.secondaryAction)
            .accessibilityIdentifier("circle-shared-plan-action")
        }
    }
}

// MARK: - In Summer run

/// One section per plan the circle is in: its items here, Add an Item, and
/// "Open in Summer run" under the card.
struct SharedPlanCircleDetailSections: View {
    let model: SharedPlanCircleDetailModel

    var body: some View {
        ForEach(model.plansWithCircle) { plan in
            SharedPlanCircleDetailPlanSection(
                detail: model,
                plan: plan,
                model: model.model(plan.id),
                actions: model.actions(plan.id)
            )
        }
    }
}

private struct SharedPlanCircleDetailPlanSection: View {
    let detail: SharedPlanCircleDetailModel
    let plan: SharedPlan
    let model: SharedPlanPlanModel
    let actions: SharedPlanActionCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("In \(plan.name)", tableName: "SharedPlans", comment: "Circle detail section header; the argument is the plan's name")
                .font(.sectionTitle)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if let board = model.board, let circle = board.circle(detail.key.wcID) {
                    let handlers = SharedPlanItemHandlers.make(model: model, actions: actions) { reference in
                        detail.sheet = .item(planID: plan.id, reference: reference)
                    }
                    ForEach(circle.items, id: \.hash) { item in
                        let data = SharedPlanBoardRows.itemRow(item, in: circle, board: board, context: model.context)
                        SharedPlanItemRow(data: data, actions: handlers.itemActions(data))
                            .contentShape(.rect)
                            .onTapGesture { handlers.select(data.id) }
                            .contextMenu {
                                ForEach(Array(handlers.contextMenu(data.id).enumerated()), id: \.offset) { _, action in
                                    Button(role: action.style == .destructive ? .destructive : nil, action: action.perform) {
                                        Label(action.title, systemImage: action.systemImage)
                                    }
                                    .disabled(!action.isEnabled)
                                }
                            }
                        Divider()
                            .padding(.leading, 52)
                    }
                }
                Button {
                    detail.sheet = .addItem(planID: plan.id)
                } label: {
                    SharedPlanLineRow(data: SharedPlanLineRowData(
                        symbol: "plus",
                        text: String(localized: "Add an Item", table: "SharedPlans", comment: "Row and sheet title: add an item at this circle"),
                        isAccent: true,
                        isSecondary: false
                    ))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(model.disabledReason != nil)
                .accessibilityIdentifier("circle-plan-add-item")
            }
            .surface(.card, padding: 0)

            Button {
                detail.open(plan.id)
            } label: {
                HStack(spacing: 4) {
                    Text("Open in \(plan.name)", tableName: "SharedPlans", comment: "Circle detail: open this circle in the plan; the argument is the plan's name")
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.sharedPlanAccentText)
            .padding(.leading, 16)
            .accessibilityIdentifier("circle-plan-open")
        }
        .sharedPlanActions(actions)
        // The plan syncs while its section is on the page, so a friend's
        // change arrives without leaving it (design §9.5).
        .task(id: plan.id) {
            // A plan the circle joined after the page opened loads here.
            await model.load()
            await detail.store.holdSync(planID: plan.id)
        }
    }
}

// MARK: - Sheets

extension View {
    /// The sheets of a circle page's Shared Plans controls.
    func sharedPlanCircleDetail(_ model: SharedPlanCircleDetailModel?) -> some View {
        modifier(SharedPlanCircleDetailPresenter(model: model))
    }
}

private struct SharedPlanCircleDetailPresenter: ViewModifier {
    @Environment(\.undoManager) private var undoManager
    let model: SharedPlanCircleDetailModel?

    func body(content: Content) -> some View {
        if let model {
            @Bindable var model = model
            content
                .onAppear { model.quickAddUndoManager = undoManager }
                .onChange(of: undoManager) { _, manager in model.quickAddUndoManager = manager }
                .overlay(alignment: .bottom) {
                    if let actions = model.quickAddActions {
                        SharedPlanUndoToast(offer: actions.undoOffer) {
                            if let record = actions.undoOffer?.record {
                                // Each quick-add has its own center. Consuming
                                // its toast also removes just this system Undo.
                                actions.undoManager?.removeAllActions(withTarget: actions)
                                actions.undo(record)
                            }
                        } dismiss: {
                            actions.dismissUndo()
                        }
                    }
                }
                .sensoryFeedback(.success, trigger: model.quickAddActions?.undoOffer?.id) { _, new in
                    new != nil && model.quickAddActions?.undoOffer?.record != nil
                }
                .sheet(item: $model.sheet, onDismiss: model.sheetDismissed) { sheet in
                    switch sheet {
                    case let .addItem(planID):
                        SharedPlanCircleDetailAddItem(detail: model, planID: planID)
                    case let .newPlan(item):
                        SharedPlanNewPlanSheet(
                            store: model.store,
                            comiketNo: model.key.comiketNo,
                            catalogDataSource: model.catalogDataSource,
                            nextStep: item.map { .quickAdd($0.name) } ?? .addItem,
                            onCreated: { model.planCreated($0, item: item) }
                        )
                    case let .item(planID, reference):
                        SharedPlanItemSheet(model: model.model(planID), reference: reference)
                    }
                }
        } else {
            content
        }
    }
}

/// Add an Item from circle detail, with the plan it adds to as its subtitle
/// and, with several plans, its title menu.
private struct SharedPlanCircleDetailAddItem: View {
    let detail: SharedPlanCircleDetailModel
    @State private var planID: String

    init(detail: SharedPlanCircleDetailModel, planID: String) {
        self.detail = detail
        _planID = State(initialValue: planID)
    }

    var body: some View {
        SharedPlanAddItemSheet(
            model: detail.model(planID),
            wcID: detail.key.wcID,
            planChoice: SharedPlanAddItemPlanChoice(plans: detail.plans) { planID = $0 }
        )
        .id(planID)
        .task(id: planID) {
            await detail.model(planID).load()
            // The plan connects while the sheet is open, so the new item can
            // be recorded (design §9.5).
            await detail.store.holdSync(planID: planID)
        }
    }
}

extension SharedPlanBoard.Circle {
    var removalMessage: String? {
        guard !items.isEmpty else { return nil }
        if items.contains(where: { $0.bought > 0 }) {
            return String(localized: "Its items and recorded purchases leave the list for everyone.", table: "SharedPlans", comment: "Confirmation when removing a circle with purchases")
        }
        return String(localized: "Its items leave the list for everyone.", table: "SharedPlans", comment: "Confirmation message when removing a circle that has items")
    }
}

extension View {
    /// "Remove QP:flapper from Summer run?" for a circle (§5.4, §5.10).
    func sharedPlanRemoveCircleConfirmation(
        plan: Binding<SharedPlan?>,
        circleName: String,
        message: String?,
        remove: @escaping (SharedPlan) -> Void
    ) -> some View {
        confirmationDialog(
            Text("Remove \(circleName) from \(plan.wrappedValue?.name ?? "")?", tableName: "SharedPlans", comment: "Confirmation title; the arguments are a person or a circle, and the plan name"),
            isPresented: Binding(
                get: { plan.wrappedValue != nil },
                set: { if !$0 { plan.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: plan.wrappedValue
        ) { target in
            Button(role: .destructive) {
                remove(target)
            } label: {
                Text("Remove from Plan", tableName: "SharedPlans", comment: "Confirmation button")
            }
            .accessibilityIdentifier("shared-plan-circle-confirm-removal")
        } message: { _ in
            if let message { Text(verbatim: message) }
        }
    }
}
