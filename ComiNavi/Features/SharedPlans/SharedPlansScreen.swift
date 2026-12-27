import SwiftUI

/// The places the Shared Plans tab pushes (design §4.1).
enum SharedPlansRoute: Hashable {
    /// A plan other than the tab's own, such as an archived one.
    case plan(String)
    case circle(planID: String, wcID: Int)
    case people(String)
    /// A member's Person page; your own is Your wants (§5.13).
    case person(planID: String, userID: String)
    case removedPeople(String)
    /// Invite People (§5.14): the invite link and stopping links.
    case invite(String)
    case archivedPlans
    /// Who Owes Whom (§5.18), one debt's items, and bought items with no price.
    case owes(String)
    case owesBreakdown(planID: String, debtID: String)
    case unpriced(String)
    /// The plan's activity (§5.17).
    case activity(String)
    /// Changes this iPhone could not send (§5.19).
    case unsent(String)
    /// A circle with its item sheet or Decide sheet open on top, from
    /// Activity or a notification (§4.2).
    case circleFocus(planID: String, wcID: Int, focus: SharedPlanCircleFocus)
    /// A circle's catalog page, without the plan's links (§5.10).
    case circlePage(SharedPlanCirclePage)
}

private enum SharedPlansSheet: Identifiable {
    case create(comiketNo: Int)
    case join
    case addItem(planID: String, wcID: Int)
    case addCircles(planID: String, start: SharedPlanAddCirclesSheet.Start)
    case favorites(planID: String)

    var id: String {
        switch self {
        case .create(let comiketNo): "create-\(comiketNo)"
        case .join: "join"
        case let .addItem(planID, wcID): "add-item-\(planID)-\(wcID)"
        case let .addCircles(planID, _): "add-circles-\(planID)"
        case .favorites(let planID): "favorites-\(planID)"
        }
    }
}

/// The open plans' live models, one per plan, so the Plan screen, its
/// Circle screens, sheets and the next-circle accessory share one board.
@MainActor
final class SharedPlanModelCache {
    static let shared = SharedPlanModelCache()

    private var models: [String: SharedPlanPlanModel] = [:]
    let directory = SharedPlanCatalogDirectory()
    /// Where every model reads the app's catalog. A model stays here for the
    /// app's life, so it gets the place and not the catalog of the moment:
    /// when Shared Plans is the first tab, that one is still nil.
    private let catalogSource: @MainActor () -> CirclemsDataSource?

    init(
        catalogSource: @escaping @MainActor () -> CirclemsDataSource? = { AppData.catalogLibrary.dataSource }
    ) {
        self.catalogSource = catalogSource
    }

    func model(
        planID: String,
        store: SharedPlanStore,
        me: String?
    ) -> SharedPlanPlanModel {
        if let model = models[planID], model.me == me, model.store === store { return model }
        let model = SharedPlanPlanModel(
            store: store,
            planID: planID,
            me: me,
            directory: directory,
            catalogSource: catalogSource
        )
        model.followCatalog()
        models[planID] = model
        return model
    }
}

struct SharedPlansScreen: View {
    let store: SharedPlanStore
    @State private var navigationPath: [SharedPlansRoute] = []
    @State private var presentedSheet: SharedPlansSheet?
    @State private var primaryPlanID: String?
    @State private var hasLoadedPrimaryPreference = false
    /// The plan chosen while no catalog was open, for example from a
    /// notification on a cold launch. The catalog that opens later does not
    /// replace it with the plan last used for that Comiket.
    @State private var planChosenBeforeCatalog: String?
    @State private var requestsSignInAfterDismissal = false
    /// A plan to open from outside the tab, kept until the plan is in the
    /// list or the service says it is not among your plans.
    @State private var pendingRequest: SharedPlanRouter.Request?
    /// The one question to the server about a pending request whose plan
    /// is not in the list.
    @State private var missingPlanLookup: Task<Void, Never>?
    /// Opens the event of the last request; a newer request ends it.
    @State private var eventOpening: Task<Void, Never>?
    @State private var models = SharedPlanModelCache.shared
    /// The plan list has been fetched once since the tab appeared, so an
    /// empty list means there are no plans rather than not yet (§5.1).
    @State private var hasRefreshed = false
    /// The plan that Rename in the title menu is renaming, with the name
    /// typed so far (design §5.11).
    @State private var renamingPlanID: String?
    @State private var renameText = ""
    let comiketNo: Int?
    let currentUserID: String?
    let features: SharedPlanPresentationFeatures
    let favoriteImportService: any CirclemsFavoriteImportServicing
    let catalogDataSource: CirclemsDataSource?
    let router: SharedPlanRouter
    /// Opens ComiNavi sign-in. The shell supplies it. Without it, signed-out
    /// surfaces tell the person to sign in from the Profile tab.
    let onRequestSignIn: (() -> Void)?
    private let primaryPlanPreference: SharedPlanPrimaryPlanPreference

    init(
        store: SharedPlanStore,
        comiketNo: Int?,
        currentUserID: String? = nil,
        features: SharedPlanPresentationFeatures = .production,
        favoriteImportService: (any CirclemsFavoriteImportServicing)? = nil,
        catalogDataSource: CirclemsDataSource? = AppData.catalogLibrary.dataSource,
        router: SharedPlanRouter = AppData.sharedPlanRouter,
        primaryPlanDefaults: UserDefaults = .standard,
        onRequestSignIn: (() -> Void)? = nil
    ) {
        self.store = store
        self.comiketNo = comiketNo
        self.currentUserID = currentUserID
        self.features = features
        self.favoriteImportService = favoriteImportService
            ?? CominaviAccountFavorites(client: .shared, accountID: currentUserID)
        self.catalogDataSource = catalogDataSource
        self.router = router
        self.onRequestSignIn = onRequestSignIn
        primaryPlanPreference = SharedPlanPrimaryPlanPreference(defaults: primaryPlanDefaults)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            primaryPlanHome
                .navigationDestination(for: SharedPlansRoute.self) { route in
                    Group {
                        switch route {
                        case let .plan(planID):
                            planScreen(planID: planID, isPushed: true)
                        case let .circle(planID, wcID):
                            SharedPlanCircleScreen(
                                model: model(planID),
                                wcID: wcID,
                                addItem: { presentedSheet = .addItem(planID: planID, wcID: $0) },
                                openCirclePage: { openCirclePage(planID: planID, wcID: $0) }
                            )
                        case let .circleFocus(planID, wcID, focus):
                            SharedPlanCircleScreen(
                                model: model(planID),
                                wcID: wcID,
                                focus: focus,
                                addItem: { presentedSheet = .addItem(planID: planID, wcID: $0) },
                                openCirclePage: { openCirclePage(planID: planID, wcID: $0) }
                            )
                        case let .circlePage(page):
                            CircleDetailView(circle: page.circle, dataSource: page.dataSource, showsSharedPlans: false)
                        case let .activity(planID):
                            SharedPlanActivityScreen(model: model(planID))
                        case let .unsent(planID):
                            SharedPlanUnsentScreen(model: model(planID))
                        case let .people(planID):
                            SharedPlanPeopleScreen(
                                model: model(planID),
                                features: features,
                                importCirclemsFavorites: isCirclemsLinked
                                    ? { presentedSheet = .favorites(planID: planID) }
                                    : nil,
                                onArchived: { navigationPath.removeAll() }
                            )
                        case let .person(planID, userID):
                            SharedPlanPersonScreen(
                                model: model(planID),
                                userID: userID,
                                features: features,
                                openOwes: { debtID in
                                    navigationPath.append(debtID.map { .owesBreakdown(planID: planID, debtID: $0) } ?? .owes(planID))
                                }
                            ) { wcID in
                                navigationPath.append(.circle(planID: planID, wcID: wcID))
                            }
                        case let .removedPeople(planID):
                            SharedPlanRemovedPeopleScreen(model: model(planID), features: features)
                        case let .invite(planID):
                            SharedPlanInviteScreen(model: model(planID), features: features)
                        case .archivedPlans:
                            SharedPlanArchivedPlansScreen(store: store)
                        case let .owes(planID):
                            SharedPlanOwesScreen(model: model(planID))
                        case let .owesBreakdown(planID, debtID):
                            SharedPlanOwesBreakdownScreen(model: model(planID), debtID: debtID)
                        case let .unpriced(planID):
                            SharedPlanUnpricedScreen(model: model(planID))
                        }
                    }
                    .trackPage(route.screen, instance: route.hashValue)
                }
        }
        .alert(
            Text("Rename Plan", tableName: "SharedPlans", comment: "Alert title: give the plan a new name"),
            isPresented: Binding(
                get: { renamingPlanID != nil },
                set: { if !$0 { renamingPlanID = nil } }
            )
        ) {
            TextField(
                String(localized: "Plan name", table: "SharedPlans", comment: "New Plan: the name field's label"),
                text: $renameText
            )
            .accessibilityIdentifier("shared-plan-rename-field")
            Button(role: .cancel) {} label: {
                Text("Cancel", tableName: "SharedPlans", comment: "Button")
            }
            Button(action: commitRename) {
                Text("Save", tableName: "SharedPlans", comment: "Button")
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("shared-plan-rename-save")
        }
        .sheet(item: $presentedSheet, onDismiss: completeQueuedSheetTransition) { sheet in
            Group {
                switch sheet {
                case .create(let comiketNo):
                    SharedPlanNewPlanSheet(
                        store: store,
                        comiketNo: comiketNo,
                        catalogDataSource: catalogDataSource,
                        onCreated: selectPrimaryPlan
                    )
                case .join:
                    // Signing in waits until this sheet has gone.
                    SharedPlanJoinSheet(source: .paste) {
                        requestsSignInAfterDismissal = true
                    }
                case let .addItem(planID, wcID):
                    SharedPlanAddItemSheet(model: model(planID), wcID: wcID)
                case let .addCircles(planID, start):
                    SharedPlanAddCirclesSheet(
                        model: model(planID),
                        start: start,
                        importCirclemsFavorites: isCirclemsLinked
                            ? { presentedSheet = .favorites(planID: planID) }
                            : nil
                    )
                case .favorites(let planID):
                    if let plan = store.plans.first(where: { $0.id == planID }) {
                        SharedPlanFavoriteImportScreen(
                            store: store,
                            previewService: favoriteImportService,
                            planID: plan.id,
                            eventNumber: plan.comiketNo,
                            features: features
                        )
                    }
                }
            }
            .trackPage(sheet.screen, .sheet)
        }
        .task(id: primaryPreferenceKey) {
            hasLoadedPrimaryPreference = false
            let storedPlanID = primaryPlanPreference.planID(
                userID: currentUserID,
                comiketNo: comiketNo
            )
            await store.load()
            // The catalog opened during the load, and the task for its
            // Comiket decides.
            guard !Task.isCancelled else { return }
            if comiketNo != nil, let chosen = planChosenBeforeCatalog {
                planChosenBeforeCatalog = nil
                primaryPlanID = chosen
                primaryPlanPreference.setPlanID(chosen, userID: currentUserID, comiketNo: comiketNo)
            } else {
                primaryPlanID = storedPlanID
            }
            hasLoadedPrimaryPreference = true
            reconcilePrimaryPlan()
            guard currentUserID != nil else {
                hasRefreshed = true
                return
            }
            await store.refresh()
            hasRefreshed = true
            reconcilePrimaryPlan()
        }
        // The selected plan syncs while this tab is visible, so friends'
        // changes arrive before a screen opens, and a pushed screen that
        // closes never ends the session (design §9.5).
        .task(id: syncedPlanID) {
            guard let syncedPlanID else { return }
            await store.loadBoard(planID: syncedPlanID)
            await store.holdSync(planID: syncedPlanID)
        }
        .onChange(of: activePlanSignature) {
            reconcilePrimaryPlan()
            openPendingRequest()
        }
        .onChange(of: store.isLoaded) {
            reconcilePrimaryPlan()
            openPendingRequest()
        }
        .onChange(of: hasLoadedPrimaryPreference) {
            openPendingRequest()
        }
        .onChange(of: hasRefreshed) {
            openPendingRequest()
        }
        .onChange(of: router.generation, initial: true) {
            guard let request = router.take() else { return }
            pendingRequest = request
            openPendingRequest()
        }
        .task(id: activePlanSignature) {
            // The title menu says how many people each plan has.
            for plan in allActivePlans where store.membersByPlanID[plan.id] == nil {
                try? await store.refreshMembers(planID: plan.id)
            }
        }
        // A Join that waited for the network and was then refused has no
        // sheet left to say so.
        .onChange(of: store.unreportedJoinRefusals, initial: true) {
            let refusals = store.takeUnreportedJoinRefusals()
            guard !refusals.isEmpty else { return }
            // One toast, with each reason once.
            var reasons: [String] = []
            for refusal in refusals where !reasons.contains(refusal.message) {
                reasons.append(refusal.message)
            }
            // The Join sheet can be open with another link.
            SharedPlanPresentationGate.whenClear {
                AppToast.showError(
                    String(localized: "Couldn't join the plan", table: "SharedPlans", comment: "Toast when a plan refused a Join that had waited for the network"),
                    subtitle: reasons.joined(separator: "\n")
                )
            }
        }
        .onChange(of: store.issueMessage) { _, message in
            guard let message else { return }
            AppToast.showError(
                String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                subtitle: message
            )
            store.issueMessage = nil
        }
    }

    private func model(_ planID: String) -> SharedPlanPlanModel {
        models.model(planID: planID, store: store, me: currentUserID)
    }

    private func planScreen(planID: String, isPushed: Bool = false) -> some View {
        SharedPlanPlanScreen(
            model: model(planID),
            navigation: SharedPlanPlanNavigation(
                openCircle: { navigationPath.append(.circle(planID: planID, wcID: $0)) },
                openCirclePage: { openCirclePage(planID: planID, wcID: $0) },
                openPeople: { navigationPath.append(.people(planID)) },
                openInvite: { navigationPath.append(.invite(planID)) },
                openYourWants: {
                    guard let currentUserID else { return }
                    navigationPath.append(.person(planID: planID, userID: currentUserID))
                },
                openOwes: { navigationPath.append(.owes(planID)) },
                openActivity: { navigationPath.append(.activity(planID)) },
                openUnsent: { navigationPath.append(.unsent(planID)) },
                addItem: { presentedSheet = .addItem(planID: planID, wcID: $0) },
                addCircles: { presentedSheet = .addCircles(planID: planID, start: $0) }
            )
        ) {
            titleMenu(planID: planID, isPushed: isPushed)
        }
    }

    /// Pushes the circle's catalog page once its record is read from the
    /// device, so the page arrives complete (§5.10). A second tap while
    /// it is on top pushes nothing.
    private func openCirclePage(planID: String, wcID: Int) {
        let model = model(planID)
        Task {
            guard let page = await model.circlePage(wcID),
                  navigationPath.last != .circlePage(page)
            else { return }
            navigationPath.append(.circlePage(page))
        }
    }

    /// Only the owner renames, and only an active plan (design §5.11).
    private func canRename(_ planID: String) -> Bool {
        guard let plan = store.plans.first(where: { $0.id == planID }) else { return false }
        return plan.role == .owner && plan.lifecycle == .active && features.writesEnabled
    }

    private func commitRename() {
        guard let planID = renamingPlanID else { return }
        renamingPlanID = nil
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, canRename(planID) else { return }
        rename(planID, to: name)
    }

    private func rename(_ planID: String, to name: String) {
        Task {
            do {
                try await store.renamePlan(id: planID, name: name)
            } catch {
                AppToast.showError(
                    String(localized: "Couldn't rename the plan", table: "SharedPlans", comment: "Toast when renaming fails"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }

    /// The plan switcher and the plan's actions (design §5.11).
    @ViewBuilder
    private func titleMenu(planID: String, isPushed: Bool) -> some View {
        if !isPushed {
            if !activePlans.isEmpty {
                planPicker(activePlans, planID: planID) {
                    Text("Plans", tableName: "SharedPlans", comment: "Title menu: the plan picker")
                }
            }
            ForEach(otherComikets, id: \.self) { number in
                Menu {
                    planPicker(allActivePlans.filter { $0.comiketNo == number }, planID: planID) {
                        Text(verbatim: "C\(number)")
                    }
                } label: {
                    Text("C\(number) Plans", tableName: "SharedPlans", comment: "Title menu: plans for another Comiket; the argument is its number")
                }
            }
        }
        Section {
            if canRename(planID) {
                Button {
                    renameText = store.plans.first { $0.id == planID }?.name ?? ""
                    renamingPlanID = planID
                } label: {
                    Label {
                        Text("Rename…", tableName: "SharedPlans", comment: "Title menu item: rename the plan")
                    } icon: {
                        Image(systemName: "pencil")
                    }
                }
            }
            Button {
                navigationPath.append(.people(planID))
            } label: {
                Label {
                    Text("People and Settings", tableName: "SharedPlans", comment: "Title menu item and screen title")
                } icon: {
                    Image(systemName: "person.2")
                }
            }
            Button {
                navigationPath.append(.owes(planID))
            } label: {
                Label {
                    Text("Who Owes Whom", tableName: "SharedPlans", comment: "Screen and menu title: what members owe each other")
                } icon: {
                    Image(systemName: "yensign.circle")
                }
            }
        }
        if !isPushed {
            Section {
                if canCreatePlan {
                    Button(action: presentCreateSheet) {
                        Label {
                            Text("New Plan…", tableName: "SharedPlans", comment: "Title menu item")
                        } icon: {
                            Image(systemName: "plus")
                        }
                    }
                }
                Button {
                    presentedSheet = .join
                } label: {
                    Label {
                        Text("Join with an Invite Link…", tableName: "SharedPlans", comment: "Title menu item")
                    } icon: {
                        Image(systemName: "link")
                    }
                }
                if hasArchivedPlans {
                    Button {
                        navigationPath.append(.archivedPlans)
                    } label: {
                        Label {
                            Text("Archived Plans", tableName: "SharedPlans", comment: "Title menu item and screen title")
                        } icon: {
                            Image(systemName: "archivebox")
                        }
                    }
                }
            }
        }
    }

    /// An inline picker of plans, each with "C104 · 6 people" under its
    /// name, so the checkmark and VoiceOver selection come from the system.
    private func planPicker(
        _ plans: [SharedPlan],
        planID: String,
        @ViewBuilder label: () -> some View
    ) -> some View {
        Picker(
            selection: Binding(
                get: { primaryPlanID ?? planID },
                set: { selectPrimaryPlan($0) }
            )
        ) {
            ForEach(plans) { plan in
                Button {} label: {
                    Text(verbatim: plan.name)
                    Text(verbatim: planSubtitle(plan))
                }
                .tag(plan.id)
            }
        } label: {
            label()
        }
        .pickerStyle(.inline)
    }

    /// "C104 · 6 people", or "C104" before the member list has loaded.
    private func planSubtitle(_ plan: SharedPlan) -> String {
        let event = "C\(plan.comiketNo)"
        guard let members = store.membersByPlanID[plan.id] else { return event }
        let count = members.count { $0.membershipStatus == .active }
        return event + SharedPlanText.separator
            + String(localized: "\(count) people", table: "SharedPlans", comment: "How many people are in the plan")
    }

    /// Comikets other than the open catalog's with active plans.
    private var otherComikets: [Int] {
        Array(Set(allActivePlans.map(\.comiketNo)).subtracting(comiketNo.map { [$0] } ?? [])).sorted()
    }

    private var hasArchivedPlans: Bool {
        store.plans.contains { $0.lifecycle == .archived } || !store.recoveryDocuments.isEmpty
    }

    private var isCirclemsLinked: Bool {
        AppData.profileStore.profile?.identities.contains { $0.provider == "circlems" } ?? false
    }

    @ViewBuilder
    private var primaryPlanHome: some View {
        if !store.isLoaded || !hasLoadedPrimaryPreference || (allActivePlans.isEmpty && !hasRefreshed) {
            SharedPlanLoadingPlan()
                .navigationTitle(Text("Shared Plans", tableName: "SharedPlans", comment: "Tab title"))
                .navigationBarTitleDisplayMode(.inline)
        } else if let primaryPlan {
            planScreen(planID: primaryPlan.id)
                .trackPage(.plan, .root, instance: primaryPlan.id.hashValue)
                .id(primaryPlan.id)
        } else if allActivePlans.isEmpty, currentUserID != nil, store.planListUnavailable {
            // The list is unknown, not empty: never offer a first plan to
            // someone whose plans just didn't load.
            ContentUnavailableView {
                Label {
                    Text("Couldn't load your plans", tableName: "SharedPlans", comment: "Shared Plans tab when the plan list could not be fetched and none is stored")
                } icon: {
                    Image(systemName: "wifi.exclamationmark")
                }
            } description: {
                Text("Check your connection and try again.", tableName: "SharedPlans")
            } actions: {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Text("Try Again", tableName: "SharedPlans")
                }
                .disabled(store.isRefreshing)
                .accessibilityIdentifier("shared-plan-list-try-again")
            }
            .accessibilityIdentifier("shared-plan-list-unavailable")
            .navigationTitle(Text("Shared Plans", tableName: "SharedPlans", comment: "Tab title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { planListToolbar }
        } else if allActivePlans.isEmpty {
            SharedPlanIntro(
                isSignedIn: currentUserID != nil,
                createUnavailableReason: createUnavailableReason,
                onSignIn: onRequestSignIn,
                onCreate: presentCreateSheet,
                onJoin: { presentedSheet = .join }
            )
            .navigationTitle(Text("Shared Plans", tableName: "SharedPlans", comment: "Tab title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { planListToolbar }
        } else {
            // Plans exist and the one to open is being chosen (§5.1).
            SharedPlanLoadingPlan()
                .navigationTitle(Text("Shared Plans", tableName: "SharedPlans", comment: "Tab title"))
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// Toolbar for the tab root when no plan is open. Archived plans and
    /// unsent copies stay reachable even when no active plan exists.
    @ToolbarContentBuilder
    private var planListToolbar: some ToolbarContent {
        if hasArchivedPlans {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    navigationPath.append(.archivedPlans)
                } label: {
                    Label {
                        Text("Archived Plans", tableName: "SharedPlans", comment: "Title menu item and screen title")
                    } icon: {
                        Image(systemName: "archivebox")
                    }
                }
                .accessibilityIdentifier("shared-plan-archived-plans")
            }
        }
    }

    private var primaryPlan: SharedPlan? {
        guard let primaryPlanID else { return nil }
        return allActivePlans.first { $0.id == primaryPlanID }
    }

    /// The selected plan, when this member can sync it.
    private var syncedPlanID: String? {
        guard let primaryPlan, primaryPlan.role != .viewer else { return nil }
        return primaryPlan.id
    }

    private var primaryPreferenceKey: String {
        SharedPlanPrimaryPlanPreference.storageKey(
            userID: currentUserID,
            comiketNo: comiketNo
        )
    }

    private var activePlanSignature: String {
        allActivePlans.map(\.id).joined(separator: ",")
    }

    private var canCreatePlan: Bool {
        createUnavailableReason == nil
    }

    /// Why Create is disabled, shown under the button instead of a dimmed
    /// control with no explanation.
    private var createUnavailableReason: LocalizedStringResource? {
        guard currentUserID != nil else {
            return "Sign in to create a plan."
        }
        guard let comiketNo else {
            return "Open a Comiket catalog to create a plan for that event."
        }
        guard features.writesEnabled else {
            return "Shared Plans are read-only right now. Try again later."
        }
        guard store.createAvailability(comiketNo: comiketNo).canCreate else {
            return "You have \(SharedPlanCreateAvailability.maximumOwnedActivePlans) active plans for C\(comiketNo), which is the limit. Archive a plan to create another."
        }
        return nil
    }

    private func reconcilePrimaryPlan() {
        guard store.isLoaded, hasLoadedPrimaryPreference else { return }
        let resolvedPlanID = SharedPlanPrimaryPlanPreference.resolvedPlanID(
            primaryPlanID,
            among: allActivePlans,
            openComiket: comiketNo
        )
        guard resolvedPlanID != primaryPlanID else { return }
        primaryPlanID = resolvedPlanID
        primaryPlanPreference.setPlanID(
            resolvedPlanID,
            userID: currentUserID,
            comiketNo: comiketNo
        )
        navigationPath.removeAll()
    }

    private func selectPrimaryPlan(_ planID: String) {
        guard allActivePlans.contains(where: { $0.id == planID }) else { return }
        planChosenBeforeCatalog = comiketNo == nil ? planID : nil
        primaryPlanID = planID
        primaryPlanPreference.setPlanID(
            planID,
            userID: currentUserID,
            comiketNo: comiketNo
        )
        navigationPath.removeAll()
        presentedSheet = nil
    }

    /// Opens a plan asked for from outside the tab (design §4.2): a plan
    /// you joined, even one for another Comiket, or a circle in a plan.
    private func openPendingRequest() {
        guard let request = pendingRequest,
              store.isLoaded,
              hasLoadedPrimaryPreference
        else { return }
        guard let plan = store.plans.first(where: { $0.id == request.planID }) else {
            lookUpMissingPlan(of: request)
            return
        }
        pendingRequest = nil
        presentedSheet = nil
        eventOpening?.cancel()
        if plan.lifecycle == .active {
            selectPrimaryPlan(plan.id)
        } else {
            navigationPath = [.plan(plan.id)]
        }
        switch request {
        case let .plan(_, joinedName?):
            // The join sheet is still closing, and a toast shown now would
            // close with it.
            SharedPlanPresentationGate.whenClear {
                AppToast.showSuccess(
                    String(localized: "You joined \(joinedName)", table: "SharedPlans", comment: "Toast after joining a plan; the argument is the plan's name"),
                    subtitle: nil
                )
            }
        case let .circle(planID, wcID):
            navigationPath.append(.circle(planID: planID, wcID: wcID))
        case let .event(planID, eventID, source):
            Telemetry.shared.record(.push, .routed, source: source)
            eventOpening = Task { await openEvent(planID: planID, eventID: eventID, source: source) }
        case let .toBuy(planID):
            model(planID).requestedLens = .toBuy
        case .plan:
            break
        }
    }

    /// The plan of a request is not in the list. The server is asked once,
    /// after the tab's first refresh. A plan that is still absent is one
    /// you are not in anymore, so the request ends with a toast. It used to
    /// wait for good, and a plan that came back later closed whatever was
    /// on screen then.
    private func lookUpMissingPlan(of request: SharedPlanRouter.Request) {
        // Signed out, the request waits for the sign-in.
        guard currentUserID != nil, hasRefreshed, missingPlanLookup == nil else { return }
        missingPlanLookup = Task {
            let result = await SharedPlanMissingPlan.lookUp(planID: request.planID, in: store)
            missingPlanLookup = nil
            // A newer request took its place, or the plan arrived and
            // opened while the server answered.
            guard pendingRequest == request, let message = result.message else {
                openPendingRequest()
                return
            }
            // The store fetches the list again after a Join until it
            // arrives, and the plan opens then.
            if result == .unknown, case .plan(_, _?) = request { return }
            if let source = request.notificationSource {
                Telemetry.shared.record(.push, .unavailable, source: source)
            } else {
                Telemetry.shared.record(.deepLink, .unavailable)
            }
            pendingRequest = nil
            AppToast.showError(message, subtitle: nil)
        }
    }

    /// Opens a notification's circle, item or question once the plan and
    /// the inbox have it, unless the person has gone somewhere else by then.
    private func openEvent(planID: String, eventID: String, source: NotificationSource) async {
        let trace = Workflow(.push, source: source)
        let path = navigationPath
        var isStillHere: Bool {
            !Task.isCancelled && navigationPath == path
                && (primaryPlanID == planID || path == [.plan(planID)])
        }
        let model = model(planID)
        if model.board == nil { await model.load() }
        if !store.notifications.contains(where: { $0.id == eventID }) {
            try? await Workflow.$current.withValue(trace) { try await store.refreshNotifications(limit: 50) }
        }
        // The catalog can open during that request, and the board then waits
        // for its first lookup.
        await model.loadCatalog()
        // The board of a plan that this device has not connected to yet
        // also waits for its first sync.
        let deadline = ContinuousClock.now + .seconds(30)
        while model.board == nil, isStillHere, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard isStillHere, let board = model.board,
              let route = SharedPlanActivityFeed.route(
                  SharedPlanActivity.target(
                      eventID: eventID,
                      notifications: store.notifications,
                      ledger: store.boardSources[planID]?.ledger ?? []
                  ),
                  planID: planID,
                  board: board
              )
        else {
            trace.finish(isStillHere ? .unavailable : .cancelled)
            return
        }
        navigationPath.append(route)
        trace.finish(.ready)
    }

    private func completeQueuedSheetTransition() {
        if requestsSignInAfterDismissal {
            requestsSignInAfterDismissal = false
            onRequestSignIn?()
            return
        }
        reconcilePrimaryPlan()
    }

    private func presentCreateSheet() {
        guard let comiketNo else { return }
        presentedSheet = .create(comiketNo: comiketNo)
    }

    /// Active plans for the open catalog's Comiket.
    private var activePlans: [SharedPlan] {
        allActivePlans.filter { comiketNo == nil || $0.comiketNo == comiketNo }
    }

    /// Active plans for every Comiket; the tab can show any of them (§4.3).
    private var allActivePlans: [SharedPlan] {
        store.plans.filter { $0.lifecycle == .active }
    }

}

private extension SharedPlansRoute {
    var screen: ProductScreen? {
        switch self {
        case .plan: .plan
        case .circle, .circleFocus: .planCircle
        case .circlePage: nil // CircleDetailView owns this transition.
        case .activity: .activity
        case .unsent: .unsent
        case .people, .person, .removedPeople: .people
        case .invite: .invite
        case .archivedPlans: .archived
        case .owes, .owesBreakdown, .unpriced: .settlement
        }
    }
}

private extension SharedPlansSheet {
    var screen: ProductScreen {
        switch self {
        case .create: .create
        case .join: .join
        case .addItem: .item
        case .addCircles: .addCircles
        case .favorites: .importFavorites
        }
    }
}
