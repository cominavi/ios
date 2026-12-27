import AuthenticationServices
import SwiftUI

/// The Profile tab: the account row, then notifications, favorites, Comiket
/// tools (cards for the four tools of the day), general settings and
/// support as system rows.
struct ProfileRootScreen: View {
    let catalogLibrary: CatalogLibrary
    let sharedLocationInbox: SharedLocationInbox
    /// Leaves Profile for the Shared Plans tab, where plan activity opens.
    let onOpenSharedPlans: () -> Void
    @State private var profileStore = AppData.profileStore
    @State private var userState = AppData.userState
    @State private var attention = ProfileAttention.shared
    @State private var notifications = NotificationSettingsModel.shared
    @State private var checklist: ComiketChecklistStore?
    @State private var storageBytes: Int64?
    @State private var presentedSheet: Sheet?
    /// The tool card the person opened. The cards are buttons, not
    /// `NavigationLink`s: a link in a list row draws the list's own chevron
    /// beside the card.
    @State private var openTool: ProfileTool?
    @StateObject private var circlemsLinkViewModel = SignInViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The account and the plan notifications load once per account, not
    /// each time a pushed page closes; pull to refresh and returning to
    /// the app load them again.
    @State private var accountLoadedFor: String?
    @State private var notificationsLoadedFor: String?
    @AppStorage(SharedLocationClipboardImporter.enabledDefaultsKey)
    private var checksClipboard = false
    @State private var showsTestBuildSection = TestBuildTools.isAvailable

    private let colorLabels = AppData.favoriteColorLabelStore

    /// What the catalog's Favorites rows load from; they load again when it
    /// changes. The catalog object counts: one opened before the account
    /// was verified keeps favorites in memory and is replaced afterwards.
    private struct CatalogLoadKey: Equatable {
        let catalog: ObjectIdentifier?
        let eventNumber: Int?
        let profileID: String?
        let isSignedIn: Bool
    }

    private var catalogLoadKey: CatalogLoadKey {
        CatalogLoadKey(
            catalog: dataSource.map(ObjectIdentifier.init),
            eventNumber: eventNumber,
            profileID: profileStore.profile?.id,
            isSignedIn: isSignedIn
        )
    }

    private enum Sheet: String, Identifiable {
        case signIn
        case issueReport
        var id: String { rawValue }
    }

    init(
        catalogLibrary: CatalogLibrary = AppData.catalogLibrary,
        sharedLocationInbox: SharedLocationInbox = AppData.sharedLocationInbox,
        onOpenSharedPlans: @escaping () -> Void = {}
    ) {
        self.catalogLibrary = catalogLibrary
        self.sharedLocationInbox = sharedLocationInbox
        self.onOpenSharedPlans = onOpenSharedPlans
    }

    /// The signed-in person's plan store; it changes when the account does.
    private var sharedPlans: SharedPlanStore { AppData.sharedPlanStore }

    private var isSignedIn: Bool {
        profileStore.profile != nil || userState.user != nil
    }

    private var dataSource: CirclemsDataSource? {
        guard let dataSource = catalogLibrary.dataSource, dataSource.readiness == .ready else { return nil }
        return dataSource
    }

    private var eventNumber: Int? { dataSource?.loadedComiketNumber }
    private var eventName: String? { eventNumber.map { "C\($0)" } }

    private var edition: ComiketToolboxEdition? {
        ComiketToolboxEdition.current(forEventNumber: ComiketToolboxEdition.eventNumber(forCatalog: eventNumber))
    }

    /// The edition's notices: the event layer's when it carries any.
    private func notices(of edition: ComiketToolboxEdition) -> [ComiketToolboxNotice] {
        edition.resolvedNotices(layer: EventLayerStore.shared.layer(comiketNo: edition.eventNumber))
    }

    /// The open catalog's Comiket is over.
    private var hasEventEnded: Bool {
        ComiketToolboxEdition.hasEnded(days: dataSource?.comiket?.days.map(\.date) ?? [])
    }

    private var attentionItems: [AttentionItem] {
        attention.items(profileStore: profileStore, notifications: notifications, sharedPlans: sharedPlans)
    }

    var body: some View {
        List {
            Section {
                ProfileAccountRow(
                    profileStore: profileStore,
                    isSignedIn: isSignedIn,
                    catalogLibrary: catalogLibrary,
                    onSignIn: { presentedSheet = .signIn }
                )
            }
            if isSignedIn, !attentionItems.isEmpty {
                Section {
                    NavigationLink {
                        NeedsAttentionScreen(
                            profileStore: profileStore,
                            catalogLibrary: catalogLibrary,
                            onSignIn: { presentedSheet = .signIn }
                        ).trackPage(.attention)
                    } label: {
                        ProfileRowLabel(
                            Text("\(attentionItems.count) Things Need Your Attention", tableName: "Profile"),
                            systemImage: "exclamationmark.triangle.fill",
                            glyphColor: .orange
                        )
                    }
                    .accessibilityIdentifier("profile-attention")
                }
            }
            notificationsSection
            favoritesSection
            toolsSection
            generalSection
            Section {
                NavigationLink {
                    StorageScreen(catalogLibrary: catalogLibrary).trackPage(.storage)
                } label: {
                    LabeledContent {
                        if let storageBytes {
                            Text(storageBytes.formatted(.byteCount(style: .file, spellsOutZero: false))).monospacedDigit()
                        }
                    } label: {
                        ProfileRowLabel(Text("Storage", tableName: "Profile"), systemImage: "internaldrive")
                    }
                }
                .accessibilityIdentifier("profile-storage")
            }
            if showsTestBuildSection, TestBuildSection.isUseful(catalogComiket: eventNumber) {
                TestBuildSection()
            }
            supportSection
        }
        .listStyle(.insetGrouped)
        .readableFormWidth(alignment: .titleLeading)
        .navigationTitle("Profile")
        .readableColumnTitleDisplayMode()
        .refreshable {
            await refresh()
            await loadPlanNotifications()
        }
        .task {
            // Every time the root shows: the app keeps writing (the catalog,
            // its images), and a value read once at launch was a fraction
            // of the Storage page's (cominavi/cominavi#110).
            await loadStorage()
            let account = profileStore.profile?.id ?? ""
            guard accountLoadedFor != account else { return }
            accountLoadedFor = account
            await refreshAccount()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, accountLoadedFor != nil else { return }
            Task {
                await refresh()
                await loadPlanNotifications()
            }
        }
        // The account often arrives after the page appears, at launch or
        // after signing in, so these run again when it does.
        .task(id: verifiedProfileID) {
            guard let verifiedProfileID, notificationsLoadedFor != verifiedProfileID else { return }
            notificationsLoadedFor = verifiedProfileID
            await loadPlanNotifications()
        }
        .task(id: catalogLoadKey) {
            checklist = eventNumber.map { ComiketChecklistStore(eventNumber: $0) }
            // The Toolbox rows read the event layer; the map may not have
            // loaded it yet.
            if let edition { EventLayerStore.shared.load(comiketNo: edition.eventNumber) }
            await attention.refresh(dataSource: dataSource)
            if let dataSource, isSignedIn {
                let search = XCircleSearch.shared(for: dataSource)
                if !search.isLoaded { await search.load() }
            }
        }
        .task {
            await resumeCirclemsLink()
        }
        .task {
            showsTestBuildSection = await TestBuildSection.isShown()
        }
        .navigationDestination(item: $openTool) { tool in
            toolScreen(tool)
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .signIn:
                SignInSheet().trackPage(.signIn, .sheet)
            case .issueReport:
                IssueReportScreen().trackPage(.feedback, .sheet)
            }
        }
        .onChange(of: verifiedProfileID) { _, newValue in
            guard newValue != nil, presentedSheet == .signIn else { return }
            finishSignIn()
        }
    }

    // MARK: Sections

    private var notificationsSection: some View {
        Section {
            NavigationLink {
                NotificationInboxScreen(store: sharedPlans, dataSource: dataSource) { planID, eventID in
                    // The row's own plan and event, as a tapped push opens
                    // them (Shared Plans design §4.2).
                    onOpenSharedPlans()
                    Telemetry.shared.record(.push, .opened, source: .inbox)
                    AppData.sharedPlanRouter.open(.event(planID: planID, eventID: eventID, source: .inbox))
                }
                .trackPage(.inbox)
            } label: {
                // The unread count is the row's value, before the chevron, as
                // in Mail's mailbox list.
                LabeledContent {
                    if isSignedIn, unreadInboxCount > 0 {
                        Text(unreadInboxCount, format: .number)
                            .monospacedDigit()
                            .accessibilityLabel(Text("\(unreadInboxCount) unread notifications"))
                    }
                } label: {
                    ProfileRowLabel(Text("Inbox", tableName: "Profile"), systemImage: "tray")
                }
            }
            .disabled(!isSignedIn)
            .accessibilityIdentifier("profile-inbox")

            NavigationLink {
                NotificationSettingsScreen(profileStore: profileStore, catalogLibrary: catalogLibrary).trackPage(.notifications)
            } label: {
                LabeledContent {
                    // The last answer this iPhone saw is there from the first
                    // frame; before the very first answer the value keeps its
                    // place unseen, so the row never changes shape.
                    Text(notifications.isOn ? "On" : "Off", tableName: "Profile")
                        .opacity(notifications.authorization == nil ? 0 : 1)
                        .accessibilityHidden(notifications.authorization == nil)
                } label: {
                    ProfileRowLabel(Text("Notification Settings", tableName: "Profile"), systemImage: "bell")
                }
            }
            .accessibilityIdentifier("profile-notification-settings")
        } header: {
            Text("Notifications", tableName: "Profile")
        } footer: {
            if !isSignedIn {
                Text("Sign in to get plan updates.", tableName: "Profile")
            }
        }
    }

    private var unreadInboxCount: Int {
        SharedPlanNotificationDisplayItem.collapsing(sharedPlans.notifications)
            .filter { item in
                item.notifications.contains {
                    $0.readAt == nil && !sharedPlans.pendingNotificationReadIDs.contains($0.id)
                }
            }
            .count
    }

    private var isCirclemsLinked: Bool {
        profileStore.profile?.identities.contains { $0.provider == "circlems" } == true
    }

    /// The two Favorites rows are peers with the same shape: a title and a
    /// status line under it. A status as a trailing value did not fit beside
    /// "Find Circles from X" and stacked that row alone.
    ///
    /// Signed in, the status line is there from the first frame, blank until
    /// its value is known (the catalog opens and the stored search is read
    /// after the root appears). The row then keeps its height and its views
    /// while it loads: a row prefetched off screen that gained its status
    /// line later dropped out of the accessibility tree at accessibility
    /// sizes, although it was drawn.
    private func favoritesStatus(_ value: String?) -> Text? {
        guard isSignedIn else { return nil }
        return Text(verbatim: value ?? " ")
    }

    private var favoritesSection: some View {
        Section {
            NavigationLink {
                CirclemsLinkScreen(profileStore: profileStore, catalogLibrary: catalogLibrary).trackPage(.linked)
            } label: {
                ProfileRowLabel(
                    Text("Copy Favorites to Circle.ms", tableName: "Profile"),
                    systemImage: "arrow.triangle.2.circlepath",
                    subtitle: favoritesStatus(circlemsStatusText)
                )
            }
            .disabled(!isSignedIn || dataSource == nil)
            .accessibilityIdentifier("profile-circlems")

            NavigationLink {
                if let dataSource {
                    FindCirclesFromXScreen(dataSource: dataSource).trackPage(.following)
                }
            } label: {
                ProfileRowLabel(
                    Text("Find Circles from X", tableName: "Profile"),
                    systemImage: "person.2",
                    subtitle: favoritesStatus(xSearchValue)?.monospacedDigit()
                )
            }
            .disabled(!isSignedIn || dataSource == nil)
            .accessibilityIdentifier("profile-find-circles-from-x")
        } header: {
            // The event goes under the title when the line is too short,
            // so no line starts or ends with the separator.
            ProfileSeparatedText(parts: [String(localized: "Favorites", table: "Profile"), eventName ?? ""])
        } footer: {
            if !isSignedIn {
                Text(
                    "Sign in to copy favorites to Circle.ms and find circles from X.",
                    tableName: "Profile"
                )
            } else if dataSource == nil {
                Text("Open a Comiket catalog first.", tableName: "Profile")
            }
        }
    }

    private var circlemsStatusText: String? {
        guard dataSource != nil, let userID = profileStore.profile?.id else { return nil }
        switch CirclemsCopyStore.shared(for: userID).status(isLinked: isCirclemsLinked) {
        case .notLinked: return String(localized: "Not linked", table: "Profile")
        case .needsSignIn: return String(localized: "Needs sign-in again", table: "Profile")
        case .on: return String(localized: "On", table: "Profile")
        case .off: return String(localized: "Off", table: "Profile")
        }
    }

    private var xSearchValue: String? {
        guard let eventNumber, let search = XCircleSearch.existing(eventNumber: eventNumber) else { return nil }
        if search.isSearching {
            let count = search.progress.accountsChecked.formatted()
            return String(localized: "Searching… \(count)", table: "Profile")
        }
        guard search.isLoaded else { return nil }
        guard let state = search.state else {
            return String(localized: "Not searched yet", table: "Profile")
        }
        // The day as the X page writes it, without the time. At
        // accessibility sizes the parts take a line each, as the root's
        // rows stack there, so no line ends in the separator.
        let parts = [
            String(localized: "\(search.matches.count) found", table: "Profile"),
            ProfileFormatting.relativeDay(state.importedAt),
        ]
        return dynamicTypeSize.isAccessibilitySize
            ? parts.joined(separator: "\n")
            : ProfileFormatting.joined(parts)
    }

    @ViewBuilder
    private func toolScreen(_ tool: ProfileTool) -> some View {
        switch tool {
        case .checklist:
            if let checklist {
                ComiketChecklistScreen(store: checklist).trackPage(.checklist)
            }
        case .gettingThere:
            ComiketGettingThereScreen().trackPage(.directions)
        case .officialLinks:
            ComiketOfficialLinksScreen(edition: edition).trackPage(.links)
        case .printableMap:
            if let dataSource {
                FavoriteMapPDFScreen(dataSource: dataSource, colorLabelStore: colorLabels).trackPage(.pdf)
            }
        }
    }

    @ViewBuilder
    private var toolsSection: some View {
        Section {
            // The four tools people open on the day are cards that show
            // their state, not settings rows (owner feedback 2026-12-18,
            // W8.6: Profile need not be a stock Settings list).
            ProfileToolCardGrid {
                if let checklist {
                    Button {
                        openTool = .checklist
                    } label: {
                        ProfileToolCard(
                            title: Text("Day-of Checklist", tableName: "Profile"),
                            systemImage: "checklist",
                            status: Text("\(checklist.completedCount) of \(checklist.totalCount)", tableName: "Profile"),
                            progress: checklist.totalCount > 0
                                ? Double(checklist.completedCount) / Double(checklist.totalCount)
                                : nil
                        )
                    }
                    .accessibilityIdentifier("profile-checklist")
                }
                Button {
                    openTool = .gettingThere
                } label: {
                    ProfileToolCard(
                        title: Text("Getting to Big Sight", tableName: "Profile"),
                        systemImage: "tram",
                        status: Text("Directions and address", tableName: "Profile")
                    )
                }
                .accessibilityIdentifier("profile-getting-there")
                Button {
                    openTool = .officialLinks
                } label: {
                    ProfileToolCard(
                        title: Text("Official Links", tableName: "Profile"),
                        systemImage: "safari",
                        status: Text("Official sites and X", tableName: "Profile")
                    )
                }
                .accessibilityIdentifier("profile-official-links")
                Button {
                    openTool = .printableMap
                } label: {
                    ProfileToolCard(
                        title: Text("Printable Map", tableName: "Profile"),
                        systemImage: "printer",
                        status: Text("Your favorites as a PDF", tableName: "Profile")
                    )
                }
                .disabled(dataSource == nil)
                .accessibilityIdentifier("profile-favorite-map")
            }
        } header: {
            ProfileSeparatedText(parts: [String(localized: "Comiket Tools", table: "Profile"), eventName ?? ""])
        }
        // Notices, Tickets and Entry and Color Labels stay rows, in a card of
        // their own under the tool cards: a row under a clear grid row lost
        // its top corners.
        Section {
            let shownNotices = edition.map { notices(of: $0) } ?? []
            if let edition, !shownNotices.isEmpty {
                NavigationLink {
                    ComiketNoticesScreen(edition: edition)
                } label: {
                    // A count is the row's value, as the Inbox's is.
                    LabeledContent {
                        Text(shownNotices.count, format: .number).monospacedDigit()
                    } label: {
                        ProfileRowLabel(Text("Notices", tableName: "Profile"), systemImage: "megaphone")
                    }
                }
                .accessibilityIdentifier("profile-notices")
            } else if !hasEventEnded {
                // No notices yet: the row stays in its place and says when
                // they come, with nothing to open. For a Comiket that is
                // over, none will come, so there is no row.
                ProfileRowLabel(
                    Text("Notices", tableName: "Profile"),
                    systemImage: "megaphone",
                    subtitle: Text(
                        "Notices for \(eventName ?? "Comiket") appear here when they're published.",
                        tableName: "Profile"
                    )
                )
                .accessibilityElement(children: .combine)
            }
            if let edition, !edition.tickets.isEmpty {
                NavigationLink {
                    ComiketTicketsScreen(edition: edition)
                } label: {
                    ProfileRowLabel(Text("Tickets and Entry", tableName: "Profile"), systemImage: "ticket")
                }
                .accessibilityIdentifier("profile-tickets")
            }
            NavigationLink {
                FavoriteColorLabelsScreen(store: colorLabels).trackPage(.favorites)
            } label: {
                ProfileRowLabel(Text("Color Labels", tableName: "Profile"), systemImage: "tag")
            }
            .accessibilityIdentifier("profile-favorite-color-labels")
        }
    }

    private var generalSection: some View {
        Section {
            Toggle(isOn: $checksClipboard) {
                ProfileRowLabel(
                    Text("Check Clipboard for Links", tableName: "Profile"),
                    systemImage: "doc.on.clipboard"
                )
            }
            .accessibilityIdentifier("profile-auto-read-shared-location")
            pasteRow
        } header: {
            Text("General", tableName: "Profile")
        } footer: {
            Text("Opens location links that friends send you.", tableName: "Profile")
        }
    }

    /// "Open a Copied Link" with the Paste capsule beside it, or under the
    /// title from xxxLarge text, where the two no longer fit on one line.
    /// The layout follows the text size, not the measured fit, so it is
    /// known before the capsule is placed.
    private var pasteRow: some View {
        let isStacked = dynamicTypeSize >= .xxxLarge
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .listRowSeparatorLeading, spacing: Spacing.xSmall))
            : AnyLayout(HStackLayout(spacing: Spacing.small))
        return layout {
            ProfileRowLabel(Text("Open a Copied Link", tableName: "Profile"), systemImage: "link")
                .frame(maxWidth: isStacked ? nil : .infinity, alignment: .leading)
            ClipboardPasteButton(
                accessibilityIdentifier: "profile-paste-shared-location",
                style: .rowAccessory
            ) { values in
                guard let value = values.first else { return }
                sharedLocationInbox.receiveClipboardText(value)
            }
            // Beside the title, the 44 pt hit area overlaps the row's own
            // padding, so the row is as tall as the switch row above it
            // (52 pt on iOS 26) instead of 74 pt. Under the title it would
            // draw the capsule over the text, so it keeps its height there.
            .padding(.vertical, isStacked ? 0 : -Self.pasteRowOverlap)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }

    private var supportSection: some View {
        Section {
            Button {
                presentedSheet = .issueReport
            } label: {
                ProfileRowLabel(
                    Text("Report a Problem", tableName: "Profile"),
                    systemImage: "exclamationmark.bubble"
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("profile-report-issue")
            Link(destination: CominaviServiceOrigin.production.appendingPathComponent("privacy")) {
                // The arrow stays at the trailing edge, where the other
                // rows have their chevron, at every size.
                HStack(spacing: Spacing.small) {
                    ProfileRowLabel(Text("Privacy Policy", tableName: "Profile"), systemImage: "hand.raised")
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isLink)
            .accessibilityIdentifier("profile-privacy-policy")
            NavigationLink {
                LicensesScreen()
            } label: {
                ProfileRowLabel(Text("Licenses", tableName: "Profile"), systemImage: "doc.text")
            }
            .accessibilityIdentifier("profile-licenses")
        } header: {
            Text("Support", tableName: "Profile")
        } footer: {
            Text(verbatim: Self.versionText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.large)
        }
    }

    /// How far the paste control's 44 pt hit area reaches into the row's
    /// vertical padding on each side.
    private static let pasteRowOverlap: CGFloat = 11

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "ComiNavi \(version) (\(build))"
    }

    // MARK: Actions

    private var verifiedProfileID: String? {
        guard profileStore.isIdentityVerified else { return nil }
        return profileStore.profile?.id
    }

    private func refresh() async {
        await refreshAccount()
        await loadStorage()
        await attention.refresh(dataSource: dataSource)
    }

    /// The service's copy of the account and the system's notification
    /// permission.
    private func refreshAccount() async {
        await notifications.refresh()
        if isSignedIn {
            await profileStore.load()
        }
    }

    /// Walks the app's files off the main actor, each time the page shows
    /// (after Storage closes too), on return to the app and on pull to
    /// refresh.
    private func loadStorage() async {
        let storage = StorageModel()
        await storage.load()
        storageBytes = storage.totalBytes
    }

    /// Plan notifications, for the Inbox count.
    private func loadPlanNotifications() async {
        guard profileStore.isIdentityVerified else { return }
        let store = sharedPlans
        await store.load()
        try? await store.refreshNotifications(limit: 50)
    }

    /// Sign-in from Profile keeps the current catalog open until the account
    /// is verified, so cancelling leaves the demo catalog where it was.
    private func finishSignIn() {
        presentedSheet = nil
        if catalogLibrary.mode == .demo {
            withAnimation {
                catalogLibrary.selectMode(.cominavi)
            }
        }
        Task { await profileStore.load() }
    }

    /// Finishes a Circle.ms link that the system browser handed back while
    /// the app was in the background.
    private func resumeCirclemsLink() async {
        guard let flow = try? AppData.pendingCirclemsAuthorizationFlow(),
              flow.purpose == .link,
              flow.isReadyToComplete,
              let userID = profileStore.profile?.id,
              profileStore.isIdentityVerified
        else { return }
        do {
            _ = try await circlemsLinkViewModel.linkCirclems(publicUserID: userID)
            await profileStore.load()
        } catch {
            let value = error as NSError
            if value.code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                // The title says what failed; a reason shows only in the
                // app's own words.
                AppToast.showError(
                    String(localized: "Circle.ms wasn't linked", table: "Profile"),
                    subtitle: ProfileFailure.detail(for: error)
                )
            }
        }
    }
}

/// The account row, like the Apple Account row in Settings.
private struct ProfileAccountRow: View {
    let profileStore: CominaviProfileStore
    let isSignedIn: Bool
    let catalogLibrary: CatalogLibrary
    let onSignIn: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 60 pt, or 44 pt at accessibility sizes, so the name and the line
    /// under it keep most of the row.
    private var avatarSize: CGFloat { dynamicTypeSize.isAccessibilitySize ? 44 : 60 }

    var body: some View {
        if !isSignedIn {
            Button(action: onSignIn) {
                HStack(spacing: Spacing.iconToText) {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .foregroundStyle(.secondary)
                        .frame(width: avatarSize, height: avatarSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sign In", tableName: "Profile")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("Share plans with friends and sync favorites", tableName: "Profile")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, Spacing.xxSmall)
                // The whole row answers, not only the avatar and the text:
                // on iPad a short Chinese subtitle left the row's middle
                // dead (cominavi/cominavi#110 PA25).
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-sign-in")
        } else if profileStore.requiresReauthentication {
            Button(action: onSignIn) { content }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile-account")
        } else {
            NavigationLink {
                ProfileAccountScreen(profileStore: profileStore, catalogLibrary: catalogLibrary).trackPage(.account)
            } label: {
                content
            }
            .accessibilityIdentifier("profile-account")
        }
    }

    private var isFirstLoad: Bool { profileStore.profile == nil }

    private var content: some View {
        HStack(spacing: Spacing.iconToText) {
            // The name says whose row it is; "Profile picture" before it
            // was noise.
            ProfileAvatar(profileStore: profileStore, size: avatarSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // At accessibility sizes a name of two words does not fit
                // on one line (cominavi/cominavi#110 PA16).
                Text(profileStore.displayName ?? AppData.userState.user?.nickname ?? "Placeholder Name")
                    .font(.title3.weight(.semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.xxSmall)
        .redacted(reason: isFirstLoad ? .placeholder : [])
        // As wide as the row, so Sign In Again answers anywhere in it
        // (cominavi/cominavi#110 PA25).
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private var subtitle: String {
        ProfileAccountRowSubtitle(
            requiresReauthentication: profileStore.requiresReauthentication,
            hasPendingChanges: profileStore.hasPendingChanges,
            isWaitingForConnection: profileStore.isWaitingForConnection
        ).text
    }
}

/// The account row's second line. Signing in again comes first: a change
/// that waits for a session never goes out when the connection returns.
enum ProfileAccountRowSubtitle: Equatable {
    case signInToSend
    case signInToEdit
    case waitingForConnection
    case summary

    init(requiresReauthentication: Bool, hasPendingChanges: Bool, isWaitingForConnection: Bool) {
        if requiresReauthentication {
            self = hasPendingChanges ? .signInToSend : .signInToEdit
        } else if hasPendingChanges, isWaitingForConnection {
            self = .waitingForConnection
        } else {
            self = .summary
        }
    }

    var text: String {
        switch self {
        case .signInToSend: String(localized: "Sign in again to send your changes", table: "Profile")
        case .signInToEdit: String(localized: "Sign in again to make changes", table: "Profile")
        case .waitingForConnection: String(localized: "Will update when you're online", table: "Profile")
        case .summary: String(localized: "Name, photo and sign-in", table: "Profile")
        }
    }
}

/// A Profile root row: an icon on a rounded plate, then the title and an
/// optional status line under it.
struct ProfileRowLabel: View {
    let title: Text
    let systemImage: String
    var glyphColor: Color = .primary
    var subtitle: Text?
    @ScaledMetric(relativeTo: .body) private var plateSize: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: Text, systemImage: String, glyphColor: Color = .primary, subtitle: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.glyphColor = glyphColor
        self.subtitle = subtitle
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // The plate takes its own line, as in Settings, and the text
            // under it runs the full width and is never cut. A Label wrapped
            // the text under its icon and kept the subtitle to two lines.
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                plate
                    .accessibilityHidden(true)
                title
                subtitle?
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            // One element, as the Label of the smaller sizes is.
            .accessibilityElement(children: .combine)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        } else {
            Label {
                if let subtitle {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        title
                        subtitle
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else {
                    title
                }
            } icon: {
                plate
            }
        }
    }

    private var plate: some View {
        let size = min(plateSize, 40)
        // The glyph fits a box of 58 % of the plate, so a wide symbol (tray,
        // person.2) keeps the same even inset as a tall one (bell). A font
        // size alone let wide symbols run almost edge to edge (owner
        // feedback 2026-12-18, W8.7).
        let glyph = (size * Self.glyphShare).rounded()
        return Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .foregroundStyle(glyphColor)
            .frame(width: glyph, height: glyph)
            .frame(width: size, height: size)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: .rect(cornerRadius: size / 4, style: .continuous)
            )
    }

    static let glyphShare: CGFloat = 0.58
}

/// A tool card on the Profile root and the page it opens.
enum ProfileTool: Hashable {
    case checklist
    case gettingThere
    case officialLinks
    case printableMap
}
