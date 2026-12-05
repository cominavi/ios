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
    case archivedPlans
}

private enum SharedPlansSheet: Identifiable {
    case create(comiketNo: Int)
    case join
    case addItem(planID: String, wcID: Int)
    case favorites(planID: String)

    var id: String {
        switch self {
        case .create(let comiketNo): "create-\(comiketNo)"
        case .join: "join"
        case let .addItem(planID, wcID): "add-item-\(planID)-\(wcID)"
        case .favorites(let planID): "favorites-\(planID)"
        }
    }
}

/// The open plans' live models, one per plan, kept while the tab exists so
/// the Plan screen, its Circle screens and sheets share one board.
@MainActor
private final class SharedPlanModelCache {
    private var models: [String: SharedPlanPlanModel] = [:]
    let directory = SharedPlanCatalogDirectory()

    func model(
        planID: String,
        store: SharedPlanStore,
        me: String?,
        catalogDataSource: CirclemsDataSource?
    ) -> SharedPlanPlanModel {
        if let model = models[planID], model.me == me { return model }
        let model = SharedPlanPlanModel(
            store: store,
            planID: planID,
            me: me,
            directory: directory,
            catalogDataSource: catalogDataSource
        )
        models[planID] = model
        return model
    }
}

struct SharedPlansScreen: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let store: SharedPlanStore
    @State private var navigationPath: [SharedPlansRoute] = []
    @State private var presentedSheet: SharedPlansSheet?
    @State private var queuedSheet: SharedPlansSheet?
    @State private var queuedRoute: SharedPlansRoute?
    @State private var primaryPlanID: String?
    @State private var hasLoadedPrimaryPreference = false
    @State private var presentsInvitationAfterDismissal = false
    @State private var requestsSignInAfterDismissal = false
    @State private var models = SharedPlanModelCache()
    /// The plan list has been fetched once since the tab appeared, so an
    /// empty list means there are no plans rather than not yet (§5.1).
    @State private var hasRefreshed = false
    let comiketNo: Int?
    let currentUserID: String?
    let features: SharedPlanPresentationFeatures
    let favoriteImportService: any CirclemsFavoriteImportServicing
    let catalogDataSource: CirclemsDataSource?
    let invitationInbox: SharedPlanInvitationInbox
    /// Opens ComiNavi sign-in. The shell supplies it. Without it, signed-out
    /// surfaces tell the person to sign in from the Profile tab.
    let onRequestSignIn: (() -> Void)?
    private let primaryPlanPreference: SharedPlanPrimaryPlanPreference

    init(
        store: SharedPlanStore,
        comiketNo: Int?,
        currentUserID: String? = nil,
        features: SharedPlanPresentationFeatures = .production,
        favoriteImportService: any CirclemsFavoriteImportServicing = CominaviServiceClient.shared,
        catalogDataSource: CirclemsDataSource? = AppData.catalogLibrary.dataSource,
        invitationInbox: SharedPlanInvitationInbox = AppData.sharedPlanInvitationInbox,
        primaryPlanDefaults: UserDefaults = .standard,
        onRequestSignIn: (() -> Void)? = nil
    ) {
        self.store = store
        self.comiketNo = comiketNo
        self.currentUserID = currentUserID
        self.features = features
        self.favoriteImportService = favoriteImportService
        self.catalogDataSource = catalogDataSource
        self.invitationInbox = invitationInbox
        self.onRequestSignIn = onRequestSignIn
        primaryPlanPreference = SharedPlanPrimaryPlanPreference(defaults: primaryPlanDefaults)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            primaryPlanHome
                .navigationDestination(for: SharedPlansRoute.self) { route in
                    switch route {
                    case let .plan(planID):
                        planScreen(planID: planID, isPushed: true)
                    case let .circle(planID, wcID):
                        SharedPlanCircleScreen(model: model(planID), wcID: wcID) { wcID in
                            presentedSheet = .addItem(planID: planID, wcID: wcID)
                        }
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
                        SharedPlanPersonScreen(model: model(planID), userID: userID, features: features) { wcID in
                            navigationPath.append(.circle(planID: planID, wcID: wcID))
                        }
                    case let .removedPeople(planID):
                        SharedPlanRemovedPeopleScreen(model: model(planID), features: features)
                    case .archivedPlans:
                        SharedPlanArchivedPlansScreen(store: store)
                    }
                }
        }
        .sheet(item: $presentedSheet, onDismiss: completeQueuedSheetTransition) { sheet in
            switch sheet {
            case .create(let comiketNo):
                SharedPlanCreateSheet(
                    store: store,
                    comiketNo: comiketNo,
                    onCreated: selectPrimaryPlan,
                    onSignIn: onRequestSignIn.map { _ in requestSignInAfterDismissal }
                )
            case .join:
                SharedPlanJoinSheet(
                    onSubmitLink: receiveInvitationLink,
                    isRegularWidth: horizontalSizeClass == .regular
                )
            case let .addItem(planID, wcID):
                SharedPlanAddItemSheet(model: model(planID), wcID: wcID)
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
        .task(id: primaryPreferenceKey) {
            hasLoadedPrimaryPreference = false
            let storedPlanID = primaryPlanPreference.planID(
                userID: currentUserID,
                comiketNo: comiketNo
            )
            await store.load()
            primaryPlanID = storedPlanID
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
        }
        .onChange(of: store.isLoaded) {
            reconcilePrimaryPlan()
        }
        .task(id: activePlanSignature) {
            // The title menu says how many people each plan has.
            for plan in allActivePlans where store.membersByPlanID[plan.id] == nil {
                try? await store.refreshMembers(planID: plan.id)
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
        models.model(planID: planID, store: store, me: currentUserID, catalogDataSource: catalogDataSource)
    }

    private func planScreen(planID: String, isPushed: Bool = false) -> some View {
        SharedPlanPlanScreen(
            model: model(planID),
            navigation: SharedPlanPlanNavigation(
                openCircle: { navigationPath.append(.circle(planID: planID, wcID: $0)) },
                openPeople: { navigationPath.append(.people(planID)) },
                openYourWants: {
                    guard let currentUserID else { return }
                    navigationPath.append(.person(planID: planID, userID: currentUserID))
                },
                addItem: { presentedSheet = .addItem(planID: planID, wcID: $0) },
                addFromFavorites: { presentedSheet = .favorites(planID: planID) },
                rename: canRename(planID) ? { name in rename(planID, to: name) } : nil
            )
        ) {
            titleMenu(planID: planID, isPushed: isPushed)
        }
    }

    /// Only the owner renames, and only an active plan (design §5.11).
    private func canRename(_ planID: String) -> Bool {
        guard let plan = store.plans.first(where: { $0.id == planID }) else { return false }
        return plan.role == .owner && plan.lifecycle == .active && features.writesEnabled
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
        let plan = store.plans.first { $0.id == planID }
        let isActive = plan?.lifecycle == .active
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
                RenameButton()
            }
            if isActive {
                Button {
                    navigationPath.append(.people(planID))
                } label: {
                    Label {
                        Text("Invite People…", tableName: "SharedPlans", comment: "Title menu item")
                    } icon: {
                        Image(systemName: "person.badge.plus")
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
                        Text("Join with a Link…", tableName: "SharedPlans", comment: "Title menu item")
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
                .id(primaryPlan.id)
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
        primaryPlanID = planID
        primaryPlanPreference.setPlanID(
            planID,
            userID: currentUserID,
            comiketNo: comiketNo
        )
        navigationPath.removeAll()
        presentedSheet = nil
    }

    private func queueSheet(_ sheet: SharedPlansSheet) {
        queuedSheet = sheet
        presentedSheet = nil
    }

    /// Stores a pasted invitation in the shared inbox. The root view presents
    /// the confirmation sheet only after the join sheet has fully dismissed,
    /// because two sheets cannot animate at the same time.
    private func receiveInvitationLink(_ url: URL) -> Bool {
        guard invitationInbox.receive(url: url) else { return false }
        presentsInvitationAfterDismissal = true
        return true
    }

    private func requestSignInAfterDismissal() {
        requestsSignInAfterDismissal = true
        presentedSheet = nil
    }

    private func completeQueuedSheetTransition() {
        if requestsSignInAfterDismissal {
            requestsSignInAfterDismissal = false
            onRequestSignIn?()
            return
        }
        if presentsInvitationAfterDismissal {
            presentsInvitationAfterDismissal = false
            invitationInbox.requestPresentation()
            return
        }
        if let queuedSheet {
            self.queuedSheet = nil
            presentedSheet = queuedSheet
            return
        }
        if let queuedRoute {
            self.queuedRoute = nil
            switch queuedRoute {
            case .plan(let planID):
                navigationPath = planID == primaryPlanID ? [] : [queuedRoute]
            default:
                navigationPath = [queuedRoute]
            }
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

/// On iPad, a form sheet as tall as the join form, so a short form does not
/// leave an empty lower half. A `Form` is a scroll view and has no fitted
/// height, so the sheet uses the measured height as its only detent. On
/// iPhone the sheet keeps the medium and large detents.
private struct SharedPlanJoinSheetSizing: ViewModifier {
    let isRegularWidth: Bool
    let measuredHeight: CGFloat

    func body(content: Content) -> some View {
        if isRegularWidth {
            content
                .presentationSizing(.form)
                .presentationDetents(regularDetents)
        } else {
            content.presentationDetents([.medium, .large])
        }
    }

    /// Large until the first measurement arrives.
    private var regularDetents: Set<PresentationDetent> {
        measuredHeight > 0 ? [.height(measuredHeight)] : [.large]
    }
}

private struct SharedPlanJoinSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    /// Returns false when the link cannot be stored for confirmation.
    let onSubmitLink: (URL) -> Bool
    /// The size class of the presenting screen. Inside an iPad sheet the
    /// environment reports a compact width, so the presenter passes it.
    var isRegularWidth = false
    @State private var linkText = ""
    @State private var issue: LocalizedStringResource?
    @State private var showsSteps = false
    /// The height of the form rows plus the navigation bar, measured from
    /// the scroll geometry. The iPad form sheet uses it as its detent.
    @State private var measuredHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .headline) private var stepNumberSize = 28.0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "Invitation link",
                        text: Binding(
                            get: { linkText },
                            set: {
                                linkText = $0
                                issue = nil
                            }
                        ),
                        prompt: Text(verbatim: "https://cominavi.net/join/…")
                    )
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .onSubmit(submit)
                    .accessibilityIdentifier("shared-plan-join-link-field")

                    ClipboardPasteButton(accessibilityIdentifier: "shared-plan-join-paste") { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in
                            linkText = text
                            submit()
                        }
                    }
                } header: {
                    Text("Invitation link")
                } footer: {
                    if let issue {
                        Text(issue)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("shared-plan-join-issue")
                    } else {
                        Text("Paste the link that a plan member sent you. ComiNavi shows the plan before you join.")
                    }
                }

                Section {
                    DisclosureGroup("How invitations work", isExpanded: $showsSteps) {
                        guideStep(
                            number: 1,
                            title: "Get an invitation link",
                            detail: "Ask the plan owner to create and share an invitation from Plan information, then Add member."
                        )
                        guideStep(
                            number: 2,
                            title: "Open the link on this device",
                            detail: "Tap the link, or paste it on this screen. The invitation opens in ComiNavi so you can confirm the plan before joining."
                        )
                        guideStep(
                            number: 3,
                            title: "Confirm your account",
                            detail: "Sign in as the person who should join, then accept the invitation."
                        )
                    }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // Content plus the top inset for the navigation bar: the
                // height that shows every row. The bottom inset is left out,
                // because it grows with the keyboard.
                geometry.contentSize.height + geometry.contentInsets.top
            } action: { _, height in
                measuredHeight = height.rounded(.up)
            }
            .navigationTitle("Join a plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join", action: submit)
                        .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("shared-plan-join-submit")
                }
            }
        }
        .modifier(
            SharedPlanJoinSheetSizing(
                isRegularWidth: isRegularWidth,
                measuredHeight: measuredHeight
            )
        )
        .onAppear {
            // A regular-width sheet has room for the steps; open them.
            if isRegularWidth {
                showsSteps = true
            }
        }
        .accessibilityIdentifier("shared-plan-join-guide")
    }

    private func submit() {
        guard let url = SharedPlanInvitationLink.url(fromPastedText: linkText) else {
            issue = "This is not a ComiNavi invitation link. Check the link and try again."
            hapticFeedback?.play(.error)
            return
        }
        guard onSubmitLink(url) else {
            issue = "ComiNavi could not open this invitation. Try again."
            hapticFeedback?.play(.error)
            return
        }
        dismiss()
    }

    private func guideStep(
        number: Int,
        title: LocalizedStringKey,
        detail: LocalizedStringKey
    ) -> some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            Text(number, format: .number)
                .font(.rowTitle)
                .monospacedDigit()
                .foregroundStyle(Color.accentColor)
                .frame(width: stepNumberSize, height: stepNumberSize)
                .background(Color.accentColor.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text(title)
                    .font(.rowTitle)
                Text(detail)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Spacing.xSmall)
        .accessibilityElement(children: .combine)
    }
}

private struct SharedPlanCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    let store: SharedPlanStore
    let onCreated: (String) -> Void
    let onSignIn: (() -> Void)?
    @State private var name = ""
    @State private var isSaving = false
    @State private var issue: String?
    @State private var requiresSignIn = false
    let comiketNo: Int

    init(
        store: SharedPlanStore,
        comiketNo: Int,
        onCreated: @escaping (String) -> Void = { _ in },
        onSignIn: (() -> Void)? = nil
    ) {
        self.store = store
        self.comiketNo = comiketNo
        self.onCreated = onCreated
        self.onSignIn = onSignIn
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Plan") {
                    TextField("Plan name", text: $name)
                        .textInputAutocapitalization(.never)
                    LabeledContent("Comiket", value: "C\(comiketNo)")
                }
                if requiresSignIn {
                    Section {
                        Label {
                            Text("Sign in to ComiNavi to create a plan.")
                        } icon: {
                            LucideIcon("circle-user")
                        }
                        if let onSignIn {
                            Button("Sign in", action: onSignIn)
                                .accessibilityIdentifier("shared-plan-create-sign-in")
                        }
                    }
                } else if let issue {
                    Section {
                        Text(issue)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Create Shared Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
        .presentationDetents([.medium])
    }

    private func create() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do {
                let plan = try await store.createPlan(name: name, comiketNo: comiketNo)
                onCreated(plan.id)
                hapticFeedback?.play(.completion)
                dismiss()
            } catch {
                issue = error.localizedDescription
                requiresSignIn = (error as? SharedPlanError) == .profileRequired
                if store.pendingRESTWrites.contains(where: {
                    $0.kind == .create && $0.name == name && $0.comiketNo == comiketNo
                }) {
                    hapticFeedback?.play(.completion)
                    dismiss()
                } else {
                    hapticFeedback?.play(.error)
                }
            }
            isSaving = false
        }
    }
}
