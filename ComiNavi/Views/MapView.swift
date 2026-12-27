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
    private let todaysDayGate: TodaysDayGate?

    @MainActor
    init(
        dataSource: CirclemsDataSource,
        selectedDay: Binding<Int>,
        eventDaySelector: CatalogEventDayBanner? = nil,
        sharedLocationInbox: SharedLocationInbox = AppData.sharedLocationInbox,
        todaysDayGate: TodaysDayGate? = nil,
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
        self.todaysDayGate = todaysDayGate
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
        todaysDayGate = nil
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var state = state

        // The screen is UIKit (cominavi/cominavi#102); this view owns its
        // state, its tasks and the sheets over it.
        MapHostedPage(
            state: state,
            eventDaySelector: eventDaySelector,
            onOpenSettings: openSettings
        )
        .ignoresSafeArea()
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
        .onChange(of: model.phase, initial: true) { _, phase in
            if phase == .ready { Telemetry.shared.interactive() }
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
        .onChange(of: showsDetail, initial: true) { _, shows in
            todaysDayGate?.setShowsDetail(shows, in: .map)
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
        .trackPage(model.isSearchPresented ? .search : nil, .panel)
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
            .trackPage(.preview, .sheet)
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
                defer {
                    state.locationBeforeManualPicker = nil
                    state.isChoosingLocation = false
                }
                if let locatedUser = model.locatedUser,
                    locatedUser != state.locationBeforeManualPicker
                {
                    state.showsCurrentLocation = true
                }
            }
        ) {
            WhereAmIView(mapModel: model).trackPage(.location, .sheet)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $state.showsDestinationPicker) {
            DestinationPickerView(mapModel: model).trackPage(.destination, .sheet)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    /// The search or a sheet is open over the map, or one location sheet is
    /// about to follow the other.
    private var showsDetail: Bool {
        model.selection != nil || model.isSearchPresented
            || state.showsCurrentLocation || state.opensWhereAmIAfterSheet
            || state.isChoosingLocation || state.showsDestinationPicker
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
            Telemetry.shared.record(.deepLink, .unavailable, [.location: 1])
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
            guard try await state.showSharedLocation(location) else {
                Telemetry.shared.record(.deepLink, .unavailable, [.location: 1])
                sharedLocationInbox.fail(request.id, with: .locationUnavailable)
                return
            }
            Telemetry.shared.record(.deepLink, .ready, [.location: 1])
            sharedLocationInbox.acknowledge(request.id)
        } catch is CancellationError {
            return
        } catch {
            Telemetry.shared.record(.deepLink, .unavailable, [.location: 1])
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

#if DEBUG
    #Preview {
        MapView(model: .fixture())
            .environment(AppPowerPolicy())
    }
#endif
