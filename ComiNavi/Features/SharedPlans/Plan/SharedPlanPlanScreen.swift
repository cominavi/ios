import SwiftUI

/// What the Plan screen asks the tab to do.
struct SharedPlanPlanNavigation {
    var openCircle: (Int) -> Void = { _ in }
    /// The circle's catalog page (§5.10), from a circle row's menu.
    var openCirclePage: (Int) -> Void = { _ in }
    var openPeople: () -> Void = {}
    /// Invite People (§5.14), from the notice shown while you are alone.
    var openInvite: () -> Void = {}
    var openYourWants: () -> Void = {}
    var openOwes: () -> Void = {}
    var openActivity: () -> Void = {}
    var openUnsent: () -> Void = {}
    var addItem: (Int) -> Void = { _ in }
    /// Add to Plan (§5.8), opened from `plus` or the empty plan.
    var addCircles: ((SharedPlanAddCirclesSheet.Start) -> Void)?
}

/// The plan's home (design §5.2): the lens bar, notices, and every circle
/// with its items in walking order.
struct SharedPlanPlanScreen<TitleMenu: View>: View {
    let model: SharedPlanPlanModel
    let navigation: SharedPlanPlanNavigation
    @ViewBuilder let titleMenu: () -> TitleMenu

    @State private var actions: SharedPlanActionCenter
    @State private var lens: SharedPlanBoard.Lens
    @State private var notices = SharedPlanPlanNotices()
    /// The notices were decided while the board was away; they are decided
    /// again when it is back.
    @State private var noticesWaitForBoard = false
    /// The board showed before the plan's first sync, so the notices were
    /// decided from what was on the device; the first sync completes them.
    @State private var noticesWaitForFirstSync = false
    @State private var memory = SharedPlanLensMemory()
    @State private var openItem: SharedPlanItemReference?
    @State private var decide: SharedPlanDecideReference?
    @State private var showsSyncText = false
    @State private var lensBarHeight: CGFloat = 0
    /// Favorites for this Comiket, counted when the plan is empty.
    @State private var favoriteCount = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(
        model: SharedPlanPlanModel,
        navigation: SharedPlanPlanNavigation,
        @ViewBuilder titleMenu: @escaping () -> TitleMenu
    ) {
        self.model = model
        self.navigation = navigation
        self.titleMenu = titleMenu
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
        _lens = State(initialValue: SharedPlanLensStorage.lens(planID: model.planID))
    }

    var body: some View {
        content
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(model.plan?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu { titleMenu() }
            .modifier(SharedPlanSubtitle(text: model.subtitle))
            .toolbar { toolbar }
            .modifier(SharedPlanLensBarPlacement(isInList: lensBarIsInList) { lensBar })
            .sharedPlanActions(actions)
            .sheet(item: $openItem) { reference in
                SharedPlanItemSheet(model: model, reference: reference)
            }
            .sheet(item: $decide) { reference in
                SharedPlanDecideSheet(model: model, actions: actions, decisionID: reference.id)
            }
            .onAppear(perform: decideNotices)
            .onChange(of: lens) { _, lens in
                SharedPlanLensStorage.store(lens, planID: model.planID)
            }
            .onChange(of: model.requestedLens, initial: true) {
                guard let requested = model.requestedLens else { return }
                lens = requested
                model.requestedLens = nil
            }
            .modifier(SharedPlanNextCircleInset(model: model))
            .onChange(of: model.store.boardSources[model.planID]?.heads) {
                model.observeLedger()
                Task { await model.loadCatalog() }
                if notices == SharedPlanPlanNotices() { decideNotices() }
            }
            // The board waits for the member list on a first open; the
            // notices are decided when it arrives, not from the skeleton.
            .onChange(of: model.board == nil) { _, isNil in
                if !isNil, notices == SharedPlanPlanNotices() || noticesWaitForBoard { decideNotices() }
            }
            .onChange(of: model.isSynchronized) { _, isSynchronized in
                guard isSynchronized, noticesWaitForFirstSync, let board = model.board else { return }
                noticesWaitForFirstSync = false
                notices.complete(with: SharedPlanPlanContentBuilder.notices(model: model, board: board))
            }
            // Unsent changes are news whenever they happen; the notices
            // are decided again so the row can open Unsent Changes.
            .onChange(of: hasUnsentChanges) { decideNotices() }
            // The catalog's days arrive after the screen appears. Whether
            // the event is over belongs to the first decision, so Who Owes
            // Whom is there on the first visit, not after a round trip.
            .onChange(of: model.directory.isPastLastDay()) { _, isPast in
                if isPast { decideNotices() }
            }
            .task(id: model.planID) { await model.load() }
            // A catalog that opens after the plan names its circles then.
            .task(id: model.isCatalogOpen) {
                if model.isCatalogOpen { await model.loadCatalog() }
            }
            // The latest-activity row reads the inbox.
            .task(id: model.planID) { try? await model.store.refreshNotifications(limit: 50) }
            .task(id: model.store.syncStatuses[model.planID]) {
                // Claims for other people name buyers, which the store
                // checks against the latest complete member list.
                if case .synchronized = model.store.syncStatuses[model.planID] {
                    do {
                        try await model.store.refreshAllAllocationMembers(planID: model.planID)
                    } catch is CancellationError {
                    } catch {
                        model.memberListUnavailable = true
                    }
                }
            }
    }

    private var hasUnsentChanges: Bool {
        model.store.documentSnapshots[model.planID]?.syncIssue != nil
            || model.store.localEditLimit(planID: model.planID) != nil
    }

    private var lensBarIsInList: Bool {
        dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact
    }

    private var lensBar: some View {
        SharedPlanLensBar(lens: $lens, counts: model.board?.counts ?? .init(all: 0, toBuy: 0, needsBuyer: 0))
            .disabled(model.board == nil)
            .redacted(reason: model.board == nil ? .placeholder : [])
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                lensBarHeight = height
            }
    }

    @ViewBuilder
    private var content: some View {
        if let board = model.board {
            // The board's first frame already has its notices: deciding
            // them in `onChange` would draw the rows one frame without
            // them, then push every row down.
            let notices = notices == SharedPlanPlanNotices() || noticesWaitForBoard
                ? SharedPlanPlanContentBuilder.notices(model: model, board: board)
                : notices
            let builder = SharedPlanPlanContentBuilder(
                model: model, board: board, lens: lens, notices: notices, memory: memory
            )
            let content = listContent(builder.content(), board: board)
            SharedPlanList(
                content: content,
                handlers: handlers(board: board),
                accessibilityIdentifier: "shared-plan-board",
                topInset: lensBarIsInList ? 0 : lensBarHeight
            )
                .ignoresSafeArea(.container, edges: .vertical)
                .overlay { emptyState(board: board, content: content) }
        } else {
            SharedPlanSkeleton()
        }
    }

    /// The builder's rows, tagged with the lens so a lens change swaps
    /// the list at once, and led by the lens chips when they are in the
    /// list (§5.2.3).
    private func listContent(_ built: SharedPlanListContent, board: SharedPlanBoard) -> SharedPlanListContent {
        var content = built
        content.layoutKey = lens.rawValue
        if lensBarIsInList {
            var version = Hasher()
            version.combine(lens)
            for item in SharedPlanBoard.Lens.allCases { version.combine(board.counts.count(for: item)) }
            content.sections.insert(.init(id: "lens", kind: .header, rows: [.init(
                id: "lens",
                content: .custom(id: "lens", version: version.finalize()),
                isNavigable: false
            )]), at: 0)
        }
        return content
    }

    @ViewBuilder
    private func emptyState(board: SharedPlanBoard, content: SharedPlanListContent) -> some View {
        if board.circles.isEmpty {
            ContentUnavailableView {
                Label {
                    Text("Add the first circle", tableName: "SharedPlans", comment: "Empty plan title")
                } icon: {
                    Image(systemName: "plus.circle")
                }
            } description: {
                Text("Search the catalog, or pick from your favorites.", tableName: "SharedPlans", comment: "Empty plan description")
            } actions: {
                if let addCircles = navigation.addCircles, model.disabledReason == nil {
                    Button {
                        addCircles(.search)
                    } label: {
                        Text("Search Circles", tableName: "SharedPlans", comment: "Button in the empty plan")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.accentFill)
                    .foregroundStyle(Color.onAccentFill)
                    .accessibilityIdentifier("shared-plan-empty-search")
                    if favoriteCount > 0 {
                        Button {
                            addCircles(.favorites)
                        } label: {
                            Text("Add from Favorites (\(favoriteCount))", tableName: "SharedPlans", comment: "Button in the empty plan; the argument is how many favorites you have for this Comiket")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        .accessibilityIdentifier("shared-plan-empty-favorites")
                    }
                }
            }
            .task { favoriteCount = await model.favoriteWCIDs().count }
        } else if lens != .all, !content.sections.contains(where: { $0.id.hasPrefix("circle:") }) {
            switch lens {
            case .toBuy:
                ContentUnavailableView {
                    Label {
                        Text("Nothing for you to buy yet", tableName: "SharedPlans", comment: "Empty To Buy lens title")
                    } icon: {
                        Image(systemName: "bag")
                    }
                } description: {
                    Text("Tap I'll Buy on anything that needs a buyer.", tableName: "SharedPlans", comment: "Empty To Buy lens description")
                } actions: {
                    Button {
                        lens = .needsBuyer
                    } label: {
                        Text("Show Needs a Buyer", tableName: "SharedPlans", comment: "Button in the empty To Buy lens")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.primary)
                }
            default:
                ContentUnavailableView {
                    Label {
                        Text("Everything has a buyer", tableName: "SharedPlans", comment: "Empty Needs a Buyer lens title")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarLeading) { peopleButton }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { peopleButton }
        }
        // Always in place, so the bar never changes between states. When
        // editing is off it is disabled, which the toolbar draws dimmed; the
        // subtitle beside it says why (§8.1). A toolbar button ignores a
        // dimmed style of its own, so it cannot stay tappable to explain.
        if let addCircles = navigation.addCircles {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    addCircles(.plus)
                } label: {
                    Label {
                        Text("Add Circles", tableName: "SharedPlans", comment: "Add to Plan button with nothing selected")
                    } icon: {
                        Image(systemName: "plus")
                    }
                }
                .disabled(model.disabledReason != nil)
                .accessibilityIdentifier("shared-plan-add-circles-button")
            }
        }
        if #unavailable(iOS 26) {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsSyncText = true
                } label: {
                    Image(systemName: model.store.syncStatuses[model.planID].map(Self.isQuarantined) == true
                        ? "exclamationmark.icloud" : "icloud.slash")
                        .opacity(model.isOffline ? 1 : 0)
                        .frame(width: 44, height: 44)
                }
                .disabled(!model.isOffline)
                .popover(isPresented: $showsSyncText) {
                    Text(verbatim: model.subtitle)
                        .font(.subheadline)
                        .padding()
                        .presentationCompactAdaptation(.popover)
                }
                .accessibilityLabel(Text(verbatim: model.subtitle))
                .accessibilityHidden(!model.isOffline)
            }
        }
    }

    private var peopleButton: some View {
        Button(action: navigation.openPeople) {
            if model.people.isEmpty {
                SharedPlanFacePilePlaceholder()
            } else {
                SharedPlanFacePile(members: model.people)
            }
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(Text(peopleLabel))
        .accessibilityHint(Text("Opens people and settings", tableName: "SharedPlans", comment: "VoiceOver hint of the people button"))
        .accessibilityIdentifier("shared-plan-people")
    }

    private static func isQuarantined(_ status: SharedPlanSyncConnectionStatus) -> Bool {
        if case .quarantined = status { return true }
        return false
    }

    private var peopleLabel: String {
        let people = model.people
        let board = model.board
        let names = people.prefix(3).map { member in
            board.map { SharedPlanText.name(member.userID, in: $0) } ?? member.displayName
        }
        if people.count > 3 {
            return String(localized: "People: \(names.joined(separator: ", ")) and \(people.count - 3) more", table: "SharedPlans", comment: "VoiceOver label of the people button")
        }
        return String(localized: "People: \(names.formatted(.list(type: .and)))", table: "SharedPlans", comment: "VoiceOver label of the people button")
    }

    private func decideNotices() {
        memory.reset()
        guard let board = model.board else {
            // Try Again starts a fresh sync session, and the board waits
            // for its member list; the unsent row still goes at once, and
            // the rest is decided when the board is back.
            notices.follow(hasUnsentChanges: hasUnsentChanges)
            noticesWaitForBoard = true
            return
        }
        noticesWaitForBoard = false
        noticesWaitForFirstSync = model.isMissingFirstSync
        notices = SharedPlanPlanContentBuilder.notices(model: model, board: board)
    }

    // MARK: Row handlers

    private func handlers(board: SharedPlanBoard) -> SharedPlanListHandlers {
        var handlers = SharedPlanItemHandlers.make(
            model: model,
            actions: actions,
            openItem: { openItem = $0 },
            openDecision: { decide = $0 }
        )
        let itemSelect = handlers.select
        handlers.select = { id in
            if id.hasPrefix("circle:") || id.hasPrefix("more:") {
                if let wcID = Int(id.split(separator: ":").last ?? "") { navigation.openCircle(wcID) }
            } else if id.hasPrefix("empty:") {
                if let wcID = Int(id.split(separator: ":").last ?? "") { navigation.addItem(wcID) }
            } else if id == "you:wants" {
                navigation.openYourWants()
            } else if id == "notice:invite" {
                navigation.openInvite()
            } else if id == "notice:unsent" {
                navigation.openUnsent()
            } else if id == "notice:decide" {
                openFirstDecision()
            } else if id == "notice:owes" {
                navigation.openOwes()
            } else if id == "you:activity" {
                navigation.openActivity()
            } else {
                itemSelect(id)
            }
        }
        handlers.noticeButton = { id in
            guard id == "notice:cantEdit" else { return }
            Task {
                do {
                    try await model.store.reopenPlan(id: model.planID)
                } catch {
                    AppToast.showError(
                        String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                        subtitle: error.localizedDescription
                    )
                }
            }
        }
        handlers.custom = { id in
            if id == "lens" {
                return AnyView(SharedPlanLensBar(lens: $lens, counts: board.counts, horizontalInset: 0))
            }
            guard id == "you:activity", let group = SharedPlanActivityFeed.latest(model: model) else {
                return AnyView(EmptyView())
            }
            return AnyView(SharedPlanActivityRow(group: group, model: model, board: board, isCompact: true))
        }
        handlers.contextMenu = { id in
            if id.hasPrefix("circle:"), let wcID = Int(id.split(separator: ":").last ?? "") {
                return SharedPlanItemHandlers.circleMenu(
                    wcID: wcID,
                    model: model,
                    actions: actions,
                    openCirclePage: navigation.openCirclePage
                )
            }
            return SharedPlanItemHandlers.itemMenu(id: id, model: model, actions: actions) { openItem = $0 }
        }
        return handlers
    }

    private func openFirstDecision() {
        guard let first = model.openDecisions.first else { return }
        decide = SharedPlanDecideReference(id: first.id)
    }
}

// MARK: Navigation bar pieces

/// The plan subtitle on iOS 26; iOS 18 shows the sync glyph instead.
private struct SharedPlanSubtitle: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

/// The lens bar is attached for the life of the screen (§5.2.3): a
/// `safeAreaBar` on iOS 26, an inset on `.bar` material on iOS 18. At
/// accessibility sizes and compact height the chips are the list's first
/// row instead, and the attached bar holds nothing.
struct SharedPlanLensBarPlacement<Bar: View>: ViewModifier {
    let isInList: Bool
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.safeAreaBar(edge: .top) {
                if isInList {
                    Color.clear.frame(height: 0)
                } else {
                    bar()
                }
            }
        } else {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isInList {
                        Color.clear.frame(height: 0)
                    } else {
                        bar()
                            .background(.bar)
                            .overlay(alignment: .bottom) { Divider() }
                    }
                }
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

/// The selected lens, per plan, on this device.
enum SharedPlanLensStorage {
    static func lens(planID: String, defaults: UserDefaults = .standard) -> SharedPlanBoard.Lens {
        defaults.string(forKey: key(planID)).flatMap(SharedPlanBoard.Lens.init(rawValue:)) ?? .all
    }

    static func store(_ lens: SharedPlanBoard.Lens, planID: String, defaults: UserDefaults = .standard) {
        defaults.set(lens.rawValue, forKey: key(planID))
    }

    /// Forgets every lens stored under this storage namespace, so a Debug
    /// scenario opens on All at every launch.
    static func removeAll(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Bound to the storage namespace, like the app's other device state,
    /// so a scenario never reads a lens a real account chose.
    private static var prefix: String { "SharedPlans.lens.\(AppEnvironment.current.storageNamespace)." }

    private static func key(_ planID: String) -> String { prefix + planID }
}
