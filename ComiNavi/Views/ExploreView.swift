import Observation
import SwiftUI

enum ExploreLayoutMetrics {
    /// The leading and trailing inset of every Explore block: header rows,
    /// tag lanes, the gallery grid, and list rows. Compact width uses 16 pt
    /// to match the system search drawer; regular width uses the 20 pt
    /// screen gutter to match the iPad search field.
    static func horizontalContentInset(for sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? Spacing.screenGutter : Spacing.large
    }

    static let listArtworkWidth: CGFloat = 76
    static let circleArtworkAspectRatio = ShinagakiArtworkLayout.a4PortraitAspectRatio

    /// The artwork frame of a gallery card. Regular width shows the whole A4
    /// cut. Compact width uses a 4:5 frame, so two full rows of cards fit
    /// above the tab bar on iPhone; `FittedArtworkImage` still shows the
    /// whole cut and fills the narrow side bands with its blurred backdrop.
    static func galleryArtworkAspectRatio(
        for sizeClass: UserInterfaceSizeClass?
    ) -> CGFloat {
        sizeClass == .regular ? circleArtworkAspectRatio : 4 / 5
    }

    static func artworkPixelSize(
        width: CGFloat,
        displayScale: CGFloat
    ) -> ExploreArtworkPixelSize {
        ExploreArtworkPixelSize(
            width: Int(ceil(width * displayScale)),
            height: Int(ceil(width / circleArtworkAspectRatio * displayScale))
        )
    }
}

private struct ExploreCircleNavigationDestination<Destination: View>: ViewModifier {
    @Binding var selection: ExploreCircle?
    let destination: (ExploreCircle) -> Destination

    func body(content: Content) -> some View {
        content.navigationDestination(isPresented: Binding(
            get: { selection != nil },
            set: { isPresented in
                if !isPresented {
                    selection = nil
                }
            }
        )) {
            if let selection {
                destination(selection)
            }
        }
    }
}

extension View {
    func exploreCircleDestination<Destination: View>(
        selection: Binding<ExploreCircle?>,
        @ViewBuilder destination: @escaping (ExploreCircle) -> Destination
    ) -> some View {
        modifier(
            ExploreCircleNavigationDestination(
                selection: selection,
                destination: destination
            )
        )
    }
}

extension View {
    /// Tells the model when this scroll view rests at its top, where a
    /// waiting feed update can change the cards.
    func reportsTopOfResults(to model: ExploreModel) -> some View {
        onScrollPhaseChange { _, phase, context in
            let geometry = context.geometry
            let isAtTop = geometry.contentOffset.y + geometry.contentInsets.top <= 1
            model.resultsDidMove(toTop: phase == .idle && isAtTop)
        }
    }
}

/// Tells the gate when a circle page, a search, the filter sheet or a large
/// image is open. It is a modifier because it reads that state: read in the
/// body of `ExploreView`, each open and close of a circle page would
/// evaluate the whole screen during the navigation animation.
private struct ExploreDetailReport: ViewModifier {
    @Binding var selectedCircle: ExploreCircle?
    @Binding var showsFilters: Bool
    let model: ExploreModel
    let lightboxController: ExploreArtworkLightboxController
    let gate: TodaysDayGate?

    private var showsDetail: Bool {
        selectedCircle != nil || showsFilters || !model.searchQuery.isEmpty
            || lightboxController.presentation != nil
    }

    func body(content: Content) -> some View {
        content.onChange(of: showsDetail, initial: true) { _, shows in
            gate?.setShowsDetail(shows, in: .explore)
        }
    }
}

struct ExploreView<EventDayHeader: View>: View {
    @Binding private var selectedDay: Int
    @State private var model: ExploreModel
    @State private var selectedCircle: ExploreCircle?
    @State private var cardZoomSource = ExploreCardZoomSource()
    @State private var showsFilters = false
    @State private var showsFindCirclesFromX = false
    @State private var opensFindCirclesAfterFilters = false
    @State private var showsGalleryZoomOnboarding = false
    @State private var lightboxController = ExploreArtworkLightboxController()
    @State private var didApplyAccessibilityLayout = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let eventDayHeader: EventDayHeader
    private let onboardingStore: FeatureOnboardingStore
    private let favoriteColorLabelStore: FavoriteColorLabelStore
    private let todaysDayGate: TodaysDayGate?

    init(
        dataSource: CirclemsDataSource,
        selectedDay: Binding<Int>,
        todaysDayGate: TodaysDayGate? = nil,
        onboardingDefaults: UserDefaults = .standard,
        favoriteColorLabelStore: FavoriteColorLabelStore =
            AppData.favoriteColorLabelStore,
        @ViewBuilder eventDayHeader: () -> EventDayHeader
    ) {
        _selectedDay = selectedDay
        _model = State(initialValue: ExploreModel(
            dataSource: dataSource,
            selectedDay: selectedDay.wrappedValue
        ))
        onboardingStore = FeatureOnboardingStore(defaults: onboardingDefaults)
        self.favoriteColorLabelStore = favoriteColorLabelStore
        self.todaysDayGate = todaysDayGate
        self.eventDayHeader = eventDayHeader()
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Group {
                // Not `isLoading` alone: before the load task starts it is
                // false, and the first frame showed "No circles found".
                if model.isAwaitingCircles {
                    ExploreLoadingScreen()
                } else if model.visibleCircles.isEmpty {
                    emptyResults
                } else {
                    results
                }
            }
            // The system search field collapses into the navigation bar on
            // scroll, which a fixed row above the gallery never did.
            .searchable(
                text: $model.searchQuery,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: Text("Search circles, creators, tags")
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Explore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The tab bar already names Explore, so the event and day take
                // the title slot. A leading item squeezed the inline title on
                // iPhone and moved into the unlabeled overflow menu on iPad.
                ToolbarItem(placement: .principal) {
                    eventDayHeader
                }

                ToolbarItem(placement: .topBarTrailing) {
                    viewOptionsMenu
                }
            }
            .sheet(isPresented: $showsFilters, onDismiss: handleFiltersDismissed) {
                filterSheet.trackPage(.filters, .sheet)
            }
            .sheet(isPresented: $showsFindCirclesFromX) {
                findCirclesFromXSheet.trackPage(.following, .sheet)
            }
            .exploreCircleDestination(selection: $selectedCircle) { circle in
                if let dataSource = model.catalogDataSource {
                    CircleDetailView(
                        circles: circle.circles,
                        dataSource: dataSource,
                        tags: circle.tags,
                        favoriteColorLabelStore: favoriteColorLabelStore
                    )
                    .zoomsOutOfExploreCard(cardZoomSource, circleID: circle.id)
                }
            }
        }
        .task {
            applyAccessibilityLayoutIfNeeded()
            model.select(day: selectedDay)
            await model.load()
            #if DEBUG
                if let circle = CircleUITestingHooks.takeCircleToOpen(
                    from: model.allCircles,
                    loaded: model.hasLoaded
                ) {
                    selectedCircle = circle
                }
            #endif
            presentGalleryZoomOnboardingIfNeeded()
        }
        .onAppear {
            Task {
                await model.refreshUserPlan()
            }
        }
        .onChange(of: model.hasLoaded, initial: true) { _, loaded in
            guard loaded else { return }
            Telemetry.shared.interactive()
            Telemetry.shared.record(.rendered, .ready, [.results: model.visibleCircles.count])
        }
        .onChange(of: selectedDay) { _, day in
            model.select(day: day)
        }
        .modifier(ExploreDetailReport(
            selectedCircle: $selectedCircle,
            showsFilters: $showsFilters,
            model: model,
            lightboxController: lightboxController,
            gate: todaysDayGate
        ))
        .onChange(of: model.layout) {
            // The other layout starts at its top.
            model.resultsDidMove(toTop: true)
            presentGalleryZoomOnboardingIfNeeded()
        }
        .featureOnboardingDialog(
            isPresented: $showsGalleryZoomOnboarding,
            accessibilityIdentifier: "explore-zoom-onboarding",
            title: "Make Explore yours",
            message: "Pinch the gallery to make circle images larger or fit more on screen.",
            dismissButtonTitle: "Got it",
            onDismiss: completeGalleryZoomOnboarding
        ) {
            ExploreGalleryZoomOnboardingIllustration()
        }
        .accessibilityIdentifier("explore-screen")
    }

    @ViewBuilder
    private var results: some View {
        switch model.layout {
        case .gallery:
            ExploreGallery(
                circles: model.visibleCircles,
                model: model,
                favoriteColorLabels: favoriteColorLabelStore.customLabels,
                headerLayoutVersion: galleryHeaderLayoutVersion,
                lightboxController: lightboxController,
                zoomSource: cardZoomSource,
                onSelect: { open($0, fromCard: true) }
            ) {
                scrollingHeader(horizontalPadding: horizontalInset)
            }
            // The gallery runs under the bars and keeps clear of them with
            // its content insets, so its frame never moves on screen. The
            // search field collapsing as the grid scrolls (or zooms) then
            // changes an inset, not where the fingers' content is drawn.
            .ignoresSafeArea(.container, edges: .vertical)
        case .list:
            ExploreList(
                circles: model.visibleCircles,
                model: model,
                favoriteColorLabels: favoriteColorLabelStore.customLabels,
                lightboxController: lightboxController,
                onSelect: { open($0, fromCard: false) }
            ) {
                scrollingHeader(horizontalPadding: horizontalInset)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    /// The results take touches again while a page zooms back into its card.
    /// Until that page is gone a tap opens nothing: it would change the
    /// circle of the page that is on its way out.
    private func open(_ circle: ExploreCircle, fromCard: Bool) {
        guard selectedCircle == nil else { return }
        cardZoomSource.openedCircleID = fromCard ? circle.id : nil
        selectedCircle = circle
    }

    private func scrollingHeader(horizontalPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            ExploreResultsHeader(
                visibleCount: model.visibleCircles.count,
                totalCount: model.selectedDayCircleCount,
                activeFilters: model.activeFilters,
                horizontalPadding: horizontalPadding,
                onRemove: { model.clear($0) },
                onClearAll: { model.clearFilters() }
            )

            ExploreDiscoveryCloud(model: model, horizontalPadding: horizontalPadding)
        }
    }

    private var canFindCirclesFromX: Bool {
        model.catalogDataSource != nil
            && (AppData.profileStore.profile != nil || AppData.userState.isLoggedIn)
    }

    private var viewOptionsMenu: some View {
        @Bindable var model = model

        // One menu for the filters, the layout and the sort: each
        // item in this bar adds 8 to 9 ms to the longest frame of
        // a pop back to Explore (cominavi/cominavi#102).
        return Menu {
            Button {
                showsFilters = true
            } label: {
                // The menu shows the second text as a subtitle.
                // A `LucideLabel` or a decorative image here makes
                // an empty row, so the icon is a plain image.
                Text("Filter…")
                if activeFilterCount > 0 {
                    Text("\(activeFilterCount) active")
                }
                Image(LucideIcon.assetName(for: "line.3.horizontal.decrease"))
            }
            .accessibilityIdentifier("explore-filter-button")

            Picker("Layout", selection: $model.layout) {
                ForEach(ExploreLayout.allCases) { layout in
                    LucideLabel(verbatim: layout.title, icon: layout.systemImage)
                        .tag(layout)
                }
            }
            .pickerStyle(.inline)

            ExploreSortPicker(selection: $model.sort)
                .pickerStyle(.inline)

            if canFindCirclesFromX {
                Divider()

                Button {
                    showsFindCirclesFromX = true
                } label: {
                    Text("Find Circles from X", tableName: "Profile")
                    Image(LucideIcon.assetName(for: "person.2"))
                }
                .accessibilityIdentifier("explore-find-circles-from-x-button")
            }
        } label: {
            // The current layout glyph.
            Label {
                Text("View options")
            } icon: {
                LucideIcon(model.layout.systemImage, size: IconSize.action)
            }
        }
        .accessibilityLabel(viewOptionsAccessibilityLabel)
        .accessibilityIdentifier("explore-view-options-button")
    }

    private var viewOptionsAccessibilityLabel: Text {
        Text("View options, \(model.layout.title), \(Text(model.sort.title))")
    }

    private func handleFiltersDismissed() {
        if opensFindCirclesAfterFilters {
            opensFindCirclesAfterFilters = false
            showsFindCirclesFromX = true
        }
    }

    private var filterSheet: some View {
        let onFindCircles: (() -> Void)? = canFindCirclesFromX ? {
            opensFindCirclesAfterFilters = true
            showsFilters = false
        } : nil
        return ExploreFilterSheet(
            model: model,
            favoriteColorLabelStore: favoriteColorLabelStore,
            onFindCirclesFromX: onFindCircles
        )
    }

    @ViewBuilder
    private var findCirclesFromXSheet: some View {
        if let dataSource = model.catalogDataSource {
            NavigationStack {
                FindCirclesFromXScreen(dataSource: dataSource)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetCloseButton {
                                showsFindCirclesFromX = false
                            }
                            .accessibilityIdentifier("explore-find-circles-close")
                        }
                    }
            }
        }
    }

    private var activeFilterCount: Int {
        model.activeFilters.count
    }

    private var horizontalInset: CGFloat {
        ExploreLayoutMetrics.horizontalContentInset(for: horizontalSizeClass)
    }

    private var galleryHeaderLayoutVersion: Int {
        let hasFilterChipRow = ExploreResultsHeader.isVisible(
            visibleCount: model.visibleCircles.count,
            totalCount: model.selectedDayCircleCount,
            activeFilters: model.activeFilters
        )
        let showsDiscoveryMatchMenu = model.selectedDiscoveryTermIDs.count > 1
        let showsDiscoveryCloud = ExploreDiscoveryCloud.hasContent(model)
        return (hasFilterChipRow ? 1 : 0)
            | (showsDiscoveryMatchMenu ? 2 : 0)
            | (showsDiscoveryCloud ? 4 : 0)
    }

    /// Keeps the chips and tag cloud that produced the empty result on
    /// screen, so the attendee can remove one filter instead of all of them.
    private var emptyResults: some View {
        ScrollView {
            VStack(spacing: 0) {
                scrollingHeader(horizontalPadding: horizontalInset)

                EmptyStateView(
                    "No circles found",
                    icon: "sparkle.magnifyingglass",
                    message: "No circles match your search and filters."
                ) {
                    if model.favoriteFilter == .saved, canFindCirclesFromX {
                        Button {
                            showsFindCirclesFromX = true
                        } label: {
                            LucideLabel(
                                resource: LocalizedStringResource("Find Circles from X", table: "Profile"),
                                icon: "person.2"
                            )
                        }
                        .buttonStyle(.primaryAction)
                        .accessibilityIdentifier("explore-empty-find-circles-from-x")
                    }

                    if activeFilterCount > 0 {
                        Button("Clear filters") {
                            model.clearFilters()
                        }
                        .buttonStyle(model.favoriteFilter == .saved && canFindCirclesFromX ? .secondaryAction : .primaryAction)
                    }
                }
                .padding(.vertical, Spacing.xxLarge)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// At accessibility sizes one gallery card fills the screen and its name
    /// falls under the tab bar. Start in the list there, once, so a later
    /// choice in View options stays.
    private func applyAccessibilityLayoutIfNeeded() {
        guard !didApplyAccessibilityLayout else { return }
        didApplyAccessibilityLayout = true
        if dynamicTypeSize.isAccessibilitySize {
            model.layout = .list
        }
    }

    private func presentGalleryZoomOnboardingIfNeeded() {
        guard model.layout == .gallery,
              !model.visibleCircles.isEmpty,
              !showsGalleryZoomOnboarding,
              selectedCircle == nil
        else { return }

        let arguments = ProcessInfo.processInfo.arguments
        let isForcedForUITesting = arguments.contains(
            "-cominavi-ui-testing-show-explore-onboarding"
        )
        let isSuppressedFixture = ScenarioLaunch.usesDemoData
            && !isForcedForUITesting
        guard !isSuppressedFixture,
              isForcedForUITesting
                || onboardingStore.shouldPresent(.exploreGalleryZoom)
        else { return }

        showsGalleryZoomOnboarding = true
    }

    private func completeGalleryZoomOnboarding() {
        onboardingStore.markCompleted(.exploreGalleryZoom)
    }
}

/// Static placeholder cards in the same grid shape as the gallery, so the
/// first load reads as "circles are on the way" instead of a separate screen.
/// Explore and the tag pages share it.
struct ExploreLoadingScreen: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: Spacing.medium, alignment: .top),
            count: horizontalSizeClass == .compact ? 2 : 4
        )
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.xLarge) {
                ForEach(0..<12, id: \.self) { _ in
                    ExploreSkeletonCard(
                        artworkAspectRatio: ExploreLayoutMetrics.galleryArtworkAspectRatio(
                            for: horizontalSizeClass
                        )
                    )
                }
            }
            .padding(
                .horizontal,
                ExploreLayoutMetrics.horizontalContentInset(for: horizontalSizeClass)
            )
            .padding(.top, Spacing.medium)
        }
        .scrollDisabled(true)
        .allowsHitTesting(false)
        .background(Color(uiColor: .systemBackground))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading circles…")
        .accessibilityIdentifier("explore-loading-screen")
    }
}

private struct ExploreSkeletonCard: View {
    let artworkAspectRatio: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
                .aspectRatio(artworkAspectRatio, contentMode: .fit)

            VStack(alignment: .leading, spacing: Spacing.small) {
                // 10 pt bars: about one cap height of the card text.
                RoundedRectangle(cornerRadius: Radius.xSmall, style: .continuous)
                    .fill(Color(uiColor: .quaternaryLabel))
                    .frame(height: 10)
                    .padding(.trailing, Spacing.xxLarge)
                RoundedRectangle(cornerRadius: Radius.xSmall, style: .continuous)
                    .fill(Color(uiColor: .quaternaryLabel))
                    .frame(width: 48, height: 10)
            }
        }
    }
}

private struct ExploreDiscoveryCloud: View {
    let model: ExploreModel
    let horizontalPadding: CGFloat
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The demo and App Review catalogs ship without enrichment, so they never
    /// produce tags. Hide the whole section, header included, instead of
    /// leaving a titled empty band above the results.
    static func hasContent(_ model: ExploreModel) -> Bool {
        model.isDiscoveryLoading || !model.discoveryTerms.isEmpty
    }

    /// Compact widths get one lane so the cloud does not push the first row
    /// of circles below the fold; wider layouts keep two staggered lanes.
    private var laneCount: Int {
        horizontalSizeClass == .compact ? 1 : 2
    }

    var body: some View {
        @Bindable var model = model

        if Self.hasContent(model) {
            VStack(alignment: .leading, spacing: Spacing.small) {
                SectionHeader("Popular tags", subtitle: "Most-used tags for this day") {
                    if model.selectedDiscoveryTermIDs.count > 1 {
                        Menu {
                            Picker("Match tags", selection: $model.discoveryMatchMode) {
                                ForEach(ExploreDiscoveryMatchMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                        } label: {
                            LucideLabel(
                                resource: model.discoveryMatchMode.shortTitle,
                                icon: "tag"
                            )
                                .labelStyle(.titleAndIcon)
                                .font(.control)
                                .singleLineToken()
                                .frame(minHeight: HitArea.minimum)
                        }
                        .accessibilityLabel("Tag matching")
                        .accessibilityValue(Text(model.discoveryMatchMode.title))
                        .accessibilityIdentifier("explore-discovery-match-mode")
                    }
                }
                .padding(.horizontal, horizontalPadding)

                if model.discoveryTerms.isEmpty {
                    ExploreDiscoverySkeleton(
                        laneCount: laneCount,
                        horizontalPadding: horizontalPadding
                    )
                } else {
                    ScrollView(.horizontal) {
                        HorizontalStaggeredLayout(laneCount: laneCount, spacing: Spacing.small, laneSpacing: ExploreDiscoveryMetrics.laneSpacing) {
                            ForEach(model.discoveryTerms) { term in
                                ExploreDiscoveryTermButton(
                                    term: term,
                                    isSelected: model.selectedDiscoveryTermIDs.contains(term.id),
                                    action: { model.toggleDiscoveryTerm(term.id) }
                                )
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                    }
                    .scrollIndicators(.hidden)
                    .frame(minHeight: ExploreDiscoveryMetrics.height(laneCount: laneCount))
                }
            }
            .padding(.top, Spacing.small)
            .padding(.bottom, Spacing.small)
            .background(Color(uiColor: .systemBackground))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("explore-discovery-cloud")
        }
    }
}

private enum ExploreDiscoveryMetrics {
    /// The `.chip` style's full height: a 32 pt capsule padded to a 44 pt
    /// hit area. Lanes need no extra gap, so the capsules stay 12 pt apart.
    static let chipHeight: CGFloat = HitArea.minimum
    static let laneSpacing: CGFloat = 0

    static func height(laneCount: Int) -> CGFloat {
        let lanes = CGFloat(max(laneCount, 1))
        return chipHeight * lanes + laneSpacing * (lanes - 1)
    }
}

private struct ExploreDiscoverySkeleton: View {
    private struct Item: Identifiable, Sendable {
        let id: Int
        let width: CGFloat
    }

    private static let items = [
        Item(id: 0, width: 132),
        Item(id: 1, width: 104),
        Item(id: 2, width: 148),
        Item(id: 3, width: 118),
        Item(id: 4, width: 164),
        Item(id: 5, width: 96),
        Item(id: 6, width: 140),
        Item(id: 7, width: 110),
        Item(id: 8, width: 152),
        Item(id: 9, width: 122),
    ]

    let laneCount: Int
    let horizontalPadding: CGFloat

    var body: some View {
        ScrollView(.horizontal) {
            HorizontalStaggeredLayout(laneCount: laneCount, spacing: Spacing.small, laneSpacing: ExploreDiscoveryMetrics.laneSpacing) {
                ForEach(Self.items) { item in
                    ExploreDiscoverySkeletonChip(width: item.width)
                }
            }
            .padding(.horizontal, horizontalPadding)
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        .frame(minHeight: ExploreDiscoveryMetrics.height(laneCount: laneCount))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Finding popular tags…")
        .accessibilityIdentifier("explore-discovery-loading")
    }
}

private struct ExploreDiscoverySkeletonChip: View {
    let width: CGFloat

    var body: some View {
        // Drawn like the `.chip` style: a 32 pt capsule inside a 44 pt slot.
        HStack(spacing: Spacing.small) {
            RoundedRectangle(cornerRadius: Radius.xSmall, style: .continuous)
                .fill(Color(uiColor: .quaternaryLabel))
                .frame(width: width - Spacing.medium * 2, height: 10)
        }
        .padding(.horizontal, Spacing.medium)
        .frame(width: width, alignment: .leading)
        .frame(height: 32)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: .capsule
        )
        .overlay {
            Capsule().strokeBorder(Color.hairline, lineWidth: 0.5)
        }
        .frame(height: ExploreDiscoveryMetrics.chipHeight)
    }
}

/// Independent horizontal lanes for intrinsically-sized discovery chips.
/// Unlike `LazyHGrid`, a long label in one lane does not reserve the same
/// horizontal column width in the other lanes.
private struct HorizontalStaggeredLayout: Layout {
    private struct Placement {
        let lane: Int
        let x: CGFloat
        let size: CGSize
    }

    private struct Arrangement {
        let placements: [Placement]
        let laneOffsets: [CGFloat]
        let size: CGSize
    }

    let laneCount: Int
    /// The gap between chips in one lane.
    let spacing: CGFloat
    /// The gap between lanes.
    var laneSpacing: CGFloat = 0

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        arrangement(for: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let arrangement = arrangement(for: subviews)

        for (subview, placement) in zip(subviews, arrangement.placements) {
            subview.place(
                at: CGPoint(
                    x: bounds.minX + placement.x,
                    y: bounds.minY + arrangement.laneOffsets[placement.lane]
                ),
                anchor: UnitPoint.topLeading,
                proposal: ProposedViewSize(
                    width: placement.size.width,
                    height: placement.size.height
                )
            )
        }
    }

    private func arrangement(for subviews: Subviews) -> Arrangement {
        let lanes = max(laneCount, 1)
        var laneWidths = Array(repeating: CGFloat.zero, count: lanes)
        var laneHeights = Array(repeating: CGFloat.zero, count: lanes)
        var placements: [Placement] = []
        placements.reserveCapacity(subviews.count)

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            // Fill the shortest lane so lanes stay balanced in width.
            let lane = laneWidths.indices.min { laneWidths[$0] < laneWidths[$1] } ?? 0
            let x = laneWidths[lane] == 0 ? 0 : laneWidths[lane] + spacing
            placements.append(Placement(lane: lane, x: x, size: size))
            laneWidths[lane] = x + size.width
            laneHeights[lane] = max(laneHeights[lane], size.height)
        }

        var laneOffsets: [CGFloat] = []
        var height: CGFloat = 0
        for laneHeight in laneHeights {
            laneOffsets.append(height == 0 ? 0 : height + laneSpacing)
            if laneHeight > 0 {
                height = (height == 0 ? 0 : height + laneSpacing) + laneHeight
            }
        }
        return Arrangement(
            placements: placements,
            laneOffsets: laneOffsets,
            size: CGSize(width: laneWidths.max() ?? 0, height: height)
        )
    }
}

private struct ExploreDiscoveryTermButton: View {
    let term: ExploreDiscoveryTerm
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        // One chip style for every tag. The model already orders the lane by
        // use, so prominence does not need mixed text sizes in one lane.
        Button(action: action) {
            HStack(spacing: Spacing.xSmall) {
                LucideIcon(term.kind.systemImage, size: IconSize.caption)
                Text(verbatim: term.title)
            }
        }
        .buttonStyle(.chip(selected: isSelected))
        .accessibilityLabel(term.title)
        .accessibilityValue("\(term.count) circles")
        .accessibilityHint(isSelected ? "Double tap to remove this tag" : "Double tap to filter by this tag")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("explore-discovery-term-\(term.id)")
    }
}

private struct ExploreResultsHeader: View {
    let visibleCount: Int
    let totalCount: Int
    let activeFilters: [ExploreActiveFilter]
    let horizontalPadding: CGFloat
    let onRemove: (ExploreActiveFilterKind) -> Void
    let onClearAll: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row shows only when something narrows the results. The full
    /// day count alone ("11,348 circles") pushed the second row of cards
    /// under the tab bar on iPhone and told the attendee nothing new.
    static func isVisible(
        visibleCount: Int,
        totalCount: Int,
        activeFilters: [ExploreActiveFilter]
    ) -> Bool {
        !activeFilters.isEmpty || visibleCount != totalCount
    }

    var body: some View {
        if Self.isVisible(
            visibleCount: visibleCount,
            totalCount: totalCount,
            activeFilters: activeFilters
        ) {
            row
        }
    }

    /// At accessibility sizes the count takes its own line above the
    /// chips: in one row it filled the width and pushed the first chip
    /// under the status column.
    @ViewBuilder
    private var row: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                count
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, Spacing.small)
                if !activeFilters.isEmpty {
                    chipScroller(showsCount: false)
                }
            }
            .background(Color(uiColor: .systemBackground))
        } else {
            chipScroller(showsCount: true)
        }
    }

    private var count: some View {
        Text("\(visibleCount) of \(totalCount) circles")
            .font(.meta.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("explore-results-count")
    }

    private func chipScroller(showsCount: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.small) {
                if showsCount {
                    count
                        .singleLineToken()
                        .padding(.trailing, activeFilters.isEmpty ? 0 : Spacing.xSmall)
                }

                ForEach(activeFilters) { filter in
                    FilterChip(
                        title: filter.title,
                        systemImage: filter.systemImage,
                        onRemove: { onRemove(filter.kind) }
                    )
                }

                if activeFilters.count > 1 {
                    Button("Clear all", action: onClearAll)
                        .buttonStyle(.tertiaryAction)
                        .accessibilityIdentifier("explore-clear-all-filters")
                }
            }
            .frame(minHeight: HitArea.minimum)
            .padding(.horizontal, horizontalPadding)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .systemBackground))
    }
}

private struct FilterChip: View {
    let title: String
    let systemImage: String
    let onRemove: () -> Void

    var body: some View {
        Button(action: onRemove) {
            HStack(spacing: Spacing.xSmall) {
                LucideIcon(systemImage, size: IconSize.caption)
                Text(title)
                LucideIcon("xmark", size: IconSize.chipAccessory)
            }
        }
        .buttonStyle(.chip(selected: true))
        .accessibilityLabel("Remove \(title) filter")
    }
}

/// Filter glyph with a visible count, matching the tag page. The state is part
/// of the label so VoiceOver reads it even where `accessibilityValue` is dropped.
struct ExploreFilterButtonLabel: View {
    let activeFilterCount: Int

    var body: some View {
        HStack(spacing: Spacing.xSmall) {
            LucideIcon("line.3.horizontal.decrease", size: IconSize.action)
            if activeFilterCount > 0 {
                Text(activeFilterCount, format: .number)
                    .font(.badge.monospacedDigit())
                    .singleLineToken()
            }
        }
    }

    static func accessibilityLabel(for activeFilterCount: Int) -> Text {
        activeFilterCount == 0
            ? Text("Filter")
            : Text("Filter, \(activeFilterCount) active")
    }
}

private struct ExploreGallery<Header: View>: View {
    let circles: [ExploreCircle]
    let model: ExploreModel
    let favoriteColorLabels: [BookmarkColor: String]
    let headerLayoutVersion: Int
    let lightboxController: ExploreArtworkLightboxController
    let zoomSource: ExploreCardZoomSource
    let onSelect: (ExploreCircle) -> Void
    let header: Header

    init(
        circles: [ExploreCircle],
        model: ExploreModel,
        favoriteColorLabels: [BookmarkColor: String],
        headerLayoutVersion: Int,
        lightboxController: ExploreArtworkLightboxController,
        zoomSource: ExploreCardZoomSource,
        onSelect: @escaping (ExploreCircle) -> Void,
        @ViewBuilder header: () -> Header
    ) {
        self.circles = circles
        self.model = model
        self.favoriteColorLabels = favoriteColorLabels
        self.headerLayoutVersion = headerLayoutVersion
        self.lightboxController = lightboxController
        self.zoomSource = zoomSource
        self.onSelect = onSelect
        self.header = header()
    }

    var body: some View {
        @Bindable var lightboxController = lightboxController

        ExploreGalleryCollection(
            circles: circles,
            model: model,
            favoriteColorLabels: favoriteColorLabels,
            onSelect: { circleID in
                guard let circle = circles.first(where: { $0.id == circleID }) else { return }
                onSelect(circle)
            },
            onLongPress: { circleID in openLightbox(circleID: circleID) },
            zoomSource: zoomSource,
            headerLayoutVersion: headerLayoutVersion,
            header: { header }
        )
        .sheet(item: $lightboxController.presentation) { presentation in
            ShinagakiLightbox(
                presentation: presentation,
                circleContext: lightboxController.circleContext(
                    dataSource: model.catalogDataSource,
                    onOpenCircle: onSelect
                )
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.black)
            .trackPage(.artwork, .sheet)
        }
        .onDisappear {
            lightboxController.cancelPendingLoad()
        }
    }

    private func openLightbox(circleID: Int) {
        guard let circle = circles.first(where: { $0.id == circleID }) else { return }
        lightboxController.present(circle: circle) {
            await model.fullCoverImage(for: circle)
        }
    }
}

@MainActor
@Observable
final class ExploreArtworkLightboxController {
    var presentation: ShinagakiLightboxPresentation? {
        didSet {
            if presentation == nil {
                presentedCircle = nil
            }
        }
    }
    private(set) var presentedCircle: ExploreCircle?

    @ObservationIgnored private var loadTask: Task<Void, Never>?

    func circleContext(
        dataSource: CirclemsDataSource?,
        onOpenCircle: @escaping (ExploreCircle) -> Void
    ) -> ShinagakiLightboxCircleContext? {
        guard let circle = presentedCircle, let dataSource else { return nil }
        return ShinagakiLightboxCircleContext(
            circle: circle,
            dataSource: dataSource,
            onOpenCircle: { onOpenCircle(circle) }
        )
    }

    func present(
        circle: ExploreCircle,
        loadFallbackImage: @escaping @MainActor () async -> UIImage?
    ) {
        cancelPendingLoad()

        if let shinagakiPresentation = circle.shinagakiLightboxPresentation {
            presentedCircle = circle
            presentation = shinagakiPresentation
            return
        }

        presentation = nil
        presentedCircle = nil
        loadTask = Task { [weak self] in
            let image = await loadFallbackImage()
            guard !Task.isCancelled, let self, let image else { return }
            let page = ShinagakiLightboxPage(
                id: "circle-\(circle.id)-cover",
                image: image,
                accessibilityLabel: String(
                    localized: "Circle cover for \(circle.displayName)"
                )
            )
            self.presentedCircle = circle
            presentation = ShinagakiLightboxPresentation(
                pages: [page],
                selectedPageID: page.id
            )
            loadTask = nil
        }
    }

    func cancelPendingLoad() {
        loadTask?.cancel()
        loadTask = nil
    }
}

extension ExploreCircle {
    var shinagakiLightboxPresentation: ShinagakiLightboxPresentation? {
        struct PageSource {
            let id: String
            let media: CatalogShinagakiMedia
        }

        guard let enrichment else { return nil }
        let sources = enrichment.posts.flatMap { post in
            post.media.enumerated().compactMap { index, media -> PageSource? in
                guard media.kind != .video || media.previewURL != nil else { return nil }
                return PageSource(
                    id: "\(post.id)-media-\(index)",
                    media: media
                )
            }
        }
        guard !sources.isEmpty else { return nil }

        let context = String(localized: "Circle cover for \(displayName)")
        let pages = sources.enumerated().map { index, source in
            ShinagakiLightboxPage(
                id: source.id,
                media: source.media,
                accessibilityLabel: String(
                    localized: "Image \(index + 1) of \(sources.count): \(context)",
                    comment: "Accessibility label for one image in a multi-image Shinagaki post."
                )
            )
        }
        let preferredURL = preferredCoverURL
        let selectedPageID = zip(sources, pages).first { source, _ in
            source.media.displayURL == preferredURL
                || source.media.url == preferredURL
        }?.1.id ?? pages[0].id
        return ShinagakiLightboxPresentation(
            pages: pages,
            selectedPageID: selectedPageID
        )
    }
}

private struct ExploreList<Header: View>: View {
    let circles: [ExploreCircle]
    let model: ExploreModel
    let favoriteColorLabels: [BookmarkColor: String]
    let lightboxController: ExploreArtworkLightboxController
    let onSelect: (ExploreCircle) -> Void
    let header: Header

    init(
        circles: [ExploreCircle],
        model: ExploreModel,
        favoriteColorLabels: [BookmarkColor: String],
        lightboxController: ExploreArtworkLightboxController,
        onSelect: @escaping (ExploreCircle) -> Void,
        @ViewBuilder header: () -> Header
    ) {
        self.circles = circles
        self.model = model
        self.favoriteColorLabels = favoriteColorLabels
        self.lightboxController = lightboxController
        self.onSelect = onSelect
        self.header = header()
    }

    var body: some View {
        @Bindable var lightboxController = lightboxController

        ScrollView {
            LazyVStack(spacing: 0) {
                header

                ForEach(circles) { circle in
                    ExploreCircleListRow(
                        circle: circle,
                        model: model,
                        favoriteColorLabels: favoriteColorLabels,
                        accessibilityIdentifier: "explore-list-circle-\(circle.id)",
                        onSelect: { onSelect(circle) },
                        onLongPress: { openLightbox(circle) }
                    )
                }
            }
        }
        .reportsTopOfResults(to: model)
        .accessibilityIdentifier("explore-list")
        .sheet(item: $lightboxController.presentation) { presentation in
            ShinagakiLightbox(
                presentation: presentation,
                circleContext: lightboxController.circleContext(
                    dataSource: model.catalogDataSource,
                    onOpenCircle: onSelect
                )
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.black)
            .trackPage(.artwork, .sheet)
        }
        .onDisappear {
            lightboxController.cancelPendingLoad()
        }
    }

    private func openLightbox(_ circle: ExploreCircle) {
        lightboxController.present(circle: circle) {
            await model.fullCoverImage(for: circle)
        }
    }
}

/// One tappable circle row with its divider, shared by the Explore list and
/// the tag pages, so both lists have one press style and one divider inset.
struct ExploreCircleListRow: View {
    let circle: ExploreCircle
    let model: ExploreModel
    let favoriteColorLabels: [BookmarkColor: String]
    let accessibilityIdentifier: String
    let onSelect: () -> Void
    let onLongPress: () -> Void

    @ScaledMetric(relativeTo: .body)
    private var artworkWidth = ExploreLayoutMetrics.listArtworkWidth
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Spacing.medium) {
                ExploreCircleRow(
                    circle: circle,
                    model: model,
                    favoriteColorLabels: favoriteColorLabels
                )

                LucideIcon("chevron.forward", size: IconSize.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, Spacing.small)
            .contentShape(.rect)
        }
        .buttonStyle(CircleListRowButtonStyle())
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in onLongPress() }
        )
        .accessibilityIdentifier(accessibilityIdentifier)

        Divider()
            .padding(.leading, dividerInset)
    }

    private var horizontalInset: CGFloat {
        ExploreLayoutMetrics.horizontalContentInset(for: horizontalSizeClass)
    }

    /// The divider starts under the text column. At accessibility sizes the
    /// artwork sits above the text, so the divider starts at the gutter.
    private var dividerInset: CGFloat {
        dynamicTypeSize.isAccessibilitySize
            ? horizontalInset
            : horizontalInset + artworkWidth + Spacing.medium
    }
}

struct ExploreCircleRow: View {
    let circle: ExploreCircle
    let model: ExploreModel
    let favoriteColorLabels: [BookmarkColor: String]

    @ScaledMetric(relativeTo: .body)
    private var artworkWidth = ExploreLayoutMetrics.listArtworkWidth
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Side by side normally; at accessibility sizes the artwork goes above
    /// the text, so the name keeps the full row width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.medium))
    }

    var body: some View {
        rowLayout {
            ExploreCircleArtwork(
                circle: circle,
                model: model,
                targetPixelSize: ExploreLayoutMetrics
                    .artworkPixelSize(
                        width: artworkWidth,
                        displayScale: displayScale
                    )
            )
                .frame(width: artworkWidth)

            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                if let penName = circle.penName {
                    Text(penName)
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(circle.displayName)
                    .font(.rowTitle)
                    .foregroundStyle(.primary)
                    .wrapsFully()

                HStack(spacing: Spacing.xSmall) {
                    ExploreSpaceLabel(circle: circle)
                        .layoutPriority(1)

                    Spacer(minLength: 0)

                    if let bookmark = model.bookmark(for: circle), bookmark.isFavorite {
                        FavoriteColorLabelBadge(
                            color: bookmark.color,
                            label: favoriteColorLabels[bookmark.color]
                        )
                    }
                }
                .frame(minHeight: FavoriteColorLabelMetrics.baseHeight)

                // A preview of longer data: two lines, then an ellipsis.
                if !circle.tags.isEmpty {
                    Text(circle.tags.prefix(3).map { "#\($0)" }.joined(separator: "  "))
                        .font(.meta)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                } else if let description = circle.description {
                    Text(description)
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The short space address ("West あ01a") as one unit that never breaks.
/// A narrow gallery card drops the hall and keeps the code ("あ01a").
/// Proportional kana with monospaced digits: `.monospaced()` put the kana in
/// a fallback CJK face and opened a gap before the digits.
struct ExploreSpaceLabel: View {
    let circle: ExploreCircle

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(nonBreaking: circle.spaceLabel)
                .lineLimit(1)
            Text(nonBreaking: circle.spaceCode)
                .lineLimit(1)
        }
        .font(.meta.monospacedDigit().weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

struct ExploreCircleArtwork: View {
    let circle: ExploreCircle
    let model: ExploreModel
    let targetPixelSize: ExploreArtworkPixelSize
    var aspectRatio: CGFloat = ExploreLayoutMetrics.circleArtworkAspectRatio

    @State private var loadedArtwork: LoadedExploreArtwork?
    @State private var didFinishLoading = false

    init(
        circle: ExploreCircle,
        model: ExploreModel,
        targetPixelSize: ExploreArtworkPixelSize,
        aspectRatio: CGFloat = ExploreLayoutMetrics.circleArtworkAspectRatio
    ) {
        self.circle = circle
        self.model = model
        self.targetPixelSize = targetPixelSize
        self.aspectRatio = aspectRatio
        // A card built again starts with the cover it showed before, so it
        // never draws the loading fill for artwork that is already decoded.
        let cached = model.decodedCover(
            forKey: Self.artworkKey(circle: circle, targetPixelSize: targetPixelSize),
            for: circle
        )
        _loadedArtwork = State(initialValue: cached.map {
            LoadedExploreArtwork($0, circleID: circle.id)
        })
        _didFinishLoading = State(initialValue: cached != nil)
    }

    private var bookmarkColor: BookmarkColor? {
        model.bookmark(for: circle)?.color
    }

    private var isShowingShinagaki: Bool {
        loadedArtwork.map { $0.source != .circle } ?? false
    }

    private var borderStyle: ExploreArtworkBorderStyle {
        ExploreArtworkBorderStyle.resolve(
            isShowingShinagaki: isShowingShinagaki,
            bookmarkColor: bookmarkColor
        )
    }

    var body: some View {
        Group {
            if let loadedArtwork {
                FittedArtworkImage(image: loadedArtwork.image)
            } else {
                Rectangle()
                    .fill(Color(uiColor: .secondarySystemFill))
                    .overlay {
                        // The plain fill is the loading state; only a failed
                        // load gets a glyph.
                        if didFinishLoading {
                            LucideIcon("photo.badge.exclamationmark", size: IconSize.action)
                                .foregroundStyle(.tertiary)
                        }
                    }
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .compositingGroup()
        .clipShape(.rect(cornerRadius: Radius.small, style: .continuous))
        .overlay {
            // Every tile gets the hairline edge, so a white circle cut keeps
            // its outline on the black background in dark mode.
            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                .strokeBorder(Color.hairline, lineWidth: 0.5)
        }
        .overlay {
            switch borderStyle {
            case .favorite(let color):
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .strokeBorder(color.swiftUIColor, lineWidth: 2)
            case .none:
                EmptyView()
            }
        }
        .overlay(alignment: .topTrailing) {
            if isShowingShinagaki {
                LucideIcon("doc.richtext.fill", size: IconSize.caption)
                    .foregroundStyle(Color.onAccentFill)
                    .padding(Spacing.xSmall)
                    .background(Color.accentFill, in: .circle)
                    .padding(Spacing.small)
                    .accessibilityHidden(true)
            }
        }
        .overlay {
            if !isShowingShinagaki {
                CircleFavoriteMark(color: bookmarkColor)
            }
        }
        .task(id: ArtworkRequest(key: artworkKey, pictures: circle.preferredCoverURLs)) {
            let key = artworkKey
            if loadedArtwork?.source.isWithdrawn(from: circle) == true {
                loadedArtwork = nil
                didFinishLoading = false
            }
            let shown = loadedArtwork?.circleID == circle.id ? loadedArtwork?.source : nil
            if let cached = model.decodedCover(forKey: key, for: circle) {
                if cached.mayReplace(shown, for: circle) {
                    loadedArtwork = LoadedExploreArtwork(cached, circleID: circle.id)
                }
                didFinishLoading = true
                guard model.shouldRetry(cached, for: circle) else { return }
            }
            // Keep this circle's cover on screen while a new size loads; only
            // a card that has not drawn it yet shows the loading fill.
            if loadedArtwork?.circleID != circle.id {
                loadedArtwork = nil
                didFinishLoading = false
            }
            let cover = await model.coverImage(
                for: circle,
                targetPixelSize: targetPixelSize
            )
            guard !Task.isCancelled else { return }
            let decodedImage = await Self.decodeForDisplay(cover?.data)
            guard !Task.isCancelled else { return }
            if let cover, let decodedImage {
                let decoded = ExploreDecodedCover(image: decodedImage, source: cover.source)
                model.storeDecodedCover(decoded, forKey: key)
                if decoded.mayReplace(shown, for: circle) {
                    loadedArtwork = LoadedExploreArtwork(decoded, circleID: circle.id)
                }
            }
            ImageObservations.shared.count(.circleArtwork, loadedArtwork == nil ? .blank : .visible)
            didFinishLoading = true
        }
        .accessibilityHidden(true)
    }

    /// A circle can lose the picture that its card shows and keep its first
    /// one, so the key alone does not tell when to look again.
    private struct ArtworkRequest: Equatable {
        let key: String
        let pictures: [URL]
    }

    private var artworkKey: String {
        Self.artworkKey(circle: circle, targetPixelSize: targetPixelSize)
    }

    /// The key of a card's cover in `ExploreModel.decodedCover(forKey:for:)`.
    static func artworkKey(
        circle: ExploreCircle,
        targetPixelSize: ExploreArtworkPixelSize
    ) -> String {
        "cover-\(circle.id)-\(circle.preferredCoverURL?.absoluteString ?? "circle")-\(targetPixelSize.cacheKey)"
    }

    /// Decodes off the main actor, so the first draw does not decode either.
    private static func decodeForDisplay(_ data: Data?) async -> UIImage? {
        guard let data else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { return nil }
            return image.preparingForDisplay() ?? image
        }.value
    }
}

enum ExploreArtworkBorderStyle: Equatable {
    case none
    case favorite(BookmarkColor)

    static func resolve(
        isShowingShinagaki: Bool,
        bookmarkColor: BookmarkColor?
    ) -> ExploreArtworkBorderStyle {
        if isShowingShinagaki, let bookmarkColor, bookmarkColor.isFavorite {
            return .favorite(bookmarkColor)
        }
        return .none
    }
}

private struct LoadedExploreArtwork {
    let image: Image
    let source: ExploreCoverSource
    let circleID: Int

    init(_ cover: ExploreDecodedCover, circleID: Int) {
        image = Image(uiImage: cover.image)
        source = cover.source
        self.circleID = circleID
    }
}
