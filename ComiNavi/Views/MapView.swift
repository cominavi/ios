import Combine
import SwiftUI
import UIKit

struct MapView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppPowerPolicy.self) private var powerPolicy
    @State private var state: MapScreenState
    private var model: MapScreenModel { state.model }
    @Binding private var selectedDay: Int
    private let dataSource: CirclemsDataSource?
    private let eventDaySelector: CatalogEventDayBanner?
    private let sharedLocationInbox: SharedLocationInbox?
    private let sharedPlanStore: SharedPlanStore?

    @MainActor
    init(
        dataSource: CirclemsDataSource,
        selectedDay: Binding<Int>,
        eventDaySelector: CatalogEventDayBanner? = nil,
        sharedLocationInbox: SharedLocationInbox = AppData.sharedLocationInbox,
        onboardingDefaults: UserDefaults = .standard
    ) {
        let sharedPlanStore = AppData.sharedPlanStore
        let currentUserID = AppData.profileStore.profile?.id
        let model = MapScreenModel(
            days: dataSource.comiket.days,
            eventNumber: dataSource.comiket.number,
            selectedDay: selectedDay.wrappedValue,
            catalog: Self.mapCatalog(of: dataSource),
            detailArtworkLoader: CircleDetailArtworkLoader(),
            userPlanStore: dataSource.userPlanStore,
            bookmarkSyncCoordinator: dataSource.bookmarkSyncCoordinator,
            primarySharedPlanProvider: SharedPlanPrimaryMapCircleProvider(
                store: sharedPlanStore,
                currentUserID: currentUserID
            )
        )
        _state = State(initialValue: MapScreenState(
            model: model,
            locationService: Self.makeLocationService(),
            onboardingStore: FeatureOnboardingStore(defaults: onboardingDefaults)
        ))
        _selectedDay = selectedDay
        self.dataSource = dataSource
        self.eventDaySelector = eventDaySelector
        self.sharedLocationInbox = sharedLocationInbox
        self.sharedPlanStore = sharedPlanStore
    }

    @MainActor
    init(
        model: MapScreenModel,
        onboardingDefaults: UserDefaults = .standard
    ) {
        _state = State(initialValue: MapScreenState(
            model: model,
            locationService: Self.makeLocationService(),
            onboardingStore: FeatureOnboardingStore(defaults: onboardingDefaults)
        ))
        _selectedDay = .constant(model.selectedDay)
        dataSource = nil
        eventDaySelector = nil
        sharedLocationInbox = nil
        sharedPlanStore = nil
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var state = state

        Group {
            if MapUIKitSwitch.isEnabled {
                MapHostedPage(
                    state: state,
                    eventDaySelector: eventDaySelector,
                    onOpenSettings: openSettings
                )
                .ignoresSafeArea()
            } else {
                swiftUIScreen
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
        .task {
            if model.scene == nil, model.campusScene == nil {
                model.load()
            }
            #if DEBUG
                await openUITestingCircle()
            #endif
        }
        .onAppear {
            state.configureLocationService()
        }
        .onChange(of: powerPolicy.isLowPowerModeEnabled, initial: true) { _, isEnabled in
            state.locationService.updatePowerPolicy(isLowPowerModeEnabled: isEnabled)
        }
        .onDisappear {
            state.locationService.stop()
        }
        .onChange(of: state.locationMode) {
            state.configureLocationService()
            if state.locationMode == .manual {
                state.gpsSession = nil
            }
        }
        .onChange(of: state.isManualCompassEnabled) {
            state.configureLocationService()
        }
        .task(
            id: GPSLocationTaskID(
                mode: state.locationMode,
                day: model.selectedDay,
                sessionID: state.gpsSession?.id
            )
        ) {
            await state.loadGPSVenuesIfNeeded()
        }
        .onChange(of: state.locationService.latestReading, initial: true) {
            state.updateGPSLocation()
        }
        .onChange(of: state.locationService.headingDegrees, initial: true) {
            state.updateGPSLocation()
        }
        // Where a hall on 4F lies above one on 1F, the shown level says which
        // hall the fix is in, so a level change places the marker again.
        .onChange(of: model.venueLevel) {
            state.updateGPSLocation()
            // A facility group closes with its level and opens again only
            // with a new tap.
            state.selectedVenueFacilityIDs = []
        }
        .task(id: sharedPlanCircleSignature) {
            model.refreshPrimarySharedPlanCircles()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .sharedPlanPrimaryPlanDidChange)
        ) { _ in
            model.refreshPrimarySharedPlanCircles()
        }
        .task(id: sharedLocationInbox?.pending?.id) {
            await openPendingSharedLocation()
        }
        .onChange(of: selectedDay, initial: true) { _, day in
            if model.selectedDay != day {
                model.select(day: day)
            }
        }
        .onChange(of: model.selectedDay) { _, day in
            state.gpsSession?.venues = []
            state.gpsSession?.venueDay = nil
            if selectedDay != day {
                selectedDay = day
            }
        }
        .onChange(of: model.bookmarkError) { _, message in
            guard let message else { return }
            AppToast.showError(
                String(localized: "Could not save circle"),
                subtitle: message
            )
            model.dismissBookmarkError()
        }
        .onChange(of: model.sceneError) { _, message in
            guard let message else { return }
            AppToast.showError(
                String(localized: "Could not update map"),
                subtitle: message
            )
            model.dismissSceneError()
        }
        .alert("GPS works best outdoors", isPresented: $state.showsGPSLocationWarning) {
            Button("Use GPS Mode") {
                state.onboardingStore.markCompleted(.gpsLocationModeWarning)
                state.activateGPSLocationMode()
            }
            .accessibilityIdentifier("gps-location-warning-confirm")

            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "GPS locations may be inaccurate inside the venue, but can help you orient yourself outdoors."
            )
        }
        .sheet(item: $model.selection) { selection in
            CircleMapDetailSheet(
                selection: selection,
                bookmarks: model.favoriteBookmarks,
                dataSource: dataSource,
                eventNumber: model.eventNumber,
                mapID: model.selectedMapID,
                onPinDestination: {
                    model.pinSelectionAsDestination()
                },
                onOpenDetail: { circle, shouldExpandSheet in
                    model.select(circle: circle)
                    if shouldExpandSheet {
                        state.circleSheetDetent = .large
                    } else {
                        state.circleSheetDetent = .fraction(0.62)
                    }
                }
            )
            .presentationDetents(
                [.fraction(0.62), .large],
                selection: $state.circleSheetDetent
            )
            .presentationDragIndicator(.visible)
        }
        .onChange(of: model.selection?.id) {
            state.circleSheetDetent = .fraction(0.62)
            #if DEBUG
                if let detent = MapUITestingHooks.takeSheetDetent() {
                    state.circleSheetDetent = detent
                }
            #endif
        }
        .sheet(
            isPresented: $state.showsCurrentLocation,
            onDismiss: {
                guard state.opensWhereAmIAfterSheet else { return }
                state.opensWhereAmIAfterSheet = false
                state.presentManualLocationPicker()
            }
        ) {
            if let location = model.locatedUser {
                CurrentLocationSheet(
                    location: location,
                    eventNumber: model.eventNumber
                ) {
                    state.locationMode = .manual
                    state.opensWhereAmIAfterSheet = true
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(
            isPresented: $state.showsWhereAmI,
            onDismiss: {
                defer { state.locationBeforeManualPicker = nil }
                if let locatedUser = model.locatedUser,
                    locatedUser != state.locationBeforeManualPicker
                {
                    state.showsCurrentLocation = true
                }
            }
        ) {
            WhereAmIView(mapModel: model)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $state.showsDestinationPicker) {
            DestinationPickerView(mapModel: model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    /// The screen in SwiftUI, with `MapUIKitSwitch` off.
    private var swiftUIScreen: some View {
        ZStack(alignment: .topLeading) {
            MapCanvasLayer(state: state)

            if state.locationMode == .manual, state.isManualCompassEnabled {
                MapManualCompassLayer(state: state)
                    .mapCompassPlacement()
            }

            MapTopChrome(state: state, eventDaySelector: eventDaySelector)
                .mapTopChromePlacement()

            MapTrailingChrome(state: state)
                .mapTrailingChromePlacement()

            if state.requiresLocationPermissionRecovery {
                MapPermissionLayer(state: state, onOpenSettings: openSettings)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }
        }
    }

    private func openSettings() {
        openURL(URL(string: UIApplication.openSettingsURLString)!)
    }

    @MainActor
    private func openPendingSharedLocation() async {
        guard let sharedLocationInbox,
            let request = sharedLocationInbox.pending,
            request.location.eventNumber == model.eventNumber
        else {
            return
        }

        let location = request.location
        guard model.days.contains(where: { $0.dayIndex == location.sceneID.day }) else {
            sharedLocationInbox.fail(request.id, with: .locationUnavailable)
            return
        }

        if model.selectedDay != location.sceneID.day {
            model.select(day: location.sceneID.day)
        }
        if selectedDay != location.sceneID.day {
            selectedDay = location.sceneID.day
        }

        do {
            guard try await model.showSharedLocation(location) else {
                sharedLocationInbox.fail(request.id, with: .locationUnavailable)
                return
            }
            sharedLocationInbox.acknowledge(request.id)
        } catch is CancellationError {
            return
        } catch {
            sharedLocationInbox.fail(request.id, with: .locationUnavailable)
        }
    }

    private var sharedPlanCircleSignature: String {
        guard let sharedPlanStore else { return "" }
        return sharedPlanStore.plans.lazy.filter {
            $0.comiketNo == model.eventNumber && $0.lifecycle == .active
        }.map { plan in
            let circleIDs = plan.circleKeys.lazy.map(\.wcID).sorted().map(String.init)
                .joined(separator: ",")
            return "\(plan.id):\(plan.revision):\(circleIDs)"
        }.sorted().joined(separator: "|")
    }

    @MainActor
    private static func makeLocationService() -> WhereAmILocationService {
        #if DEBUG
            if let service = MapUITestingHooks.makeLocationService() {
                return service
            }
        #endif
        return WhereAmILocationService()
    }

    private static func mapCatalog(of dataSource: CirclemsDataSource) -> any MapCatalog {
        #if DEBUG
            MapUITestingHooks.mapCatalog(wrapping: dataSource.mapCatalog)
        #else
            dataSource.mapCatalog
        #endif
    }

    #if DEBUG
        /// `-cominavi-ui-testing-map-open`: opens the circle sheet as a search
        /// result does. A circle on another day first switches the map to that
        /// day; the sheet opens once that day's map is ready, so the campus,
        /// the day and the sheet agree. A failed map load opens nothing.
        private func openUITestingCircle() async {
            guard let dataSource,
                let location = await MapUITestingHooks.circleToOpen(in: dataSource)
            else { return }
            if model.selectedDay != location.day {
                // The launch flag's day is not saved as the remembered day.
                MapUITestingHooks.skipRemembering(day: location.day)
                model.select(day: location.day)
            }
            while model.phase != .ready || model.selectedDay != location.day {
                if case .failed = model.phase { return }
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
            }
            try? await model.open(location)
        }
    #endif
}

// MARK: - Layers

/// Where the Map screen's ZStack places each layer; `MapViewController`
/// places its islands with the same modifiers.
extension View {
    func mapCompassPlacement() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    func mapTopChromePlacement() -> some View {
        padding(.horizontal, MapChromeLayout.edgeInset)
            .safeAreaPadding(.top, Spacing.small)
    }

    func mapTrailingChromePlacement() -> some View {
        padding(.trailing, MapChromeLayout.edgeInset)
            .safeAreaPadding(.bottom, MapChromeLayout.edgeInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            // The UIKit compass beside these controls ignores the keyboard,
            // so the column must too or the row splits apart while typing.
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

/// The map, or its loading and failure states, under the chrome. The same
/// view in the SwiftUI screen and in `MapViewController`.
struct MapCanvasLayer: View {
    private static let currentLocationSheetHeight: CGFloat = 430

    let state: MapScreenState

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var model: MapScreenModel { state.model }

    var body: some View {
        content
            // The cached file or the bundled snapshot, before any
            // network: `ContentView` refreshes it at launch and on each
            // return to the foreground.
            .task(id: state.eventLayerComiketNo) {
                guard state.usesVectorMap else { return }
                EventLayerStore.shared.load(comiketNo: state.eventLayerComiketNo)
            }
            .onChange(of: state.eventLayer?.publishedAt) {
                // A new file may no longer hold the open features.
                state.selectedEventFeatureIDs.removeAll { state.eventLayer?.feature(id: $0) == nil }
            }
            .ignoresSafeArea()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                state.chromeFrames.map = $0
            }
    }

    /// On iPhone the location sheet covers the bottom of the map, so the
    /// map keeps the user above it. On iPad the sheet is a centered form
    /// sheet; a token 1 pt inset still asks the canvas to refocus.
    private var currentLocationMapBottomInset: CGFloat {
        guard state.showsCurrentLocation else { return 0 }
        return horizontalSizeClass == .regular ? 1 : Self.currentLocationSheetHeight
    }

    @ViewBuilder
    private var content: some View {
        ZStack {
            if let campus = model.campusScene {
                UnifiedBigSightMapView(
                    usesVectorBaseMap: state.usesVectorMap,
                    campus: campus,
                    scope: model.scope,
                    selectedMapID: model.selectedMapID,
                    selectedTableID: model.selection?.table.id,
                    circlePlacements: model.visibleCirclePlacements,
                    circleArtwork: model.visibleCircleArtwork,
                    searchMatches: state.isSearchHighlightActive ? model.searchMatches : [],
                    searchActive: state.isSearchHighlightActive,
                    genrePlacements: model.genrePlacements,
                    bookmarks: Array(model.favoriteBookmarks.values),
                    primarySharedPlanCircles: model.primarySharedPlanCircles,
                    locatedUser: model.locatedUser,
                    destination: model.destination,
                    locationFocusBottomInset: currentLocationMapBottomInset,
                    venueLevel: model.venueLevel,
                    openPartitions: TableRegistration.bundled(comiketNo: model.eventNumber)?.openPartitions ?? [],
                    eventLayer: state.eventLayer,
                    eventDay: state.eventLayerDay,
                    onSelectEventFeature: { ids in
                        state.selectedEventFeatureIDs = ids
                        if !ids.isEmpty { state.selectedFacility = nil }
                    },
                    onSelectVenueFacilities: { ids in
                        state.selectedVenueFacilityIDs = ids
                        if !ids.isEmpty { state.selectedFacility = nil }
                    },
                    onHiddenVenueFacilitiesChange: { state.hiddenVenueFacilityIDs = $0 },
                    onViewportChange: model.updateViewport,
                    onCameraRotationChange: { rotation in
                        state.mapRotation = rotation
                    },
                    onSelectVenue: model.select(mapID:),
                    onShowCampus: model.showCampus,
                    onSelectTable: model.select(table:preferredSubspace:),
                    onSelectLocatedUser: {
                        state.showsCurrentLocation = true
                    },
                    onSelectFacility: { facility in
                        state.selectedFacility = facility
                        if facility != nil {
                            // The callout sits where the keyboard would
                            // cover it, so close the search keyboard.
                            UIApplication.shared.sendAction(
                                #selector(UIResponder.resignFirstResponder),
                                to: nil, from: nil, for: nil
                            )
                        }
                    },
                    onLocate: { mapID, point, table, subspace in
                        state.activateManualLocationModeForMapPress()
                        if model.locateUser(
                            at: point,
                            nearest: table,
                            subspace: subspace,
                            mapID: mapID
                        ) != nil {
                            state.showsCurrentLocation = true
                        }
                    },
                    overviewChromeInsets: state.chromeFrames.viewportInsets,
                    chromeObstacles: state.chromeFrames.obstacles
                )
                // The map reads the mode when it is created, so a catalog
                // with the other mode gets a new map.
                .id(state.usesVectorMap)
                .allowsHitTesting(model.phase == .ready)
            } else if let scene = model.scene {
                InteractiveMapCanvas(
                    scene: scene,
                    selectedTableID: model.selection?.table.id,
                    circlePlacements: model.visibleCirclePlacements,
                    circleArtwork: model.visibleCircleArtwork,
                    searchMatches: state.isSearchHighlightActive
                        ? model.searchMatches.filter { $0.mapID == scene.id.mapID }
                        : [],
                    searchActive: state.isSearchHighlightActive,
                    genrePlacements: model.genrePlacements,
                    bookmarks: Array(model.favoriteBookmarks.values),
                    primarySharedPlanCircles: model.primarySharedPlanCircles,
                    locatedUser: model.locatedUser,
                    locationFocusBottomInset: currentLocationMapBottomInset,
                    onViewportChange: model.updateViewport,
                    onCameraRotationChange: { rotation in
                        state.mapRotation = rotation
                    },
                    onSelect: model.select(table:preferredSubspace:),
                    onSelectLocatedUser: {
                        state.showsCurrentLocation = true
                    },
                    onLocate: { point, table, subspace in
                        state.activateManualLocationModeForMapPress()
                        if model.locateUser(
                            at: point,
                            nearest: table,
                            subspace: subspace
                        ) != nil {
                            state.showsCurrentLocation = true
                        }
                    }
                )
                .allowsHitTesting(model.phase == .ready)
            } else if case .failed(let message) = model.phase {
                ContentUnavailableView {
                    LucideLabel("Map unavailable", icon: "map.fill")
                } description: {
                    Text(message)
                } actions: {
                    Button {
                        model.load()
                    } label: {
                        LucideLabel("Try Again", icon: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("map-retry-button")
                }
            } else {
                MapLoadingView(
                    message: model.scope == .campus ? "Loading campus…" : "Loading venue…"
                )
            }

        }
    }
}

/// The compass drawn over the map in manual mode, at most 280 pt.
struct MapManualCompassLayer: View {
    let state: MapScreenState

    var body: some View {
        ManualCompassOverlay(
            headingDegrees: state.locationService.headingDegrees,
            mapRotation: state.mapRotation
        )
        .frame(maxWidth: 280, maxHeight: 280)
    }
}

/// The day banner, the hall and tool row, and search, at the top.
struct MapTopChrome: View {
    let state: MapScreenState
    let eventDaySelector: CatalogEventDayBanner?

    private var model: MapScreenModel { state.model }

    var body: some View {
        MapControlPanel(
            model: model,
            eventDaySelector: eventDaySelector,
            onGoToSpace: {
                state.showsDestinationPicker = true
            },
            onSelectorsFrameChange: { state.chromeFrames.selectors = $0 }
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            state.chromeFrames.panel = $0
        }
    }
}

/// The legend, the callouts, the level switcher and the location buttons,
/// in the bottom trailing corner.
struct MapTrailingChrome: View {
    let state: MapScreenState

    private var model: MapScreenModel { state.model }

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .trailing, spacing: Spacing.small) {
            MapTrailingCallouts(state: state)

            VStack(alignment: .trailing, spacing: Spacing.small) {
                // Every level, whatever part of the venue is on screen, so
                // no hall is ever out of reach (cominavi/cominavi#70
                // decision 7). Only the vector map has levels.
                if model.showsLevelControl, model.campusScene != nil {
                    MapLevelSwitcher(selectedLevel: model.venueLevel) { level in
                        model.select(level: level)
                    }
                }

                MapLocationControls(
                    location: model.locatedUser,
                    destination: model.destination,
                    eventNumber: model.eventNumber,
                    mode: state.locationMode,
                    isManualCompassEnabled: state.isManualCompassEnabled,
                    onLocate: state.locateOrRecenter,
                    onSetLocation: state.presentManualLocationPicker,
                    onSelectManualMode: state.selectManualLocationMode,
                    onSelectGPSMode: state.requestGPSLocationMode,
                    onToggleManualCompass: {
                        state.isManualCompassEnabled.toggle()
                    },
                    onFindTable: {
                        state.showsDestinationPicker = true
                    },
                    onClearDestination: {
                        model.clearDestination()
                    }
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    state.chromeFrames.locationControls = $0
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                state.chromeFrames.belowCallouts = $0
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            state.chromeFrames.trailingColumn = $0
        }
    }
}

/// The genre legend and the open callouts at the top of the trailing
/// column, above the level switcher and the location buttons. Several
/// views, not one stack: the column's own spacing goes between them.
struct MapTrailingCallouts: View {
    let state: MapScreenState

    private var model: MapScreenModel { state.model }

    var body: some View {
        @Bindable var state = state
        if model.phase == .ready, model.scope == .venue, model.showsGenreOverlay {
            MapLegendView(
                genrePlacements: model.genrePlacements,
                isExpanded: $state.isMapLegendExpanded
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                state.chromeFrames.legend = $0
            }
        }

        if let facility = state.selectedFacility, model.phase == .ready {
            MapFacilityCallout(facility: facility) {
                state.selectedFacility = nil
            }
        }

        if !state.selectedVenueFacilityIDs.isEmpty, model.phase == .ready {
            let details = state.selectedVenueFacilities
            if !details.isEmpty {
                MapEventFeatureCallout(
                    details: details,
                    maxHeight: state.chromeFrames.calloutMaxHeight(
                        showsLegend: model.scope == .venue && model.showsGenreOverlay
                    )
                ) {
                    state.selectedVenueFacilityIDs = []
                }
            }
        }

        if !state.selectedEventFeatureIDs.isEmpty, model.phase == .ready {
            // Rechecked as the clock passes a time window, like the
            // map: a detail shows only while its feature draws.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let details = state.selectedEventFeatures(at: context.date)
                if !details.isEmpty {
                    MapEventFeatureCallout(
                        details: details,
                        maxHeight: state.chromeFrames.calloutMaxHeight(
                            showsLegend: model.scope == .venue && model.showsGenreOverlay
                        )
                    ) {
                        state.selectedEventFeatureIDs = []
                    }
                }
            }
        }
    }
}

/// What GPS mode shows when location access is off.
struct MapPermissionLayer: View {
    let state: MapScreenState
    let onOpenSettings: () -> Void

    var body: some View {
        LocationPermissionRecoveryOverlay(
            onOpenSettings: onOpenSettings,
            onUseManualMode: {
                state.presentManualLocationPicker()
            }
        )
    }
}

private struct MapControlPanel: View {
    /// Width of the leading control column on iPad and other regular-width
    /// layouts; the map stays visible beside it instead of under a full-width
    /// bar.
    private static let regularColumnWidth: CGFloat = 380

    let model: MapScreenModel
    let eventDaySelector: CatalogEventDayBanner?
    let onGoToSpace: () -> Void
    /// Reports the global frame of the banner and selector rows, without the
    /// search panel below them.
    var onSelectorsFrameChange: (CGRect) -> Void = { _ in }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            selectors
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    onSelectorsFrameChange($0)
                }
            if model.isSearchPresented {
                MapSearchField(model: model, onGoToSpace: onGoToSpace)
            }
        }
        .frame(
            maxWidth: horizontalSizeClass == .regular ? Self.regularColumnWidth : .infinity,
            alignment: .leading
        )
    }

    /// One row in iPhone landscape, where the day selector, with every
    /// status, and the map tools fit side by side; two rows otherwise (iPhone
    /// portrait, iPad). The tools are the same in every scope and the day
    /// selector never drops a status, so opening a hall does not reflow the
    /// chrome or change what the day selector shows.
    ///
    /// The choice comes from the size classes, not from `ViewThatFits`. On
    /// iOS 27 a `ViewThatFits` around this bar, which holds menus and its own
    /// row-or-column choice, measured its variants without end and kept the
    /// main thread busy on launch.
    @ViewBuilder
    private var selectors: some View {
        if horizontalSizeClass == .compact, verticalSizeClass == .compact {
            singleRowSelectors
        } else {
            stackedSelectors
        }
    }

    private var singleRowSelectors: some View {
        HStack(alignment: .center, spacing: Spacing.small) {
            if let eventDaySelector {
                eventDaySelector
                    // Two statuses at most: "Past event" and "Demo".
                    .style(.inline(statusLimit: 2))
                    .fixedSize(horizontal: true, vertical: false)
            }
            MapSelectorBar(model: model)
        }
    }

    private var stackedSelectors: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            if let eventDaySelector {
                // Every row of the stack shares the leading and trailing
                // edges of the column.
                eventDaySelector
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            MapSelectorBar(model: model)
        }
    }
}

/// The name and one line about a facility the user tapped on the map.
private struct MapFacilityCallout: View {
    let facility: BigSightFacilityLocation
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.medium) {
            if let assetName = facility.kind.icon.assetName {
                Image(assetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: IconSize.row, height: IconSize.row)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(verbatim: facility.name)
                    .font(.control)
                    .foregroundStyle(.primary)
                Text(verbatim: facility.summary)
                    .font(.meta)
                    .foregroundStyle(.secondary)
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("map-facility-callout")

            Button(action: onClose) {
                LucideIcon("xmark", size: IconSize.caption)
                    .foregroundStyle(.secondary)
                    .minimumHitArea()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("map-facility-callout-close")
        }
        .padding(.leading, Spacing.large)
        .padding(.vertical, Spacing.small)
        .frame(maxWidth: ReadableWidth.floatingCard)
        .clipShape(.rect(cornerRadius: Radius.panel, style: .continuous))
        .mapChromeSurface(.panel)
    }
}

private struct MapLocationControls: View {
    let location: LocatedMapUser?
    let destination: MapDestination?
    let eventNumber: Int
    let mode: MapLocationMode
    let isManualCompassEnabled: Bool
    let onLocate: () -> Void
    let onSetLocation: () -> Void
    let onSelectManualMode: () -> Void
    let onSelectGPSMode: () -> Void
    let onToggleManualCompass: () -> Void
    let onFindTable: () -> Void
    let onClearDestination: () -> Void

    @State private var copiedDestination = false
    @State private var showsDestinationActions = false
    @Environment(\.appHapticFeedback) private var hapticFeedback

    var body: some View {
        HStack(spacing: MapChromeLayout.controlSpacing) {
            // A tap shows or finds the user's position; touch and hold opens
            // the location options.
            Menu {
                Picker("Location Mode", selection: modeSelection) {
                    ForEach([MapLocationMode.manual, .gps], id: \.self) { option in
                        LucideLabel(resource: option.title, icon: option.icon)
                            .tag(option)
                            .accessibilityIdentifier(
                                option == .manual ? "location-mode-manual" : "location-mode-gps"
                            )
                    }
                }
                .pickerStyle(.inline)

                Section {
                    if mode == .manual {
                        Toggle(isOn: compassSelection) {
                            LucideLabel("Show Compass Overlay", icon: "safari")
                        }
                        .accessibilityIdentifier("manual-compass-overlay-toggle")
                    }

                    Button {
                        onSetLocation()
                    } label: {
                        LucideLabel("Set My Location…", icon: "location.viewfinder")
                    }
                    .accessibilityIdentifier("location-set-manually")
                }
            } label: {
                MapLocationControlIcon(
                    icon: "location.viewfinder",
                    isActive: location != nil || mode == .gps
                )
            } primaryAction: {
                onLocate()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(whereAmILabel)
            .accessibilityValue(Text(mode.title))
            .accessibilityHint("Shows your location. Touch and hold for location options.")
            .accessibilityIdentifier(
                location == nil ? "where-am-i-button" : "current-location-button"
            )

            // The pin only appears once a space is pinned; search and the
            // Go to Space flow are the ways to pin one.
            if let destination {
                Button {
                    showsDestinationActions = true
                } label: {
                    destinationIcon
                }
                .buttonStyle(.plain)
                .accessibilityLabel(destinationLabel)
                .accessibilityHint(destinationHint)
                .accessibilityIdentifier("find-table-button")
                .confirmationDialog(
                    destinationLabel,
                    isPresented: $showsDestinationActions,
                    titleVisibility: .visible
                ) {
                    Button {
                        onFindTable()
                    } label: {
                        LucideLabel("Go to Another Space", icon: "mappin.and.ellipse")
                    }

                    Divider()

                    Button {
                        copy(destination)
                    } label: {
                        LucideLabel("Copy circle location", icon: "doc.on.doc")
                    }
                    .accessibilityIdentifier("copy-destination-button")

                    Button(role: .destructive) {
                        onClearDestination()
                    } label: {
                        LucideLabel("Clear destination", icon: "xmark")
                    }
                    .accessibilityIdentifier("clear-destination-button")
                }
            }
        }
        .onChange(of: destination?.selectedAt) {
            copiedDestination = false
        }
    }

    private var modeSelection: Binding<MapLocationMode> {
        Binding(
            get: { mode },
            set: { newMode in
                switch newMode {
                case .manual: onSelectManualMode()
                case .gps: onSelectGPSMode()
                }
            }
        )
    }

    private var compassSelection: Binding<Bool> {
        Binding(
            get: { isManualCompassEnabled },
            set: { isEnabled in
                if isEnabled != isManualCompassEnabled {
                    onToggleManualCompass()
                }
            }
        )
    }

    private var whereAmILabel: String {
        location.map { String(localized: "You are near \($0.spaceCode)") }
            ?? String(localized: "Where am I?")
    }

    private var destinationLabel: String {
        destination.map { String(localized: "Destination \($0.address.formatted(.short))") }
            ?? String(localized: "Go to Space")
    }

    private var destinationIcon: some View {
        MapLocationControlIcon(
            icon: copiedDestination ? "checkmark" : "mappin.and.ellipse",
            isActive: destination != nil
        )
    }

    private var destinationHint: String {
        String(localized: "Shows actions for the pinned space")
    }

    private func copy(_ destination: MapDestination) {
        let shared = SharedComiketLocation(
            eventNumber: eventNumber,
            sceneID: destination.sceneID,
            tableID: destination.tableID,
            subspace: destination.subspace
        )
        UIPasteboard.general.string =
            shared?.clipboardText(
                locationText: destination.canonicalLocationText
            ) ?? destination.canonicalLocationText
        copiedDestination = true
        hapticFeedback?.play(.copyConfirmation)
    }
}

private struct ManualCompassOverlay: View {
    let headingDegrees: Double?
    let mapRotation: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.blue.opacity(0.34), lineWidth: 8)

            LucideIcon("location.north.fill", size: 104)
                .foregroundStyle(Color.blue.opacity(0.48))
                .rotationEffect(.radians(pointerRotation))
                .opacity(headingDegrees == nil ? 0.18 : 1)
        }
        .padding(8)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Compass overlay")
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("manual-compass-overlay")
    }

    private var accessibilityValue: String {
        guard let headingDegrees else {
            return String(localized: "Waiting for compass heading")
        }
        return "\(Int(headingDegrees.rounded()))°"
    }

    private var pointerRotation: CGFloat {
        guard let headingDegrees else { return 0 }
        return MapCameraMath.headingIndicatorRotation(
            headingDegrees: headingDegrees,
            mapRotation: mapRotation
        )
    }
}

private struct LocationPermissionRecoveryOverlay: View {
    let onOpenSettings: () -> Void
    let onUseManualMode: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(spacing: Spacing.large) {
                LucideIcon("location.slash", size: IconSize.hero)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                VStack(spacing: Spacing.small) {
                    Text("Location Access Is Off")
                        .font(.rowTitle)
                        .accessibilityAddTraits(.isHeader)

                    Text(
                        "Turn on location access in Settings to use GPS Mode, or continue in Manual Mode."
                    )
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .wrapsFully()

                VStack(spacing: Spacing.medium) {
                    Button("Open Settings", action: onOpenSettings)
                        .buttonStyle(.primaryAction)
                        .accessibilityIdentifier("gps-location-permission-settings")

                    Button("Manual Mode", action: onUseManualMode)
                        .buttonStyle(.secondaryAction)
                        .accessibilityIdentifier("gps-location-permission-manual")
                }
            }
            .padding(Spacing.xxLarge)
            .frame(maxWidth: ReadableWidth.floatingCard)
            .mapChromeSurface(.panel)
            // Floating map chrome is the one place where a shadow is allowed.
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .padding(Spacing.xxLarge)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("gps-location-permission-recovery")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MapLocationControlIcon: View {
    let icon: String
    let isActive: Bool

    var body: some View {
        MapChromeIconLabel(icon: icon, isActive: isActive)
    }
}

private struct MapSelectorBar: View {
    let model: MapScreenModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The hall selector and the tools share a row up to XXXL; hall names
        // are short ("West 1–2", "東7ホール"), so they fit beside two 44 pt
        // tools. At accessibility sizes, the selector takes its own
        // full-width row and the tools move to the row below, so the hall
        // name does not truncate. This is a fixed choice, not a
        // `ViewThatFits`: see `MapControlPanel.selectors`.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.small) {
                venueMenu
                HStack(spacing: Spacing.small) {
                    Spacer(minLength: 0)
                    tools
                }
            }
        } else {
            HStack(spacing: Spacing.small) {
                venueMenu
                Spacer(minLength: 0)
                tools
            }
        }
    }

    private var venueMenu: some View {
        Menu {
            // Toggles, not an inline picker: a picker row drops the second
            // text of its label, and a toggle still shows the checkmark.
            Toggle(isOn: venueBinding(nil)) {
                Text("Campus")
            }

            ForEach(model.halls, id: \.id) { hall in
                // A menu shows the second text of an item label as its
                // caption. The catalog code stays as that caption, so it can
                // be matched against printed catalogs and signs.
                Toggle(isOn: venueBinding(hall.externalMapId)) {
                    Text(verbatim: BigSightVenue.localizedHallName(for: hall))
                    Text(verbatim: hall.name)
                }
                .accessibilityLabel(Text(verbatim: BigSightVenue.localizedHallName(for: hall)))
            }
        } label: {
            SelectorLabel(
                title: selectedHallName,
                systemImage: "building.2"
            )
        }
        .accessibilityIdentifier("map-venue-selector")
    }

    /// Search in every scope. The genre overlay exists only inside a hall,
    /// so its button shows only there. A disabled glass
    /// circle on the campus read as a faint gap in the row. The HStack keeps
    /// one `Spacing.small` gap between the buttons that show.
    private var tools: some View {
        HStack(spacing: Spacing.small) {
            if isGenreOverlayAvailable {
                Button {
                    model.toggleGenreOverlay()
                } label: {
                    MapChromeIconLabel(icon: "paintbrush", isActive: model.showsGenreOverlay)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    model.showsGenreOverlay ? "Hide genre overlay" : "Show genre overlay"
                )
                .accessibilityIdentifier("map-genre-button")
            }

            Button {
                model.setSearchPresented(!model.isSearchPresented)
            } label: {
                MapChromeIconLabel(icon: model.isSearchPresented ? "xmark" : "magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isSearchPresented ? "Close map search" : "Search circles")
            .accessibilityIdentifier("map-search-button")
        }
    }

    private var isGenreOverlayAvailable: Bool {
        model.scope == .venue
    }

    private var selectedHallName: String {
        guard model.scope == .venue else { return String(localized: "Campus") }
        return model.halls.first(where: { $0.externalMapId == model.selectedMapID })
            .map(BigSightVenue.localizedHallName(for:))
            ?? String(localized: "Venue")
    }

    /// The checkmark state of one area in the menu. `nil` represents the
    /// campus overview; a map ID selects that hall. Turning on an area selects
    /// it; turning off the current area does nothing.
    private func venueBinding(_ mapID: Int?) -> Binding<Bool> {
        Binding(
            get: { (model.scope == .venue ? model.selectedMapID : nil) == mapID },
            set: { isOn in
                guard isOn else { return }
                if let mapID {
                    model.select(mapID: mapID)
                } else {
                    model.showCampus()
                }
            }
        )
    }

}

struct MapSearchField: View {
    let model: MapScreenModel
    let onGoToSpace: () -> Void
    @State private var text = ""
    @State private var showsResults = true
    @FocusState private var isFocused: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        VStack(spacing: Spacing.small) {
            HStack(spacing: Spacing.small) {
                LucideIcon("magnifyingglass", size: IconSize.inline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                // A short prompt fits on one line in every language at
                // XXXL; a cut-off example code helped no one.
                TextField("Circle, creator, or space", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .submitLabel(.search)
                    .accessibilityLabel("Search circles")
                    .accessibilityHint("Search circle names, creators, or space codes on every day")
                    .accessibilityIdentifier("map-search-field")

                if model.isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else if hasQuery, model.searchResultCount > 0 {
                    // No count for zero results: the empty message below
                    // already says so.
                    Text("^[\(model.searchResultCount) circle](inflect: true)")
                        .font(.badge.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .singleLineToken()
                        .accessibilityLabel("\(model.searchResultCount) matching circles")
                        .accessibilityIdentifier("map-search-summary")
                }

                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        LucideIcon("xmark.circle.fill", size: IconSize.inline)
                            .foregroundStyle(.secondary)
                            .minimumHitArea()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("map-search-clear")
                }
            }
            .padding(.leading, Spacing.medium)
            // The clear button draws its own 44 pt target to the edge.
            .padding(.trailing, text.isEmpty ? Spacing.medium : 0)
            .frame(minHeight: HitArea.minimum)
            .mapChromeSurface(.capsule)

            if showsResults, hasQuery, !model.isSearching || model.searchResultCount > 0 {
                MapSearchResultsList(model: model) { result in
                    isFocused = false
                    showsResults = false
                    model.select(result)
                }
                .frame(maxHeight: horizontalSizeClass == .regular ? 480 : 280)
                .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                isFocused = false
                onGoToSpace()
            } label: {
                Label {
                    Text("Go to a space by block and number")
                        .multilineTextAlignment(.leading)
                        .wrapsFully()
                } icon: {
                    LucideIcon("mappin.and.ellipse", size: IconSize.inline)
                        .accessibilityHidden(true)
                }
                .font(.control)
                .foregroundStyle(.primary)
                .padding(.horizontal, Spacing.large)
                .padding(.vertical, Spacing.small)
                .frame(maxWidth: .infinity, minHeight: HitArea.minimum)
                .mapChromeSurface(.capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Choose the event day, block letter, and space number")
            .accessibilityIdentifier("map-go-to-space-button")
        }
        .onAppear {
            text = model.searchQuery
            isFocused = true
        }
        .onChange(of: text) { _, value in
            showsResults = true
            model.updateSearchQuery(value)
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                showsResults = true
            }
        }
    }

    private var hasQuery: Bool {
        !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Search results for every event day, current day first. A tap opens the
/// circle on the map, switching day and hall when needed.
private struct MapSearchResultsList: View {
    let model: MapScreenModel
    let onSelect: (MapScreenModel.SearchResult) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if let emptyMessage {
                    Text(emptyMessage)
                        .font(.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .wrapsFully()
                        .padding(.horizontal, Spacing.large)
                        .padding(.vertical, Spacing.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("map-search-empty")
                }

                ForEach(model.searchResultGroups) { group in
                    Section {
                        ForEach(group.results) { result in
                            MapSearchResultRow(result: result, otherLevel: model.otherLevel(of: result)) {
                                onSelect(result)
                            }
                            if result.id != group.results.last?.id {
                                Divider()
                                    .padding(.leading, Spacing.large)
                            }
                        }
                    } header: {
                        Text("Day \(group.day)")
                            .font(.meta.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Spacing.large)
                            .padding(.vertical, Spacing.xSmall)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.regularMaterial)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .padding(.vertical, Spacing.xSmall)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
        .clipShape(.rect(cornerRadius: Radius.panel, style: .continuous))
        .mapChromeSurface(.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search results")
        .accessibilityIdentifier("map-search-results")
    }

    /// Explains a day without matches. When other days have matches, it
    /// names the next one so the attendee knows where the circles are.
    private var emptyMessage: String? {
        let currentDay = model.selectedDay
        guard model.searchResultGroups.first?.day != currentDay else { return nil }
        guard let otherDay = model.searchResultGroups.first else {
            return String(localized: "No circles match this search")
        }
        return String(
            localized:
                "No circles on Day \(currentDay) · \(otherDay.results.count) on Day \(otherDay.day)"
        )
    }
}

private struct MapSearchResultRow: View {
    let result: MapScreenModel.SearchResult
    /// The result's level when the map shows another one. A tap changes to
    /// it; until then the row says where the circle is.
    var otherLevel: Int? = nil
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    // At accessibility sizes the address moves below the
                    // names, so the circle name keeps the full row width.
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        names
                        address
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                        names
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                        address
                    }
                }
            }
            .padding(.horizontal, Spacing.large)
            .padding(.vertical, Spacing.small)
            .frame(maxWidth: .infinity, minHeight: HitArea.minimum, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The button is already one element. A label on it, with no extra
        // accessibility container, keeps VoiceOver from finding a second
        // copy of the row.
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Shows this circle on the map")
        .accessibilityIdentifier("map-search-result-\(result.id)")
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            Text(verbatim: displayName)
                .font(.rowTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)

            if !result.penName.isEmpty {
                // Data, one line: the circle name above identifies the row.
                Text(verbatim: result.penName)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var address: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
            Text(verbatim: result.address.displayText(.short))
                .font(.spaceCode)
                .foregroundStyle(.secondary)
                .singleLineToken()
            if let otherLevel {
                StatusBadge(Text(verbatim: VenueLevels.name(otherLevel)))
                    .accessibilityIdentifier("map-search-result-level-\(otherLevel)")
            }
        }
    }

    private var displayName: String {
        result.circleName.isEmpty ? String(localized: "No circle assigned") : result.circleName
    }

    /// The same short address as the visible text, and the level when the
    /// map shows another one.
    private var accessibilityLabel: String {
        [displayName, result.penName, result.address.formatted(.short), otherLevel.map(VenueLevels.accessibilityName) ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// The level switcher of the vector map: 4F, 2F and 1F stacked as the
/// floors are, the shown level filled. A custom control in the map chrome's
/// own surface, one VoiceOver button per level.
private struct MapLevelSwitcher: View {
    let selectedLevel: Int
    let onSelect: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(VenueLevels.switcherOrder, id: \.self) { level in
                let isSelected = level == selectedLevel
                Button {
                    onSelect(level)
                } label: {
                    Text(verbatim: VenueLevels.name(level))
                        .font(.control.monospacedDigit())
                        // The capsule keeps the map controls' fixed 44 pt
                        // width, so the text stops growing at XXXL.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(isSelected ? Color.onAccentFill : Color.primary)
                        .frame(width: HitArea.minimum, height: HitArea.minimum)
                        .background {
                            if isSelected {
                                // Inset by 4 pt, concentric with the 44 pt capsule.
                                Circle()
                                    .fill(Color.accentFill)
                                    .padding(Spacing.xSmall)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // The text stops growing at XXXL: a long press shows it
                // large at the accessibility sizes.
                .accessibilityShowsLargeContentViewer {
                    Text(verbatim: VenueLevels.name(level))
                }
                .accessibilityLabel(VenueLevels.accessibilityName(level))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("map-level-\(level)")
            }
        }
        .mapChromeSurface(.capsule)
        .sensoryFeedback(.selection, trigger: selectedLevel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Floor", comment: "VoiceOver name of the map's level switcher"))
        .accessibilityIdentifier("map-level-switcher")
    }
}

private struct SelectorLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: Spacing.small) {
            LucideIcon(systemImage, size: IconSize.inline)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            // Single-line chrome: the bar gives the selector its own row
            // before the name would truncate.
            Text(verbatim: title)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .font(.control)
        .padding(.horizontal, Spacing.medium)
        .frame(minHeight: HitArea.minimum)
        .mapChromeSurface(.capsule)
        .contentShape(.capsule)
        .accessibilityElement(children: .combine)
    }
}

private struct MapLoadingView: View {
    let message: LocalizedStringResource

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MapCompassNeedle: View {
    let isGridAligned: Bool

    var body: some View {
        ZStack {
            MapCompassNeedleHalf(pointsNorth: true)
                .fill(.red)

            MapCompassNeedleHalf(pointsNorth: false)
                .fill(isGridAligned ? Color.accentColor : .primary.opacity(0.72))

            Circle()
                .fill(.background)
                .frame(width: 4, height: 4)
        }
        .frame(width: 20, height: 28)
    }
}

private struct MapCompassNeedleHalf: Shape {
    let pointsNorth: Bool

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: pointsNorth ? CGPoint(x: rect.midX, y: rect.minY) : center)
        path.addLine(to: CGPoint(x: rect.midX - 4.5, y: rect.midY))
        path.addLine(to: pointsNorth ? center : CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX + 4.5, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

private struct MapTransformGestureState: Equatable {
    var magnification: CGFloat = 1
    var magnificationAnchor: CGPoint = .zero
    var rotation: CGFloat = 0
    var rotationAnchor: CGPoint = .zero
}

private struct InteractiveMapCanvas: View {
    let scene: CatalogMapScene
    let selectedTableID: CatalogMapTable.ID?
    let circlePlacements: [CatalogMapCirclePlacement]
    let circleArtwork: [Int: CGImage]
    let searchMatches: [CatalogMapSearchMatch]
    let searchActive: Bool
    let genrePlacements: [CatalogMapGenrePlacement]
    let bookmarks: [MapBookmark]
    let primarySharedPlanCircles: [CatalogBookmarkLocation]
    let locatedUser: LocatedMapUser?
    let locationFocusBottomInset: CGFloat
    let onViewportChange: (CatalogMapViewport) -> Void
    let onCameraRotationChange: (CGFloat) -> Void
    let onSelect: (CatalogMapTable, Int) -> Void
    let onSelectLocatedUser: () -> Void
    let onLocate: (CGPoint, CatalogMapTable, Int) -> Void
    private let placementsByTable: [CatalogMapTable.ID: [CatalogMapCirclePlacement]]
    private let searchMatchesByTable: [CatalogMapTable.ID: [CatalogMapSearchMatch]]
    private let genresByTable: [CatalogMapTable.ID: [CatalogMapGenrePlacement]]
    private let bookmarksByTable: [CatalogMapTable.ID: [MapBookmark]]
    private let primarySharedPlanCirclesByTable:
        [CatalogMapTable.ID: [CatalogBookmarkLocation]]

    @State private var camera = MapCamera()
    @State private var hasAppliedInitialCamera = false
    @State private var longPressFeedback = 0
    @State private var didTriggerLongPress = false
    @State private var pendingLongPressUntil = Date.distantPast
    @State private var suppressTapUntil = Date.distantPast
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var transformGestureState = MapTransformGestureState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(
        scene: CatalogMapScene,
        selectedTableID: CatalogMapTable.ID?,
        circlePlacements: [CatalogMapCirclePlacement],
        circleArtwork: [Int: CGImage],
        searchMatches: [CatalogMapSearchMatch],
        searchActive: Bool,
        genrePlacements: [CatalogMapGenrePlacement],
        bookmarks: [MapBookmark],
        primarySharedPlanCircles: [CatalogBookmarkLocation],
        locatedUser: LocatedMapUser?,
        locationFocusBottomInset: CGFloat,
        onViewportChange: @escaping (CatalogMapViewport) -> Void,
        onCameraRotationChange: @escaping (CGFloat) -> Void,
        onSelect: @escaping (CatalogMapTable, Int) -> Void,
        onSelectLocatedUser: @escaping () -> Void,
        onLocate: @escaping (CGPoint, CatalogMapTable, Int) -> Void
    ) {
        self.scene = scene
        self.selectedTableID = selectedTableID
        self.circlePlacements = circlePlacements
        self.circleArtwork = circleArtwork
        self.searchMatches = searchMatches
        self.searchActive = searchActive
        self.genrePlacements = genrePlacements
        self.bookmarks = bookmarks
        self.primarySharedPlanCircles = primarySharedPlanCircles
        self.locatedUser = locatedUser
        self.locationFocusBottomInset = locationFocusBottomInset
        self.onViewportChange = onViewportChange
        self.onCameraRotationChange = onCameraRotationChange
        self.onSelect = onSelect
        self.onSelectLocatedUser = onSelectLocatedUser
        self.onLocate = onLocate
        placementsByTable = Dictionary(grouping: circlePlacements, by: \.tableID)
        searchMatchesByTable = Dictionary(grouping: searchMatches, by: \.tableID)
        genresByTable = Dictionary(grouping: genrePlacements, by: \.tableID)
        bookmarksByTable = Dictionary(grouping: bookmarks, by: \.tableID)
        primarySharedPlanCirclesByTable = Dictionary(
            grouping: primarySharedPlanCircles,
            by: \.tableID
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let viewportSize = geometry.size
            let effectiveCamera = cameraApplyingActiveGestures(viewportSize: viewportSize)
            let transform = MapCameraMath.transform(
                camera: effectiveCamera,
                geometry: cameraGeometry(viewportSize: viewportSize)
            )
            let visibleRect = visibleMapRect(transform: transform, viewportSize: viewportSize)
            let renderedScale = fitScale(viewportSize: viewportSize) * effectiveCamera.zoom
            let committedTransform = MapCameraMath.transform(
                camera: camera,
                geometry: cameraGeometry(viewportSize: viewportSize)
            )
            let committedViewport = CatalogMapViewport(
                sceneID: scene.id,
                mapRect: visibleMapRect(transform: committedTransform, viewportSize: viewportSize),
                renderedScale: fitScale(viewportSize: viewportSize) * camera.zoom
            )
            Canvas(opaque: true, colorMode: .nonLinear) { context, size in
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .color(
                        colorScheme == .dark
                            ? Color(red: 0.055, green: 0.063, blue: 0.071)
                            : Color(white: 0.94)
                    )
                )
                context.concatenate(transform)

                let mapBounds = CGRect(origin: .zero, size: scene.size)
                context.fill(
                    Path(mapBounds),
                    with: .color(
                        colorScheme == .dark
                            ? Color(red: 0.105, green: 0.115, blue: 0.125)
                            : Color.white
                    )
                )
                if let artwork = scene.artwork {
                    context.draw(Image(decorative: artwork.image, scale: 1), in: mapBounds)
                    if colorScheme == .dark {
                        context.drawLayer { layer in
                            layer.blendMode = .difference
                            layer.fill(Path(mapBounds), with: .color(.white))
                        }
                        context.fill(Path(mapBounds), with: .color(.black.opacity(0.12)))
                    }
                }
                context.stroke(
                    Path(mapBounds),
                    with: .color(Color.primary.opacity(colorScheme == .dark ? 0.3 : 0.22)),
                    lineWidth: max(1 / renderedScale, 2)
                )

                for table in scene.tables where tableRect(table).intersects(visibleRect) {
                    draw(
                        table: table,
                        placements: placementsByTable[table.id] ?? [],
                        searchMatches: searchMatchesByTable[table.id] ?? [],
                        genres: genresByTable[table.id] ?? [],
                        bookmarks: bookmarksByTable[table.id] ?? [],
                        primarySharedPlanCircles: primarySharedPlanCirclesByTable[table.id] ?? [],
                        in: &context,
                        renderedScale: renderedScale,
                        usesAuthoredMap: scene.artwork != nil
                    )
                }

                if scene.artwork == nil {
                    drawBlockLabels(
                        in: &context, visibleRect: visibleRect, renderedScale: renderedScale)
                }
                if let locatedUser, locatedUser.sceneID == scene.id {
                    drawLocatedUser(locatedUser, in: &context, renderedScale: renderedScale)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("interactive-map-canvas")
            .accessibilityLabel("Interactive venue map")
            .accessibilityValue(
                accessibilityValue
            )
            .accessibilityHint(
                "Double-tap to inspect a table. Press and hold to set your location."
            )
            .accessibilityAction(named: Text("Set location at map center")) {
                locate(
                    at: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2),
                    transform: transform
                )
            }
            .contentShape(Rectangle())
            .highPriorityGesture(longPressGesture(transform: transform))
            .simultaneousGesture(panGesture(viewportSize: viewportSize))
            .simultaneousGesture(transformGesture(viewportSize: viewportSize))
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        let location = value.location
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(100))
                            if Date.now < pendingLongPressUntil {
                                pendingLongPressUntil = .distantPast
                                locate(at: location, transform: transform)
                                return
                            }
                            guard Date.now >= suppressTapUntil else { return }
                            if isLocatedUser(at: location, transform: transform) {
                                onSelectLocatedUser()
                                return
                            }
                            selectTable(at: location, transform: transform)
                        }
                    }
            )
            .sensoryFeedback(.success, trigger: longPressFeedback)
            .overlay(alignment: .bottomTrailing) {
                compassButton(viewportSize: viewportSize)
                    .padding(.trailing, MapChromeLayout.edgeInset)
                    .padding(.bottom, Spacing.large)
            }
            .onChange(of: committedViewport, initial: true) { _, viewport in
                onViewportChange(viewport)
            }
            .onChange(of: effectiveCamera.rotation, initial: true) { _, rotation in
                onCameraRotationChange(rotation)
            }
            .onAppear {
                guard !hasAppliedInitialCamera else { return }
                hasAppliedInitialCamera = true
                if let locatedUser, locatedUser.sceneID == scene.id {
                    focus(
                        on: locatedUser,
                        viewportSize: viewportSize,
                        safeAreaBottomInset: geometry.safeAreaInsets.bottom,
                        animated: false
                    )
                } else {
                    camera.zoom = initialZoom
                }
            }
            .onChange(of: locatedUser?.placedAt) {
                guard let locatedUser, locatedUser.sceneID == scene.id else { return }
                focus(
                    on: locatedUser,
                    viewportSize: viewportSize,
                    safeAreaBottomInset: geometry.safeAreaInsets.bottom,
                    animated: true
                )
            }
            .onChange(of: locationFocusBottomInset) {
                guard locationFocusBottomInset > 0,
                    let locatedUser,
                    locatedUser.sceneID == scene.id
                else { return }
                focus(
                    on: locatedUser,
                    viewportSize: viewportSize,
                    safeAreaBottomInset: geometry.safeAreaInsets.bottom,
                    animated: true
                )
            }
        }
        .onChange(of: scene.id) {
            camera = MapCamera(zoom: initialZoom)
        }
    }

    private var accessibilityValue: Text {
        if let locatedUser, locatedUser.sceneID == scene.id {
            let heading = locatedUser.headingDegrees.map { Int($0.rounded()) }
            if let heading {
                return Text(
                    accessibilityCameraValue(
                        "Zoom \(camera.zoom) times, user location \(locatedUser.spaceCode), heading \(heading) degrees"
                    ))
            }
            return Text(
                accessibilityCameraValue(
                    "Zoom \(camera.zoom) times, user location \(locatedUser.spaceCode)"
                ))
        }
        return Text(
            accessibilityCameraValue(
                    "Zoom \(camera.zoom) times, \(circleArtwork.count) circle images, \(bookmarks.count) favorites, \(primarySharedPlanCircles.count) primary plan circles"
            ))
    }

    private func accessibilityCameraValue(_ summary: String) -> String {
        #if DEBUG
            let bearing = MapCameraMath.normalizedRotation(camera.rotation) * 180 / .pi
            return summary
                + String(
                    format: ", camera offset %.1f %.1f, bearing %.1f degrees",
                    camera.translation.width,
                    camera.translation.height,
                    bearing
                )
        #else
            return summary
        #endif
    }

    private func locate(at screenPoint: CGPoint, transform: CGAffineTransform) {
        let rawPoint = screenPoint.applying(transform.inverted())
        let mapPoint = CGPoint(
            x: min(max(rawPoint.x, 0), scene.size.width),
            y: min(max(rawPoint.y, 0), scene.size.height)
        )
        guard let table = WhereAmIResolver.nearestTable(to: mapPoint, in: scene) else { return }
        let subspace = WhereAmIResolver.subspace(at: mapPoint, in: table, scene: scene)
        onLocate(mapPoint, table, subspace)
        longPressFeedback += 1
    }

    private func isLocatedUser(at screenPoint: CGPoint, transform: CGAffineTransform) -> Bool {
        guard let locatedUser, locatedUser.sceneID == scene.id else { return false }
        let markerPoint = locatedUser.point.applying(transform)
        return hypot(screenPoint.x - markerPoint.x, screenPoint.y - markerPoint.y) <= 28
    }

    private func panGesture(viewportSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragTranslation) { value, state, _ in
                guard !didTriggerLongPress,
                    hypot(value.translation.width, value.translation.height) >= 4
                else {
                    return
                }
                state = value.translation
            }
            .onChanged { value in
                if hypot(value.translation.width, value.translation.height) > 18 {
                    didTriggerLongPress = false
                }
            }
            .onEnded { value in
                let triggeredLongPress = didTriggerLongPress
                didTriggerLongPress = false
                guard !triggeredLongPress,
                    hypot(value.translation.width, value.translation.height) >= 4
                else {
                    return
                }
                let target = MapCameraMath.projectedPan(
                    from: camera,
                    translation: value.translation,
                    velocity: value.velocity,
                    geometry: cameraGeometry(viewportSize: viewportSize),
                    tuning: .venue
                )
                // An ease-out as long as the coast; the canvas has no frame
                // loop to run the exponential slowdown itself.
                let coast = MapPanInertia.coast(
                    release: CGVector(dx: value.velocity.width, dy: value.velocity.height)
                )
                withAnimation(.timingCurve(0.15, 0.75, 0.3, 1, duration: max(0.2, coast.duration))) {
                    camera = target
                }
            }
    }

    private func longPressGesture(transform: CGAffineTransform) -> some Gesture {
        LongPressGesture(minimumDuration: 0.55, maximumDistance: 18)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag) = value else { return }
                didTriggerLongPress = true
                suppressTapUntil = Date.now.addingTimeInterval(3)
                if let drag {
                    pendingLongPressUntil = .distantPast
                    locate(at: drag.location, transform: transform)
                } else {
                    pendingLongPressUntil = Date.now.addingTimeInterval(3)
                }
            }
    }

    private func transformGesture(viewportSize: CGSize) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.005)
            .simultaneously(with: RotateGesture(minimumAngleDelta: .degrees(0.25)))
            .updating($transformGestureState) { value, state, _ in
                if let magnification = value.first {
                    state.magnification = magnification.magnification
                    state.magnificationAnchor = magnification.startLocation
                }
                if let rotation = value.second {
                    state.rotation = rotation.rotation.radians
                    state.rotationAnchor = rotation.startLocation
                }
            }
            .onEnded { value in
                let center = CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
                let magnification = value.first?.magnification ?? 1
                let magnificationVelocity = value.first?.velocity ?? 0
                let rotation = value.second?.rotation.radians ?? 0
                let rotationVelocity = value.second?.velocity.radians ?? 0
                let projectedMagnification = MapCameraMath.projectedMagnification(
                    magnification,
                    velocity: magnificationVelocity,
                    tuning: .venue
                )
                let projectedRotation = MapCameraMath.projectedRotation(
                    rotation,
                    velocity: rotationVelocity,
                    tuning: .venue
                )
                let target = MapCameraMath.applyingGesture(
                    to: camera,
                    magnification: projectedMagnification,
                    magnificationAnchor: value.first?.startLocation ?? center,
                    rotation: projectedRotation,
                    rotationAnchor: value.second?.startLocation ?? center,
                    geometry: cameraGeometry(viewportSize: viewportSize),
                    tuning: .venue,
                    allowsRubberBand: false
                )
                withAnimation(.interpolatingSpring(duration: 0.34, bounce: 0.05)) {
                    camera = target
                }
            }
    }

    private func cameraApplyingActiveGestures(viewportSize: CGSize) -> MapCamera {
        MapCameraMath.applyingGesture(
            to: camera,
            pan: dragTranslation,
            magnification: transformGestureState.magnification,
            magnificationAnchor: transformGestureState.magnificationAnchor,
            rotation: transformGestureState.rotation,
            rotationAnchor: transformGestureState.rotationAnchor,
            geometry: cameraGeometry(viewportSize: viewportSize),
            tuning: .venue,
            allowsRubberBand: true
        )
    }

    private func compassButton(viewportSize: CGSize) -> some View {
        let gridAlignedRotation = BigSightCampusLayout.westHallGridAlignedCameraRotation
        let isNorth = MapCameraMath.isRotation(camera.rotation, alignedWith: 0)
        let isGridAligned = MapCameraMath.isRotation(
            camera.rotation,
            alignedWith: gridAlignedRotation
        )
        return Button {
            let targetRotation = MapCameraMath.compassTargetRotation(
                currentRotation: camera.rotation,
                gridAlignedRotation: gridAlignedRotation
            )
            let center = CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
            let target = MapCameraMath.applyingGesture(
                to: camera,
                magnificationAnchor: center,
                rotation: MapCameraMath.normalizedRotation(targetRotation - camera.rotation),
                rotationAnchor: center,
                geometry: cameraGeometry(viewportSize: viewportSize),
                tuning: .venue,
                allowsRubberBand: false
            )
            if reduceMotion {
                camera = target
            } else {
                withAnimation(.smooth(duration: 0.22)) {
                    camera = target
                }
            }
        } label: {
            MapCompassNeedle(isGridAligned: isGridAligned)
                .rotationEffect(
                    .radians(MapCameraMath.northIndicatorRotation(mapRotation: camera.rotation))
                )
                .frame(width: 30, height: 30)
                .frame(width: MapChromeLayout.controlSize, height: MapChromeLayout.controlSize)
                .mapChromeSurface(.circle)
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isNorth ? Text("Align map to venue grid") : Text("Reset map to north")
        )
        .accessibilityValue(isGridAligned ? Text("Grid aligned") : Text(""))
        .accessibilityIdentifier("map-compass-button")
    }

    private func draw(
        table: CatalogMapTable,
        placements: [CatalogMapCirclePlacement],
        searchMatches: [CatalogMapSearchMatch],
        genres: [CatalogMapGenrePlacement],
        bookmarks: [MapBookmark],
        primarySharedPlanCircles: [CatalogBookmarkLocation],
        in context: inout GraphicsContext,
        renderedScale: CGFloat,
        usesAuthoredMap: Bool
    ) {
        let rect = tableRect(table)
        let selected = selectedTableID == table.id
        let borderWidth = max(1 / renderedScale, selected ? 2.2 : 1.4)

        if !usesAuthoredMap || selected {
            context.fill(
                Path(rect),
                with: .color(
                    selected
                        ? Color.accentColor.opacity(0.28)
                        : tableColor(table.id.blockID).opacity(
                            searchActive && searchMatches.isEmpty ? 0.24 : 1)
                )
            )
        }

        for genre in genres {
            context.fill(
                Path(
                    subspaceRect(
                        tableRect: rect, orientation: table.orientation, subspace: genre.subspace)),
                with: .color(genreColor(genre.genreID).opacity(searchActive ? 0.10 : 0.42))
            )
        }

        for circle in primarySharedPlanCircles {
            let planRect = subspaceRect(
                tableRect: rect,
                orientation: table.orientation,
                subspace: circle.subspace
            )
            context.fill(Path(planRect), with: .color(Color.accentColor.opacity(0.48)))
            context.stroke(
                Path(planRect.insetBy(dx: 1.2, dy: 1.2)),
                with: .color(Color.accentColor),
                lineWidth: max(1.2 / renderedScale, 2)
            )
            if let marker = circle.planMarker {
                // The state as a glyph, never colour alone (§5.20).
                let side = min(planRect.width, planRect.height) * 0.7
                context.draw(
                    Image(systemName: marker.symbolName),
                    in: CGRect(
                        x: planRect.midX - side / 2,
                        y: planRect.midY - side / 2,
                        width: side,
                        height: side
                    )
                )
            }
        }

        for bookmark in bookmarks {
            let bookmarkRect = subspaceRect(
                tableRect: rect,
                orientation: table.orientation,
                subspace: bookmark.subspace
            )
            let color = bookmark.color.swiftUIColor
            context.fill(Path(bookmarkRect), with: .color(color.opacity(0.62)))
            context.stroke(
                Path(bookmarkRect.insetBy(dx: 1.2, dy: 1.2)),
                with: .color(color),
                lineWidth: max(1.2 / renderedScale, 2)
            )
        }

        for match in searchMatches {
            let matchRect = subspaceRect(
                tableRect: rect, orientation: table.orientation, subspace: match.subspace)
            context.fill(Path(matchRect), with: .color(Color.yellow.opacity(0.82)))
            context.stroke(
                Path(matchRect.insetBy(dx: 1.5, dy: 1.5)),
                with: .color(Color.orange),
                lineWidth: max(1 / renderedScale, 1.5)
            )
        }

        if renderedScale >= CatalogMapViewport.circleArtworkThreshold, !searchActive {
            for placement in placements {
                guard let image = circleArtwork[placement.circleID] else { continue }
                let target = subspaceRect(
                    tableRect: rect,
                    orientation: table.orientation,
                    subspace: placement.subspace
                )
                let geometry = CatalogCircleArtworkGeometry.fitting(
                    pixelSize: CGSize(width: image.width, height: image.height),
                    in: target.size,
                    orientation: table.orientation
                )
                context.drawLayer { layer in
                    layer.translateBy(x: target.midX, y: target.midY)
                    layer.rotate(by: .radians(geometry.rotation))
                    let imageRect = CGRect(
                        x: -geometry.imageSize.width / 2,
                        y: -geometry.imageSize.height / 2,
                        width: geometry.imageSize.width,
                        height: geometry.imageSize.height
                    )
                    layer.draw(
                        Image(decorative: image, scale: 1),
                        in: imageRect
                    )
                    let favoriteColor = bookmarks.first(where: {
                        $0.catalogCircleID == placement.circleID
                    })?.color.swiftUIColor
                    let planColor = primarySharedPlanCircles.contains(where: {
                        $0.catalogCircleID == placement.circleID
                    }) ? Color.accentColor : nil
                    if let markColor = favoriteColor ?? planColor {
                        let mark = CircleFavoriteMarkGeometry.rect(in: geometry.imageSize)
                            .offsetBy(dx: imageRect.minX, dy: imageRect.minY)
                        layer.fill(
                            Path(mark),
                            with: .color(markColor)
                        )
                    }
                }
            }
        }

        if !usesAuthoredMap || selected {
            context.stroke(
                Path(rect),
                with: .color(selected ? Color.accentColor : Color.primary.opacity(0.72)),
                lineWidth: borderWidth
            )
        }

        if !usesAuthoredMap {
            var divider = Path()
            switch table.orientation {
            case .aLeft, .aRight:
                divider.move(to: CGPoint(x: rect.midX, y: rect.minY))
                divider.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            case .aTop, .aBottom:
                divider.move(to: CGPoint(x: rect.minX, y: rect.midY))
                divider.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
            context.stroke(
                divider,
                with: .color(Color.primary.opacity(0.5)),
                lineWidth: max(0.7 / renderedScale, 0.8)
            )
        }

        guard !usesAuthoredMap, renderedScale >= 0.55 else { return }
        context.draw(
            Text("\(table.blockName)\(table.id.spaceNumber)")
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.78)),
            at: CGPoint(x: rect.midX, y: rect.midY),
            anchor: .center
        )
    }

    private func drawLocatedUser(
        _ user: LocatedMapUser,
        in context: inout GraphicsContext,
        renderedScale: CGFloat
    ) {
        let center = user.point
        let puckRadius = 9 / renderedScale
        let haloRadius = 15 / renderedScale

        context.fill(
            Path(
                ellipseIn: CGRect(
                    x: center.x - haloRadius,
                    y: center.y - haloRadius,
                    width: haloRadius * 2,
                    height: haloRadius * 2
                )),
            with: .color(Color.blue.opacity(0.18))
        )

        if let angle = user.mapHeadingRadians {
            let direction = CGVector(dx: sin(angle), dy: -cos(angle))
            let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
            let tipDistance = 26 / renderedScale
            let baseDistance = 5 / renderedScale
            let halfWidth = 7 / renderedScale
            var pointer = Path()
            pointer.move(
                to: CGPoint(
                    x: center.x + direction.dx * tipDistance,
                    y: center.y + direction.dy * tipDistance
                ))
            pointer.addLine(
                to: CGPoint(
                    x: center.x - direction.dx * baseDistance + perpendicular.dx * halfWidth,
                    y: center.y - direction.dy * baseDistance + perpendicular.dy * halfWidth
                ))
            pointer.addLine(
                to: CGPoint(
                    x: center.x - direction.dx * baseDistance - perpendicular.dx * halfWidth,
                    y: center.y - direction.dy * baseDistance - perpendicular.dy * halfWidth
                ))
            pointer.closeSubpath()
            context.fill(pointer, with: .color(.blue))
            context.stroke(pointer, with: .color(.white), lineWidth: 1.5 / renderedScale)
        }

        let puck = Path(
            ellipseIn: CGRect(
                x: center.x - puckRadius,
                y: center.y - puckRadius,
                width: puckRadius * 2,
                height: puckRadius * 2
            ))
        context.fill(puck, with: .color(.blue))
        context.stroke(puck, with: .color(.white), lineWidth: 2.5 / renderedScale)
    }

    private func drawBlockLabels(
        in context: inout GraphicsContext,
        visibleRect: CGRect,
        renderedScale: CGFloat
    ) {
        guard renderedScale >= 0.1 else { return }
        let fontSize = min(42, 18 / renderedScale)
        for label in scene.blockLabels where visibleRect.contains(label.position) {
            context.draw(
                Text(label.name)
                    .font(.system(size: fontSize, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.02, green: 0.62, blue: 0.36).opacity(0.88)),
                at: label.position,
                anchor: .center
            )
        }
    }

    private func tableColor(_ blockID: Int) -> Color {
        let hue = Double((blockID * 47) % 360) / 360
        return Color(hue: hue, saturation: 0.14, brightness: 0.98)
    }

    private func genreColor(_ genreID: Int) -> Color {
        let hue = Double((genreID * 67) % 360) / 360
        return Color(hue: hue, saturation: 0.58, brightness: 0.92)
    }

    private func subspaceRect(
        tableRect: CGRect,
        orientation: CatalogMapTable.Orientation,
        subspace: Int
    ) -> CGRect {
        switch orientation {
        case .aLeft:
            return subspace == 0
                ? CGRect(
                    x: tableRect.minX, y: tableRect.minY, width: tableRect.width / 2,
                    height: tableRect.height
                )
                : CGRect(
                    x: tableRect.midX, y: tableRect.minY, width: tableRect.width / 2,
                    height: tableRect.height
                )
        case .aBottom:
            return subspace == 0
                ? CGRect(
                    x: tableRect.minX, y: tableRect.midY, width: tableRect.width,
                    height: tableRect.height / 2
                )
                : CGRect(
                    x: tableRect.minX, y: tableRect.minY, width: tableRect.width,
                    height: tableRect.height / 2
                )
        case .aRight:
            return subspace == 0
                ? CGRect(
                    x: tableRect.midX, y: tableRect.minY, width: tableRect.width / 2,
                    height: tableRect.height
                )
                : CGRect(
                    x: tableRect.minX, y: tableRect.minY, width: tableRect.width / 2,
                    height: tableRect.height
                )
        case .aTop:
            return subspace == 0
                ? CGRect(
                    x: tableRect.minX, y: tableRect.minY, width: tableRect.width,
                    height: tableRect.height / 2
                )
                : CGRect(
                    x: tableRect.minX, y: tableRect.midY, width: tableRect.width,
                    height: tableRect.height / 2
                )
        }
    }

    private func selectTable(at screenPoint: CGPoint, transform: CGAffineTransform) {
        let mapPoint = screenPoint.applying(transform.inverted())
        guard let table = scene.tables.first(where: { tableRect($0).contains(mapPoint) }) else {
            return
        }

        let rect = tableRect(table)
        let subspace: Int
        switch table.orientation {
        case .aLeft:
            subspace = mapPoint.x < rect.midX ? 0 : 1
        case .aBottom:
            subspace = mapPoint.y >= rect.midY ? 0 : 1
        case .aRight:
            subspace = mapPoint.x >= rect.midX ? 0 : 1
        case .aTop:
            subspace = mapPoint.y < rect.midY ? 0 : 1
        }
        onSelect(table, subspace)
    }

    private func tableRect(_ table: CatalogMapTable) -> CGRect {
        CGRect(origin: table.origin, size: scene.tableSize)
    }

    private func focus(
        on user: LocatedMapUser,
        viewportSize: CGSize,
        safeAreaBottomInset: CGFloat,
        animated: Bool
    ) {
        let geometry = cameraGeometry(viewportSize: viewportSize)
        let bottomInset = locationFocusBottomInset + safeAreaBottomInset
        let zoomOutFactor = MapCameraMath.zoomOutFactorToReveal(
            location: user.point,
            renderedBy: MapCameraMath.transform(camera: camera, geometry: geometry),
            viewportSize: viewportSize,
            bottomInset: bottomInset,
            padding: MapCameraMath.locationMarkerViewportPadding
        )
        let targetZoom = max(
            MapCameraTuning.venue.zoomRange.lowerBound,
            camera.zoom * zoomOutFactor
        )
        guard targetZoom < camera.zoom else { return }

        let visibleCenter = MapCameraMath.visibleViewportCenter(
            viewportSize: viewportSize,
            bottomInset: bottomInset
        )
        let target = MapCameraMath.applyingGesture(
            to: camera,
            magnification: targetZoom / camera.zoom,
            magnificationAnchor: visibleCenter,
            rotationAnchor: visibleCenter,
            geometry: geometry,
            tuning: .venue,
            allowsRubberBand: false
        )
        let updateCamera = {
            camera = target
        }

        if animated, !reduceMotion {
            withAnimation(.smooth(duration: 0.22)) {
                updateCamera()
            }
        } else {
            updateCamera()
        }
    }

    private func fitScale(viewportSize: CGSize) -> CGFloat {
        min(viewportSize.width / scene.size.width, viewportSize.height / scene.size.height) * 0.92
    }

    private func cameraGeometry(viewportSize: CGSize) -> MapCameraGeometry {
        MapCameraGeometry(
            contentSize: scene.size,
            viewportSize: viewportSize,
            fittedScale: fitScale(viewportSize: viewportSize)
        )
    }

    private var initialZoom: CGFloat {
        min(max(scene.size.width / scene.size.height * 1.35, 1), 4)
    }

    private func visibleMapRect(transform: CGAffineTransform, viewportSize: CGSize) -> CGRect {
        let inverse = transform.inverted()
        let corners = [
            CGPoint.zero,
            CGPoint(x: viewportSize.width, y: 0),
            CGPoint(x: 0, y: viewportSize.height),
            CGPoint(x: viewportSize.width, y: viewportSize.height),
        ].map { $0.applying(inverse) }

        let minX = corners.map(\.x).min() ?? 0
        let maxX = corners.map(\.x).max() ?? scene.size.width
        let minY = corners.map(\.y).min() ?? 0
        let maxY = corners.map(\.y).max() ?? scene.size.height
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -scene.tableSize.width, dy: -scene.tableSize.height)
    }

}

private struct CircleMapDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @State private var copiedAddress = false

    let selection: MapScreenModel.Selection
    let bookmarks: [Int: MapBookmark]
    let dataSource: CirclemsDataSource?
    let eventNumber: Int
    let mapID: Int
    let onPinDestination: () -> Void
    let onOpenDetail: (CatalogMapCircle, Bool) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    if selection.isLoading {
                        ProgressView("Loading circles…")
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else if selection.circles.isEmpty {
                        LucideContentUnavailableView(
                            "No circle assigned",
                            icon: "person.slash",
                            description: Text(
                                "This physical table has no public circle for the selected day.")
                        )
                    } else {
                        circleSummaries
                        SharedPlanMapSelectionCard(
                            eventNumber: eventNumber,
                            circles: selection.circles.compactMap { circle in
                                circle.publicCircleID.map { ($0, circle.circleName) }
                            }
                        ) {
                            dismiss()
                        }
                        locationCard
                        pinDestinationButton
                    }
                }
                .padding(Spacing.screenGutter)
            }
            .navigationTitle("Circle details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton {
                        dismiss()
                    }
                    .accessibilityIdentifier("map-circle-sheet-close")
                }
            }
        }
        .onChange(of: selection.selectedCircleID) {
            copiedAddress = false
        }
        .accessibilityIdentifier("map-circle-sheet")
    }

    private var locationCard: some View {
        Button {
            let shared = SharedComiketLocation(
                eventNumber: eventNumber,
                sceneID: .init(day: selection.selectedAddress.day, mapID: mapID),
                tableID: selection.table.id,
                subspace: selection.selectedAddress.subspace
            )
            UIPasteboard.general.string =
                shared?.clipboardText(
                    locationText: selection.selectedAddress.canonicalText
                ) ?? selection.selectedAddress.canonicalText
            copiedAddress = true
            hapticFeedback?.play(.copyConfirmation)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.iconToText) {
                LucideIcon(
                    copiedAddress ? "checkmark.circle.fill" : "mappin.and.ellipse",
                    size: IconSize.row
                )
                .foregroundStyle(copiedAddress ? Color.green : Color.accentColor)
                .accessibilityHidden(true)

                // The short address is the one shown everywhere on the map
                // path. The Japanese address is only the captioned staff
                // line, because venue staff and signs use it.
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    Text(verbatim: selection.selectedAddress.displayText(.short))
                        .font(.spaceCode)
                        .foregroundStyle(.primary)

                    Text("Japanese address (for staff and signs)")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .padding(.top, Spacing.xSmall)

                    Text(verbatim: selection.selectedAddress.canonicalText)
                        .font(.rowSubtitle)
                        .foregroundStyle(.secondary)
                }
                .wrapsFully()
                .layoutPriority(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(copiedAddress ? "Copied" : "Copy")
                    .font(.control)
                    .foregroundStyle(copiedAddress ? Color.green : Color.accentColor)
                    .singleLineToken()
            }
            .surface(.card)
            .contentShape(.rect(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy \(selection.selectedAddress.canonicalText)")
        .accessibilityHint("Copies the venue-aware circle address and a ComiNavi link")
        .accessibilityIdentifier("map-circle-address-copy")
    }

    private var pinDestinationButton: some View {
        Button {
            onPinDestination()
        } label: {
            LucideLabel("Pin as Destination", icon: "mappin.and.ellipse")
        }
        .buttonStyle(ActionButtonStyle(role: .primary, size: .large))
        .accessibilityHint("Keeps this space marked on the map until you clear it")
        .accessibilityIdentifier("map-circle-pin-destination")
    }

    private var circleSummaries: some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            ForEach(circleGroups.indices, id: \.self) { index in
                let circles = circleGroups[index]
                let circle = circles[0]
                CircleMapSummaryCard(
                    circles: circles,
                    imageData: selection.imageDataByCircleID[circle.id],
                    dataSource: dataSource,
                    locationLabel: circles.count == 2
                        ? selection.selectedAddress.spaceCode
                        : selection.selectedAddress
                            .selecting(subspace: circle.subspace)
                            .spaceCode,
                    favoriteColor: circles.lazy.compactMap { member in
                        member.publicCircleID.flatMap { bookmarks[$0]?.color }
                    }.first,
                    onOpenDetail: {
                        onOpenDetail(circle, circles.count != 2)
                    }
                )
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-circle-ab-summary")
    }

    private var circleGroups: [[CatalogMapCircle]] {
        guard CatalogCirclePairing.isCombinedAB(selection.circles) else {
            return selection.circles.map { [$0] }
        }
        return [selection.circles]
    }

}

private struct CircleMapSummaryCard: View {
    let circles: [CatalogMapCircle]
    let imageData: Data?
    let dataSource: CirclemsDataSource?
    let locationLabel: String
    let favoriteColor: BookmarkColor?
    let onOpenDetail: () -> Void

    @State private var catalogCircles: [CirclemsDataSchema.ComiketCircleWC] = []
    @State private var isOpeningDetail = false
    @State private var showsDetail = false
    @State private var didAutomaticallyOpenCombinedDetail = false

    var body: some View {
        Button(action: openDetails) {
            VStack(alignment: .leading, spacing: 0) {
                if !isCombinedAB {
                    Text(circle.subspace == 0 ? "A" : "B")
                        .font(.rowTitle.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(Spacing.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                artwork
                    .overlay(alignment: .topTrailing) {
                        Group {
                            if isOpeningDetail {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                LucideIcon("arrow.up.right", size: IconSize.chipAccessory)
                            }
                        }
                        .foregroundStyle(.primary)
                        // 28 pt: a compact marker on the artwork. The whole
                        // card is the button, so it needs no own hit area.
                        .frame(width: 28, height: 28)
                        .background(.regularMaterial, in: .circle)
                        .padding(Spacing.xSmall)
                        .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing.medium)
                    .padding(.top, isCombinedAB ? Spacing.medium : 0)

                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    // A dense two-column grid: a circle name may use two lines.
                    Text(displayName)
                        .font(.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text(nonBreaking: locationLabel)
                        .font(.spaceCode)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !circle.penName.isEmpty {
                        Text(circle.penName)
                            .font(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(Spacing.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .surface(.card, padding: 0)
            .contentShape(.rect(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .navigationDestination(isPresented: $showsDetail) {
            if !catalogCircles.isEmpty, let dataSource {
                CircleDetailView(circles: catalogCircles, dataSource: dataSource)
            }
        }
        .accessibilityLabel("Open \(displayName) details")
        .accessibilityHint("Opens the full circle detail page")
        .accessibilityIdentifier(
            "map-circle-artwork-\(isCombinedAB ? "a+b" : (circle.subspace == 0 ? "a" : "b"))"
        )
        .task {
            guard isCombinedAB, !didAutomaticallyOpenCombinedDetail else { return }
            didAutomaticallyOpenCombinedDetail = true
            openDetails()
        }
    }

    private func openDetails() {
        onOpenDetail()
        guard let dataSource else { return }

        if !catalogCircles.isEmpty {
            showsDetail = true
            return
        }
        guard !isOpeningDetail else { return }
        isOpeningDetail = true

        Task { @MainActor in
            let loaded = await withTaskGroup(
                of: CirclemsDataSchema.ComiketCircleWC?.self,
                returning: [CirclemsDataSchema.ComiketCircleWC].self
            ) { group in
                for member in circles {
                    group.addTask { [dataSource] in
                        await dataSource.getCircle(circleID: member.id)
                    }
                }
                var result: [CirclemsDataSchema.ComiketCircleWC] = []
                for await member in group {
                    if let member { result.append(member) }
                }
                return result.sorted { ($0.spaceNoSub ?? 0) < ($1.spaceNoSub ?? 0) }
            }
            catalogCircles = loaded
            isOpeningDetail = false
            showsDetail = !loaded.isEmpty
        }
    }

    private var artwork: some View {
        Group {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        ProgressView()
                    }
            }
        }
        .aspectRatio(180 / 256, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemFill))
        .clipShape(.rect(cornerRadius: artworkRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: artworkRadius, style: .continuous)
                .strokeBorder(Color.hairline, lineWidth: 0.5)
        }
        .overlay {
            CircleFavoriteMark(color: favoriteColor)
        }
    }

    private var displayName: String {
        circle.circleName.isEmpty ? String(localized: "Unnamed circle") : circle.circleName
    }

    private var circle: CatalogMapCircle { circles[0] }
    private var isCombinedAB: Bool { circles.count == 2 }
    /// The artwork sits `Spacing.medium` inside the card, so its corners
    /// share a center with the card's corners.
    private var artworkRadius: CGFloat {
        Radius.concentric(outer: Radius.card, inset: Spacing.medium)
    }
}

#if DEBUG
    #Preview {
        MapView(model: .fixture())
            .environment(AppPowerPolicy())
    }
#endif
