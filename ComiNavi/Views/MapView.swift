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

#if DEBUG
    #Preview {
        MapView(model: .fixture())
            .environment(AppPowerPolicy())
    }
#endif
