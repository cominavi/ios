//
//  ContentView.swift
//  ComiNavi
//
//  Created by Galvin Gao on 9/12/24.
//

import SwiftUI

/// The app's tabs. The raw values are persisted in scene storage, so keep
/// them stable across releases.
enum AppTab: String, Hashable, Sendable {
    case map
    case explore
    case plans
    case profile
}

/// The one app shell. Every tab exists in every catalog state: Map and
/// Explore show the catalog loading surface until a catalog is ready, while
/// Shared Plans and Profile stay usable during discovery and downloads.
struct ContentView: View {
    @State private var catalogLibrary: CatalogLibrary
    @State private var sharedLocationInbox: SharedLocationInbox
    /// The tab when no parent owns it, as in previews and UI test hosts.
    /// EntryView owns the app's tab under the "ContentView.selectedTab" key,
    /// so this one uses another key.
    @SceneStorage("ContentView.standaloneSelectedTab") private var standaloneSelection: AppTab = .map
    @State private var selectedDay = 1
    @State private var showsCatalogSettings = false
    @State private var exploreColumnWidth: CGFloat?
    @State private var sharedLocationRouting = SharedLocationRouting()
    @State private var foregroundReturn = ForegroundReturn()
    @State private var todaysDayGate = TodaysDayGate()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    private let externalSelection: Binding<AppTab>?
    private let catalogResetAction: CatalogResetAction?

    /// Pass `selection` when a parent needs to change the tab, for example
    /// to open Profile for sign-in from a sheet that it presents.
    @MainActor
    init(
        catalogLibrary: CatalogLibrary = AppData.catalogLibrary,
        sharedLocationInbox: SharedLocationInbox = AppData.sharedLocationInbox,
        selection: Binding<AppTab>? = nil,
        catalogResetAction: CatalogResetAction? = nil
    ) {
        _catalogLibrary = State(initialValue: catalogLibrary)
        _sharedLocationInbox = State(initialValue: sharedLocationInbox)
        externalSelection = selection
        self.catalogResetAction = catalogResetAction
    }

    private var selection: Binding<AppTab> {
        externalSelection ?? $standaloneSelection
    }

    var body: some View {
        TabView(selection: selection) {
            Tab(
                "Map",
                image: LucideIcon.assetName(for: "map"),
                value: AppTab.map
            ) {
                catalogTab { circle in
                    MapView(
                        dataSource: circle,
                        selectedDay: $selectedDay,
                        eventDaySelector: eventDayBanner(for: circle),
                        sharedLocationInbox: sharedLocationInbox,
                        todaysDayGate: todaysDayGate
                    )
                }
                .environment(\.pageTab, .map)
            }

            Tab(
                "Explore",
                image: LucideIcon.assetName(for: "binoculars"),
                value: AppTab.explore
            ) {
                catalogTab { circle in
                    ExploreView(
                        dataSource: circle,
                        selectedDay: $selectedDay,
                        todaysDayGate: todaysDayGate
                    ) {
                        CatalogEventDayToolbarButton(
                            event: catalogLibrary.selectedEvent,
                            days: circle.comiket.days,
                            selectedDay: selectedDay,
                            isDemo: catalogLibrary.mode == .demo && !ScenarioLaunch.isActive,
                            columnWidth: exploreColumnWidth
                        ) {
                            showsCatalogSettings = true
                        }
                    }
                    // The toolbar capsule fits its content to this width;
                    // on iPad it excludes the sidebar.
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        exploreColumnWidth = width
                    }
                }
                .environment(\.pageTab, .explore)
            }

            Tab(
                "Shared Plans",
                image: LucideIcon.assetName(for: "list-checks"),
                value: AppTab.plans
            ) {
                SharedPlansScreen(
                    store: AppData.sharedPlanStore,
                    comiketNo: readyDataSource?.comiket.number,
                    currentUserID: AppData.profileStore.profile?.id,
                    onRequestSignIn: { selection.wrappedValue = .profile }
                )
                .environment(\.pageTab, .plans)
            }

            Tab(value: AppTab.profile) {
                NavigationStack {
                    ProfileRootScreen(
                        catalogLibrary: catalogLibrary,
                        sharedLocationInbox: sharedLocationInbox,
                        onOpenSharedPlans: { selection.wrappedValue = .plans }
                    )
                }
                .environment(\.pageTab, .profile)
            } label: {
                ProfileTabLabel(profileStore: AppData.profileStore)
            }
            .badge(profileAttentionCount)
        }
        // iPad shows a sidebar the user can collapse into the tab bar instead
        // of a text-only floating bar over the map; iPhone keeps the tab bar.
        .tabViewStyle(.sidebarAdaptable)
        .modifier(SharedPlanNextCircleAccessory(
            store: AppData.sharedPlanStore,
            comiket: readyDataSource?.comiket,
            userID: AppData.profileStore.profile?.id
        ))
        .accessibilityIdentifier("app-shell")
        .modifier(SharedPlanEventDaySyncHold(
            store: AppData.sharedPlanStore,
            comiket: readyDataSource?.comiket,
            userID: AppData.profileStore.profile?.id
        ))
        .task {
            if catalogLibrary.phase == .idle {
                catalogLibrary.start()
            }
            CirclemsAutoCopy.shared.start(catalogLibrary: catalogLibrary)
        }
        // "Copy Automatically" also catches up when the app opens, a catalog
        // opens or the account is verified, not only when Profile is open.
        .onChange(of: scenePhase) { previous, phase in
            let isReturn = foregroundReturn.isReturn(from: previous, to: phase)
            if phase == .active {
                CirclemsAutoCopy.shared.copyIfDue()
                refreshEventLayer()
                ComiketReminderRefresher.shared.refreshLayerIfDue()
                storeFavoriteItemLists()
                catalogLibrary.refreshEventsIfStale()
                // Only a return to the app shows today's day. A moment under
                // Control Centre or a system alert after midnight must not
                // change the day that the person is looking at.
                if isReturn {
                    todaysDayGate.returnToApp(isDue: isTodaysDayDue)
                    if let readyDataSource {
                        Task { await readyDataSource.refreshFeedOnReturn() }
                    }
                }
            }
        }
        .onChange(of: todaysDayGate.openings) { selectTodaysDay() }
        .onChange(of: selection.wrappedValue, initial: true) { _, tab in
            todaysDayGate.show(tab)
        }
        .onChange(of: showsCatalogSettings) { _, shows in
            todaysDayGate.setShowsDaySheet(shows)
        }
        .onChange(of: AppData.profileStore.isIdentityVerified) { _, verified in
            if verified { CirclemsAutoCopy.shared.copyIfDue() }
        }
        .onChange(of: itemListPlanCircleIDs) {
            storeFavoriteItemLists()
        }
        .onChange(of: catalogLibrary.errorMessage) { _, message in
            guard let message, readyDataSource != nil else { return }
            AppToast.showError(
                String(localized: "Catalog switch failed"),
                subtitle: message
            )
            catalogLibrary.dismissError()
        }
        .onChange(of: readyDataSourceID, initial: true) {
            refreshEventLayer()
            storeFavoriteItemLists()
            restoreRememberedDay()
            handlePendingSharedLocation()
            CirclemsAutoCopy.shared.copyIfDue()
        }
        .onChange(of: [readyDataSource?.comiket.number ?? 0, selectedDay, catalogLibrary.mode == .demo ? 1 : 0], initial: true) {
            Telemetry.shared.setCatalog(readyDataSource?.comiket.number, demo: catalogLibrary.mode == .demo, day: selectedDay)
        }
        .onChange(of: selectedDay) { _, day in
            guard let circle = readyDataSource else { return }
            #if DEBUG
                // A day that a launch flag sets is not remembered.
                guard MapUITestingHooks.shouldRemember(day: day) else { return }
            #endif
            // The choice also uses up today's day, which can be due in an
            // app that stayed open, so the next return keeps the choice.
            catalogLibrary.keepDayToday(
                day,
                forEventNumber: circle.comiket.number,
                days: circle.comiket.days
            )
        }
        .onChange(of: sharedLocationInbox.pending?.id, initial: true) {
            handlePendingSharedLocation()
        }
        .onChange(of: catalogLibrary.isEventListSettled) { _, isSettled in
            if isSettled { handlePendingSharedLocation(trigger: .eventListSettled) }
        }
        .sheet(isPresented: $showsCatalogSettings) {
            CatalogEventDaySheet(
                catalogLibrary: catalogLibrary,
                selectedDay: $selectedDay
            )
            .modifier(
                CatalogEventDaySheetPresentation(
                    isRegularWidth: horizontalSizeClass == .regular,
                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
                )
            )
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .trackPage(.catalog, .sheet)
        }
    }

    /// The open catalog, or nil while the first catalog is still loading. A
    /// catalog that is being replaced stays ready until its successor is.
    /// Asks the service for a corrected event layer at launch, on opening a
    /// catalog and on each return to the foreground, so the map shows it
    /// without an app update. Only a Comiket with a map has one.
    private func refreshEventLayer() {
        guard let circle = readyDataSource,
              TableRegistration.bundled(comiketNo: circle.comiket.number) != nil
        else { return }
        let comiketNo = EventLayerComiket.number(forCatalog: circle.comiket.number)
        Task { await EventLayerStore.shared.refreshIfDue(comiketNo: comiketNo) }
    }

    /// Observe the active circle keys so a teammate's edit can start a
    /// prefetch even while the catalog stays open.
    private var itemListPlanCircleIDs: Set<Int>? {
        guard let readyDataSource else { return nil }
        let store = AppData.sharedPlanStore
        // On a cold launch the catalog can open before the plan cache.
        // Don't spend the run on favorites alone while it is still loading.
        guard !AppData.profileStore.isIdentityVerified || store.isLoaded || store.issueMessage != nil else { return nil }
        return FavoriteItemLists.planCircleIDs(eventNumber: readyDataSource.comiket.number, planStore: store)
    }

    private func storeFavoriteItemLists() {
        guard let readyDataSource, let itemListPlanCircleIDs else { return }
        FavoriteItemLists.shared.storeIfDue(dataSource: readyDataSource, planCircleIDs: itemListPlanCircleIDs)
    }

    private var readyDataSource: CirclemsDataSource? {
        guard let dataSource = catalogLibrary.dataSource,
              dataSource.readiness == .ready
        else { return nil }
        return dataSource
    }

    private var readyDataSourceID: ObjectIdentifier? {
        readyDataSource.map(ObjectIdentifier.init)
    }

    /// Things in Needs Your Attention, shown as the Profile tab badge.
    private var profileAttentionCount: Int {
        guard AppData.profileStore.profile != nil else { return 0 }
        return ProfileAttention.shared.items().count
    }

    /// Map and Explore depend on one catalog instance, so only they rebuild
    /// when the catalog changes. The tab selection and the Shared Plans and
    /// Profile navigation paths survive a Comiket switch.
    @ViewBuilder
    private func catalogTab<Content: View>(
        @ViewBuilder content: (CirclemsDataSource) -> Content
    ) -> some View {
        if let circle = readyDataSource {
            content(circle)
                .id(ObjectIdentifier(circle))
        } else {
            CatalogLibraryLoadingSurface(
                catalogLibrary: catalogLibrary,
                resetAction: catalogResetAction
            )
        }
    }

    private var isTodaysDayDue: Bool {
        guard let circle = readyDataSource else { return false }
        return catalogLibrary.isTodaysDayDue(
            forEventNumber: circle.comiket.number,
            days: circle.comiket.days
        )
    }

    /// On an event day a return to the app shows today's day, once on that
    /// date, when `todaysDayGate` opens. A catalog that opens later gets it
    /// from `restoreRememberedDay`.
    private func selectTodaysDay() {
        guard let circle = readyDataSource,
              let today = catalogLibrary.takeTodaysDay(
                  forEventNumber: circle.comiket.number,
                  days: circle.comiket.days
              )
        else { return }
        selectedDay = today
    }

    /// Shows today's day when it is due, else the day last viewed.
    private func restoreRememberedDay() {
        guard let circle = readyDataSource,
              var rememberedDay = catalogLibrary.dayToOpen(
                  forEventNumber: circle.comiket.number,
                  days: circle.comiket.days
              )
        else { return }
        #if DEBUG
            // `-cominavi-ui-testing-day <n>` wins over the remembered day.
            if let forcedDay = MapUITestingHooks.forcedDay,
               circle.comiket.days.contains(where: { $0.dayIndex == forcedDay })
            {
                rememberedDay = forcedDay
            }
        #endif
        guard rememberedDay != selectedDay else { return }
        #if DEBUG
            if rememberedDay == MapUITestingHooks.forcedDay {
                MapUITestingHooks.skipRemembering(day: rememberedDay)
            }
        #endif

        selectedDay = rememberedDay
    }

    private func handlePendingSharedLocation(
        trigger: SharedLocationRouting.Trigger = .requestOrCatalogChanged
    ) {
        guard let request = sharedLocationInbox.pending,
              let circle = readyDataSource
        else { return }
        switch sharedLocationRouting.step(
            for: request,
            openEventNumber: circle.comiket.number,
            library: catalogLibrary,
            trigger: trigger
        ) {
        case .show:
            // The link's day wins over today's day until 05:00 on the next
            // date, or until 05:00 the same morning for a link at night.
            // It is remembered here: at launch it can equal the day that
            // the view started with, and then the view reports no change.
            catalogLibrary.keepDayToday(
                request.location.sceneID.day,
                forEventNumber: circle.comiket.number,
                days: circle.comiket.days
            )
            selectedDay = request.location.sceneID.day
            selection.wrappedValue = .map
        case .open(let event):
            catalogLibrary.select(event)
        case .wait:
            break
        case .fail(let issue):
            Telemetry.shared.record(.deepLink, .invalid, [.location: 1])
            sharedLocationInbox.fail(request.id, with: issue)
        }
    }

    /// iPhone uses the same one-line capsule and fitting rule as the Explore
    /// toolbar; wide layouts have room for the card with the date. At the
    /// accessibility sizes the card cut its title and date in the 380 pt map
    /// column, so iPad uses the capsule too, which drops the date first.
    private func eventDayBanner(for circle: CirclemsDataSource) -> CatalogEventDayBanner {
        let showsCard = horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
        return CatalogEventDayBanner(
            event: catalogLibrary.selectedEvent,
            days: circle.comiket.days,
            selectedDay: selectedDay,
            isDemo: catalogLibrary.mode == .demo && !ScenarioLaunch.isActive,
            style: showsCard ? .card : .compact
        ) {
            showsCatalogSettings = true
        }
    }
}

/// The Day & Comiket sheet size. iPad shows a fixed form sheet; a medium
/// detent there cut the Comiket row, and a sheet fitted to its content
/// height opened at its title bar before the rows were measured. iPhone
/// starts at the large detent at accessibility sizes, where the medium
/// detent hid the Comiket section.
private struct CatalogEventDaySheetPresentation: ViewModifier {
    let isRegularWidth: Bool
    let isAccessibilitySize: Bool

    func body(content: Content) -> some View {
        if isRegularWidth {
            // The standard form size holds both days and the Comiket
            // section. `.form.fitted(vertical:)` sized the sheet from the
            // first layout pass, before the rows reported their height, and
            // showed only the header and the top of "Day 1".
            content
                .presentationSizing(.form)
        } else if isAccessibilitySize {
            content.presentationDetents([.large])
        } else {
            content.presentationDetents([.medium, .large])
        }
    }
}

/// Lets the catalog failure surface offer EntryView's destructive
/// "Log Out & Reset" recovery without owning the logout flow.
struct CatalogResetAction {
    var isInProgress: Bool
    var issue: String?
    var request: () -> Void
}

/// The single loading and failure surface for the catalog tabs. It covers
/// discovery, download, opening, and failure with one string set and one
/// symbol, and every state with a known event list lets the user pick
/// another Comiket.
private struct CatalogLibraryLoadingSurface: View {
    let catalogLibrary: CatalogLibrary
    let resetAction: CatalogResetAction?

    var body: some View {
        switch catalogLibrary.phase {
        case .failed(let message):
            CatalogErrorSurface(
                symbolName: "exclamationmark.triangle.fill",
                title: String(localized: "Catalog unavailable"),
                message: resetAction?.issue ?? message,
                advice: catalogLibrary.failureRecovery == .redownload
                    ? String(localized: "Start a fresh download. The incomplete copy will be removed, then the new catalog will be verified before it opens.")
                    : String(localized: "Please try again.")
            ) {
                CatalogRecoveryButton(catalogLibrary: catalogLibrary)

                if let resetAction {
                    CatalogResetButton(action: resetAction)
                }

                CatalogLoadingEventPicker(catalogLibrary: catalogLibrary)
            }

        case .downloading(let event, let progress):
            downloadingSurface(eyebrow: event.shortName, progresses: [progress])

        case .loading(let event):
            // Circle.ms catalogs download inside the data source after the
            // library has handed it over, so its progress wins when present.
            if let progresses = dataSourceDownloadProgresses {
                downloadingSurface(eyebrow: event.shortName, progresses: progresses)
            } else {
                openingSurface(
                    eyebrow: event.shortName,
                    title: String(localized: "Opening catalog…")
                )
            }

        case .discovering:
            openingSurface(
                eyebrow: String(localized: "Catalog"),
                title: String(localized: "Finding available catalogs…")
            )

        case .idle, .ready:
            openingSurface(
                eyebrow: catalogLibrary.selectedEvent?.shortName
                    ?? String(localized: "Catalog"),
                title: String(localized: "Opening catalog…")
            )
        }
    }

    private var dataSourceDownloadProgresses: Readiness.Progresses? {
        guard case .downloading(let progresses)? = catalogLibrary.dataSource?.readiness,
              !progresses.isEmpty
        else { return nil }
        return progresses
    }

    private func openingSurface(eyebrow: String, title: String) -> some View {
        CatalogStatusSurface(
            symbolName: "map",
            eyebrow: eyebrow,
            title: title,
            subtitle: String(localized: "The map and the circle list open when the catalog is ready.")
        ) {
            CatalogActivityIndicator(accessibilityLabel: title.withoutPhraseMarks)

            CatalogLoadingEventPicker(catalogLibrary: catalogLibrary)
                .padding(.top, Spacing.sectionGap)
        }
    }

    private func downloadingSurface(
        eyebrow: String,
        progresses: Readiness.Progresses
    ) -> some View {
        CatalogStatusSurface(
            symbolName: "map",
            eyebrow: eyebrow,
            title: String(localized: "Downloading catalog…"),
            subtitle: String(localized: "This can take a few minutes. You can use Shared Plans and Profile in the meantime.")
        ) {
            DownloadProgressView(progresses: progresses)

            CatalogLoadingEventPicker(catalogLibrary: catalogLibrary)
                .padding(.top, Spacing.sectionGap)
        }
    }
}

private struct CatalogResetButton: View {
    let action: CatalogResetAction

    var body: some View {
        FocusedActionButton(
            role: .destructive,
            emphasis: .secondary,
            tint: .red,
            action: action.request
        ) {
            if action.isInProgress {
                ProgressView()
                    .accessibilityLabel(Text("Logging out…"))
            } else {
                LucideLabel(
                    "Log Out & Reset",
                    icon: "person.crop.circle.badge.minus"
                )
            }
        }
        .disabled(action.isInProgress)
        .accessibilityHint(
            Text("Signs you out and removes downloaded catalogs from this device.")
        )
        .accessibilityIdentifier("catalog-log-out-reset")
    }
}

private struct CatalogRecoveryButton: View {
    let catalogLibrary: CatalogLibrary

    var body: some View {
        if catalogLibrary.failureRecovery == .redownload {
            FocusedActionButton {
                catalogLibrary.retry()
            } label: {
                LucideLabel("Download Again", icon: "download")
            }
            .accessibilityHint(
                Text("Discards the incomplete download and downloads the catalog from the beginning.")
            )
        } else {
            FocusedActionButton {
                catalogLibrary.retry()
            } label: {
                LucideLabel("Try Again", icon: "arrow.clockwise")
            }
        }
    }
}

private struct ProfileTabLabel: View {
    let profileStore: CominaviProfileStore

    var body: some View {
        Label {
            Text("Profile")
        } icon: {
            if let avatarURL = profileStore.profile?.avatarURL {
                // The toolbar glyph size, so the photo matches the
                // "person.circle" glyph that it replaces. Decorative, so
                // VoiceOver names the tab "Profile", not the picture.
                AuthenticatedProfileAvatar(
                    url: avatarURL,
                    size: IconSize.action,
                    revision: profileStore.profile?.avatarVersion
                        ?? profileStore.profile?.revision,
                    isDecorative: true
                )
                .clipShape(.circle)
                .accessibilityHidden(true)
            } else if let profile = profileStore.profile {
                ProfileTabMonogram(name: profileStore.displayName ?? "", seed: profile.id)
            } else {
                Image(LucideIcon.assetName(for: "person.circle"))
            }
        }
    }
}

/// The monogram that Profile shows for a person without a photo, drawn
/// into an image because a tab item shows only images.
private struct ProfileTabMonogram: View {
    let name: String
    let seed: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    /// Rendered monograms by initial, seed, appearance and scale, so the
    /// tab bar's updates don't render the image again.
    private static var images: [String: UIImage] = [:]

    var body: some View {
        if let image = rendered() {
            Image(uiImage: image)
                .renderingMode(.original)
                .accessibilityHidden(true)
        } else {
            Image(LucideIcon.assetName(for: "person.circle"))
        }
    }

    private func rendered() -> UIImage? {
        let initial = ProfileMonogram.initial(of: name)
        let key = "\(initial)|\(seed)|\(colorScheme == .dark ? "dark" : "light")|\(displayScale)"
        if let image = Self.images[key] { return image }
        let renderer = ImageRenderer(
            content: ProfileMonogram(name: name, seed: seed, size: IconSize.action)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = displayScale
        // A tab bar tints template images; the monogram keeps its colours.
        let image = renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        Self.images[key] = image
        return image
    }
}

/// "Choose another Comiket" on the loading and failure surfaces. The menu
/// is an inline picker, so the system marks the Comiket that the surface is
/// about with its checkmark, as in the menus of first-party apps. That is
/// `currentEvent`: during a first load `selectedEvent` is still `nil`.
private struct CatalogLoadingEventPicker: View {
    let catalogLibrary: CatalogLibrary

    var body: some View {
        if catalogLibrary.events.count > 1 {
            Menu {
                Picker("Comiket", selection: selection) {
                    ForEach(catalogLibrary.events) { event in
                        Text(verbatim: event.displayName)
                            .tag(Optional(event))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                LucideLabel("Choose another Comiket", icon: "arrow.left.arrow.right")
            }
            .menuStyle(.button)
            // Large, as the focused actions it stacks under.
            .buttonStyle(ActionButtonStyle(role: .secondary, size: .large))
            .accessibilityIdentifier("catalog-loading-event-selector")
        }
    }

    private var selection: Binding<CatalogEvent?> {
        Binding(
            get: { catalogLibrary.currentEvent },
            set: { event in
                if let event { catalogLibrary.select(event) }
            }
        )
    }
}

#Preview {
    ContentView()
        .environment(AppPowerPolicy())
}
