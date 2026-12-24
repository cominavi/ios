import SwiftUI
import UIKit

enum MapLocationMode: Hashable {
    case manual
    case gps

    var title: LocalizedStringResource {
        switch self {
        case .manual: "Manual Mode"
        case .gps: "GPS Mode"
        }
    }

    var icon: String {
        switch self {
        case .manual: "hand.tap.fill"
        case .gps: "location.fill"
        }
    }
}

struct GPSLocationTaskID: Equatable {
    let mode: MapLocationMode
    let day: Int
    let sessionID: UUID?
}

/// Frames of the map and of its SwiftUI chrome, in global coordinates.
/// They give the unified map its measured chrome insets and obstacles, in
/// place of an estimate from the safe area.
struct MapChromeFrames: Equatable {
    var map: CGRect = .zero
    /// The day banner and the hall and tool row, without the search panel.
    var selectors: CGRect = .zero
    /// Everything at the top, including the search field and results.
    var panel: CGRect = .zero
    /// The location buttons at the bottom trailing corner.
    var locationControls: CGRect = .zero
    /// The location buttons plus the genre legend above them.
    var trailingColumn: CGRect = .zero
    /// The callout card at the bottom (`MapFeatureCalloutView`), or zero
    /// while no callout is open.
    var callout: CGRect = .zero

    private var hasMap: Bool { map.width > 1 && map.height > 1 }

    private func local(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -map.minX, dy: -map.minY)
    }

    /// The area of the map that no control covers, as edge insets. The top
    /// edge follows the selectors only, so opening search does not refit the
    /// campus overview.
    var viewportInsets: MapViewportInsets? {
        guard hasMap, !selectors.isEmpty, !locationControls.isEmpty else { return nil }
        let selectors = local(self.selectors)
        let controls = local(locationControls)
        // A callout on an iPhone in portrait lifts the controls over it.
        // The insets keep the place the controls rest at, so opening a
        // callout does not refit the campus overview; the callout is an
        // obstacle instead.
        let controlsTop = callout.isEmpty ? controls.minY : max(controls.minY, local(callout).maxY - controls.height)
        return MapViewportInsets(
            top: (selectors.maxY + Spacing.small).rounded(),
            left: max(0, selectors.minX).rounded(),
            bottom: max(0, map.height - controlsTop + Spacing.small).rounded(),
            right: max(0, map.width - controls.maxX).rounded()
        )
    }

    /// The room for content that is not the map, such as the failure
    /// message, as edge insets: under the selectors and beside the location
    /// controls, so that no control stands over it.
    var contentInsets: MapViewportInsets? {
        guard hasMap, !selectors.isEmpty, !locationControls.isEmpty else { return nil }
        let selectors = local(self.selectors)
        let controls = local(locationControls)
        return MapViewportInsets(
            top: (selectors.maxY + Spacing.small).rounded(),
            left: max(0, selectors.minX).rounded(),
            bottom: max(0, map.height - controls.maxY).rounded(),
            right: max(0, map.width - controls.minX + Spacing.small).rounded()
        )
    }

    /// The callout card in map coordinates, or zero while none is open.
    var calloutInMap: CGRect {
        hasMap && !callout.isEmpty ? local(callout).integral : .zero
    }

    /// Rects that markers must not sit under, in map coordinates.
    var obstacles: [CGRect] {
        guard hasMap else { return [] }
        return [panel, trailingColumn, callout].filter { !$0.isEmpty }.map { local($0).integral }
    }
}

struct GPSLocationSession {
    let id = UUID()
    let startedAt: Date
    var venueDay: Int?
    var venues: [WhereAmIVenueOption] = []
    var hasAcceptedReading = false
}

/// The Map screen's state besides `MapScreenModel`: which sheet is up, the
/// location mode, the open callouts and the measured chrome. `MapView` owns
/// it; `MapViewController` and its views observe it.
@MainActor
@Observable
final class MapScreenState {
    let model: MapScreenModel
    let locationService: WhereAmILocationService
    let onboardingStore: FeatureOnboardingStore

    var showsWhereAmI = false
    var showsDestinationPicker = false
    var showsCurrentLocation = false
    var opensWhereAmIAfterSheet = false
    /// From the opening of "Where Am I?" until its dismissal ends, when the
    /// location sheet can follow it. `showsWhereAmI` is false before that.
    var isChoosingLocation = false
    var locationMode: MapLocationMode = .manual
    var showsGPSLocationWarning = false
    var isManualCompassEnabled = false
    var mapRotation: CGFloat = 0
    var gpsSession: GPSLocationSession?
    var locationBeforeManualPicker: LocatedMapUser?
    var isMapLegendExpanded = true
    var selectedEventFeatureIDs: [String] = [] {
        didSet {
            if let focused = focusedEventFeatureID, !selectedEventFeatureIDs.contains(focused) {
                focusedEventFeatureID = nil
            }
        }
    }
    /// The row of the callout's time line that the user tapped: the map
    /// outlines only that feature (cominavi/cominavi#106 W2.1, W4.2).
    var focusedEventFeatureID: String?
    /// The base map facility group that the user tapped on the vector map.
    var selectedVenueFacilityIDs: [String] = []
    /// The base map facilities that a closed area hides now.
    var hiddenVenueFacilityIDs: Set<String> = []
    var chromeFrames = MapChromeFrames()
    var circleSheetDetent: PresentationDetent = .fraction(0.62)

    init(
        model: MapScreenModel,
        locationService: WhereAmILocationService,
        onboardingStore: FeatureOnboardingStore
    ) {
        self.model = model
        self.locationService = locationService
        self.onboardingStore = onboardingStore
        #if DEBUG
            applyUITestingLocationMode()
        #endif
    }

    /// The Comiket whose event layer the map draws (`EventLayerComiket`).
    /// The event day the event layer draws (`EventLayerComiket.day`).
    var eventLayerDay: Int {
        EventLayerComiket.day(forCatalogDay: model.selectedDay, catalogComiket: model.eventNumber)
    }

    var eventLayerComiketNo: Int {
        EventLayerComiket.number(forCatalog: model.eventNumber)
    }

    /// Whether the map can place this catalog's venue: the app has its
    /// registration (`TableRegistration`).
    var hasVenueMap: Bool {
        model.levelResolver != nil
    }

    /// The event layer of a Comiket that has a map.
    var eventLayer: EventLayer? {
        guard hasVenueMap else { return nil }
        return EventLayerStore.shared.layer(comiketNo: eventLayerComiketNo)
    }

    /// The details of the open base map facility group, without the ones
    /// that a closed area hides.
    var selectedVenueFacilities: [EventLayerFeatureDetail] {
        VenueFacilityDetails.details(
            ids: selectedVenueFacilityIDs,
            level: model.venueLevel,
            hidden: hiddenVenueFacilityIDs,
            language: VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        )
    }

    /// The details of the open features that the map draws at `date` on
    /// the selected day and level; a feature that the filters hide closes.
    func selectedEventFeatures(at date: Date) -> [EventLayerFeatureDetail] {
        guard let eventLayer else { return [] }
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        let time = EventLayerFeatures.filterTime(layer: eventLayer, day: eventLayerDay, now: date)
        return selectedEventFeatureIDs.compactMap { id in
            guard let feature = eventLayer.feature(id: id),
                EventLayerFeatures.isShown(feature, level: model.venueLevel, day: eventLayerDay, time: time)
            else { return nil }
            return EventLayerFeatureDetail(
                featureID: id,
                layer: eventLayer,
                day: eventLayerDay,
                hallNames: VenueBaseMap.bundledHallNames,
                language: language
            )
        }
    }


    /// What the map outlines (`VectorVenueStyle.Selection`): the open
    /// callout's features, or the one row of its time line that the user
    /// tapped. The style filters leave out what the level, day and time
    /// do not draw, as the callout does.
    var mapSelection: VectorVenueStyle.Selection {
        VectorVenueStyle.Selection(
            eventFeatureIDs: focusedEventFeatureID.map { [$0] } ?? selectedEventFeatureIDs,
            facilityIDs: selectedVenueFacilityIDs
        )
    }

    /// The query survives closing search, but matches only highlight the
    /// map while search is open.
    var isSearchHighlightActive: Bool {
        model.isSearchPresented && !model.searchQuery.isEmpty
    }


    /// Shows a shared location ("Show on Map" in a circle's details or in
    /// Shared Plans, or a friend's link) in its hall. An open event or
    /// facility callout belongs to the old view, so it closes
    /// (cominavi/cominavi#107 W6.3). False when the catalog has no such
    /// space.
    func showSharedLocation(_ location: SharedComiketLocation) async throws -> Bool {
        let shown = try await model.showSharedLocation(location)
        if shown { closeCallouts() }
        return shown
    }

    /// Closes the event and facility callouts.
    func closeCallouts() {
        selectedEventFeatureIDs = []
        selectedVenueFacilityIDs = []
    }

    func selectManualLocationMode() {
        locationMode = .manual
    }

    /// The location button's tap: show the user's position when there is
    /// one, otherwise start the way the current mode finds it.
    func locateOrRecenter() {
        if model.locatedUser != nil {
            // Presenting the location sheet focuses the map on the user.
            showsCurrentLocation = true
        } else if locationMode == .gps {
            updateGPSLocation()
        } else {
            presentManualLocationPicker()
        }
    }

    func presentManualLocationPicker() {
        locationMode = .manual
        locationBeforeManualPicker = model.locatedUser
        isChoosingLocation = true
        showsWhereAmI = true
    }

    func activateManualLocationModeForMapPress() {
        locationMode = .manual
    }

    func requestGPSLocationMode() {
        guard locationMode != .gps else { return }
        if onboardingStore.shouldPresent(.gpsLocationModeWarning) {
            showsGPSLocationWarning = true
        } else {
            activateGPSLocationMode()
        }
    }

    func activateGPSLocationMode() {
        gpsSession = GPSLocationSession(startedAt: .now)
        locationMode = .gps
        updateGPSLocation()
    }

    var requiresLocationPermissionRecovery: Bool {
        guard locationMode == .gps else { return false }
        return switch locationService.authorizationStatus {
        case .denied, .restricted:
            true
        case .authorizedAlways, .authorizedWhenInUse, .notDetermined:
            false
        @unknown default:
            false
        }
    }

    func configureLocationService() {
        switch locationMode {
        case .manual:
            locationService.start(
                locationUpdates: false,
                headingUpdates: isManualCompassEnabled
            )
        case .gps:
            locationService.start(locationUpdates: true, headingUpdates: true)
            #if DEBUG
                MapUITestingHooks.refreshSimulatedReading(of: locationService)
            #endif
        }
    }

    @MainActor
    func loadGPSVenuesIfNeeded() async {
        guard locationMode == .gps, let sessionID = gpsSession?.id else { return }
        let day = model.selectedDay
        gpsSession?.venues = []
        gpsSession?.venueDay = nil
        do {
            let venues = try await model.whereAmIVenues()
            try Task.checkCancellation()
            guard locationMode == .gps,
                model.selectedDay == day,
                gpsSession?.id == sessionID
            else { return }
            gpsSession?.venues = venues
            gpsSession?.venueDay = day
            updateGPSLocation()
        } catch is CancellationError {
            return
        } catch {
            guard locationMode == .gps,
                model.selectedDay == day,
                gpsSession?.id == sessionID
            else { return }
            AppToast.showError(
                String(localized: "Could not update map"),
                subtitle: error.localizedDescription
            )
        }
    }

    func updateGPSLocation() {
        guard locationMode == .gps,
            var session = gpsSession,
            let reading = locationService.latestReading
        else { return }

        guard session.hasAcceptedReading || reading.isLive() else { return }
        if !session.hasAcceptedReading {
            session.hasAcceptedReading = true
            gpsSession = session
        }

        guard session.venueDay == model.selectedDay,
            let user = WhereAmIResolver.gpsLocatedUser(
                from: reading,
                headingDegrees: locationService.headingDegrees,
                venues: session.venues,
                shownLevel: model.venueLevel,
                placedAt: session.startedAt
            )
        else { return }

        guard user.sceneID.day == model.selectedDay else { return }
        model.updateGPSLocatedUser(user)
    }

    #if DEBUG
        /// `-cominavi-ui-testing-location-mode`: the Map starts in that mode,
        /// in GPS mode as if the user had just chosen it.
        func applyUITestingLocationMode() {
            switch MapUITestingHooks.initialLocationMode {
            case nil, .manual:
                break
            case .gps:
                locationMode = .gps
                gpsSession = GPSLocationSession(startedAt: .now)
            }
        }
    #endif
}
