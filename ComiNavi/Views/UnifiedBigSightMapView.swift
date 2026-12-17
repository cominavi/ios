import CoreLocation
import MapLibre
import OSLog
import SpriteKit
import SwiftUI
import UIKit

enum MapChromeLayout {
    static let edgeInset: CGFloat = Spacing.large
    static let controlSize: CGFloat = HitArea.minimum
    static let controlSpacing: CGFloat = Spacing.small

    /// Width of the SwiftUI location controls at the trailing end of the
    /// bottom row. MapView shows "Where am I?" alone, or with the destination
    /// pin when a destination exists.
    static func locationControlsWidth(count: Int) -> CGFloat {
        let count = CGFloat(max(count, 0))
        return controlSize * count + controlSpacing * max(count - 1, 0)
    }

    /// Trailing inset of the compass, which sits just before the location
    /// controls with one `controlSpacing` gap.
    static func adjacentChromeTrailingInset(locationControlCount: Int) -> CGFloat {
        edgeInset + locationControlsWidth(count: locationControlCount)
            + (locationControlCount > 0 ? controlSpacing : 0)
    }
}

enum UnifiedMapAppearance: Equatable {
    case light
    case dark

    init(_ colorScheme: ColorScheme) {
        self = colorScheme == .dark ? .dark : .light
    }

    var palette: UnifiedMapPalette {
        switch self {
        case .light:
            UnifiedMapPalette(
                mapBackground: UIColor(white: 0.94, alpha: 1),
                pedestrianUnderlay: UIColor.white.withAlphaComponent(0.86),
                pedestrianFootway: UIColor(white: 0.27, alpha: 0.72),
                pedestrianSteps: UIColor(red: 0.70, green: 0.34, blue: 0.13, alpha: 0.84),
                bridgeFill: UIColor(white: 0.86, alpha: 0.96),
                bridgeStroke: UIColor.black.withAlphaComponent(0.36),
                floor: .white,
                floorStroke: UIColor.black.withAlphaComponent(0.26),
                tableStroke: UIColor.black.withAlphaComponent(0.72),
                tableDivider: UIColor.black.withAlphaComponent(0.5),
                primaryText: UIColor.black.withAlphaComponent(0.82),
                secondaryText: UIColor.black.withAlphaComponent(0.58),
                venueText: UIColor(red: 0.03, green: 0.24, blue: 0.16, alpha: 1),
                blockText: UIColor(red: 0.02, green: 0.56, blue: 0.32, alpha: 0.9),
                chromeBackground: UIColor.white.withAlphaComponent(0.92),
                iconBackground: UIColor.white.withAlphaComponent(0.96),
                markerStroke: UIColor.separator.withAlphaComponent(0.35)
            )
        case .dark:
            UnifiedMapPalette(
                mapBackground: UIColor(red: 0.055, green: 0.063, blue: 0.071, alpha: 1),
                pedestrianUnderlay: UIColor.black.withAlphaComponent(0.72),
                pedestrianFootway: UIColor(white: 0.78, alpha: 0.76),
                pedestrianSteps: UIColor(red: 0.96, green: 0.57, blue: 0.28, alpha: 0.90),
                bridgeFill: UIColor(white: 0.25, alpha: 0.96),
                bridgeStroke: UIColor.white.withAlphaComponent(0.42),
                floor: UIColor(red: 0.105, green: 0.115, blue: 0.125, alpha: 1),
                floorStroke: UIColor.white.withAlphaComponent(0.3),
                tableStroke: UIColor.white.withAlphaComponent(0.68),
                tableDivider: UIColor.white.withAlphaComponent(0.42),
                primaryText: UIColor(white: 0.93, alpha: 0.92),
                secondaryText: UIColor(white: 0.72, alpha: 1),
                venueText: UIColor(red: 0.55, green: 0.90, blue: 0.72, alpha: 1),
                blockText: UIColor(red: 0.32, green: 0.92, blue: 0.58, alpha: 0.95),
                chromeBackground: UIColor(red: 0.10, green: 0.11, blue: 0.12, alpha: 0.94),
                iconBackground: UIColor(white: 0.94, alpha: 0.96),
                markerStroke: UIColor.black.withAlphaComponent(0.18)
            )
        }
    }
}

struct UnifiedMapPalette {
    let mapBackground: UIColor
    let pedestrianUnderlay: UIColor
    let pedestrianFootway: UIColor
    let pedestrianSteps: UIColor
    let bridgeFill: UIColor
    let bridgeStroke: UIColor
    let floor: UIColor
    let floorStroke: UIColor
    let tableStroke: UIColor
    let tableDivider: UIColor
    let primaryText: UIColor
    let secondaryText: UIColor
    let venueText: UIColor
    let blockText: UIColor
    let chromeBackground: UIColor
    /// ComiNavi's pictograms are tinted at render time. A light tile in both
    /// appearances preserves their category colors and map-size contrast.
    let iconBackground: UIColor
    let markerStroke: UIColor
}

extension UnifiedMapPalette {
    /// The halo behind map text, so roads, footways, and floor artwork never
    /// cross a label. It matches the floor the labels mostly sit on.
    var labelHalo: UIColor { floor.withAlphaComponent(0.9) }
}

extension UnifiedMapAppearance {
    /// The rim around the colored plate of a hall badge. White in light mode;
    /// the dark floor color in dark mode, so the badge has the same visual
    /// weight on both maps.
    var venueBadgeRim: UIColor {
        self == .dark ? palette.floor : .white
    }

    var venueBadgeRimStroke: UIColor {
        self == .dark
            ? UIColor.white.withAlphaComponent(0.18)
            : UIColor.black.withAlphaComponent(0.16)
    }
}

/// A single retained-mode surface for both the Big Sight campus and every hall map.
/// Gestures mutate `SKCameraNode` directly, so dragging does not invalidate SwiftUI.
struct UnifiedBigSightMapView: UIViewRepresentable {
    /// Whether the map draws the venue from the vector map, read when the
    /// map is created. A change needs a new map (`.id`).
    var usesVectorBaseMap = VectorBaseMapSwitch.isEnabled
    let campus: BigSightCampusScene
    let scope: MapScreenModel.Scope
    let selectedMapID: Int
    let selectedTableID: CatalogMapTable.ID?
    let circlePlacements: [CatalogMapCirclePlacement]
    let circleArtwork: [Int: CGImage]
    let searchMatches: [CatalogMapSearchMatch]
    let searchActive: Bool
    let genrePlacements: [CatalogMapGenrePlacement]
    let bookmarks: [MapBookmark]
    let primarySharedPlanCircles: [CatalogBookmarkLocation]
    let locatedUser: LocatedMapUser?
    let destination: MapDestination?
    let locationFocusBottomInset: CGFloat
    /// The level the vector map shows (`VenueStyleFilter.levels`). The
    /// raster map has no levels and ignores it.
    var venueLevel = VenueStyleFilter.defaultLevel
    /// The movable partitions that the Comiket opens
    /// (`TableRegistration.openPartitions`), for the vector map.
    var openPartitions: Set<String> = []
    /// The event layer the vector map draws, and the event day it draws
    /// (`EventLayerFeatures`). Nil draws none.
    var eventLayer: EventLayer? = nil
    var eventDay: Int? = nil
    /// A tap on event layer features opens their detail (every feature
    /// under the finger, as two can share one place); a tap elsewhere closes
    /// it (empty).
    var onSelectEventFeature: ([String]) -> Void = { _ in }
    /// A tap on a base map facility icon of the vector map opens the
    /// detail of its group (`VenueFacilityDetails.groupIDs`); a tap
    /// elsewhere closes it (empty).
    var onSelectVenueFacilities: ([String]) -> Void = { _ in }
    /// The base map facilities that a closed area hides (`UnifiedMapHostView.hiddenFacilityIDs`).
    var onHiddenVenueFacilitiesChange: (Set<String>) -> Void = { _ in }
    let onViewportChange: (CatalogMapViewport) -> Void
    let onCameraRotationChange: (CGFloat) -> Void
    let onSelectVenue: (Int) -> Void
    let onShowCampus: () -> Void
    let onSelectTable: (CatalogMapTable, Int) -> Void
    let onSelectLocatedUser: () -> Void
    /// A tap on a facility icon passes it; any other tap passes `nil`.
    var onSelectFacility: (BigSightFacilityLocation?) -> Void = { _ in }
    let onLocate: (Int, CGPoint, CatalogMapTable, Int) -> Void
    /// Measured map chrome, so camera fits frame content in the uncovered
    /// area. When `nil`, the renderer estimates the chrome from the safe area.
    var overviewChromeInsets: MapViewportInsets? = nil
    /// Screen rects of SwiftUI chrome over the map, in this view's
    /// coordinates. Facility icons and titles stay out of them.
    var chromeObstacles: [CGRect] = []
    /// Frames a campus target once per request `id`.
    var cameraFitRequest: MapCameraFitRequest? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppPowerPolicy.self) private var powerPolicy

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UnifiedMapHostView {
        let appearance = UnifiedMapAppearance(colorScheme)
        let host = UnifiedMapHostView(appearance: appearance, usesVectorBaseMap: usesVectorBaseMap)
        let renderer = UnifiedBigSightScene(
            campus: campus,
            appearance: appearance,
            drawsFacilitiesFromVectorMap: host.usesVectorBaseMap && VenueBaseMap.bundledHasFacilities
        )
        context.coordinator.connect(host: host, renderer: renderer)
        context.coordinator.updateCallbacks(
            onSelectVenue: onSelectVenue,
            onShowCampus: onShowCampus,
            onSelectTable: onSelectTable,
            onSelectLocatedUser: onSelectLocatedUser,
            onSelectFacility: onSelectFacility,
            onSelectEventFeature: onSelectEventFeature,
            onSelectVenueFacilities: onSelectVenueFacilities,
            onCameraRotationChange: onCameraRotationChange,
            onLocate: onLocate
        )
        host.onHiddenFacilitiesChange = { ids in
            // After the view update that applied the filters.
            DispatchQueue.main.async { onHiddenVenueFacilitiesChange(ids) }
        }
        renderer.drawsVenueFromVectorMap = host.usesVectorBaseMap
        renderer.drawsFacilitiesFromVectorMap = host.usesVectorBaseMap && VenueBaseMap.bundledHasFacilities
        host.mapView.presentScene(renderer)
        host.mapView.ignoresSiblingOrder = true
        host.mapView.shouldCullNonVisibleNodes = true
        host.mapView.isAsynchronous = true
        update(host: host, renderer: renderer)
        return host
    }

    func updateUIView(_ host: UnifiedMapHostView, context: Context) {
        guard let renderer = host.mapView.scene as? UnifiedBigSightScene else { return }
        context.coordinator.updateCallbacks(
            onSelectVenue: onSelectVenue,
            onShowCampus: onShowCampus,
            onSelectTable: onSelectTable,
            onSelectLocatedUser: onSelectLocatedUser,
            onSelectFacility: onSelectFacility,
            onSelectEventFeature: onSelectEventFeature,
            onSelectVenueFacilities: onSelectVenueFacilities,
            onCameraRotationChange: onCameraRotationChange,
            onLocate: onLocate
        )
        update(host: host, renderer: renderer)
    }

    private func update(host: UnifiedMapHostView, renderer: UnifiedBigSightScene) {
        let appearance = UnifiedMapAppearance(colorScheme)
        host.updateAppearance(appearance)
        host.frameRateCap = powerPolicy.mapFrameRateCap
        renderer.updateAppearance(appearance)
        renderer.onViewportChange = onViewportChange
        renderer.reduceMotion = reduceMotion || powerPolicy.suppressesNonessentialAnimation
        host.venueLevel = venueLevel
        host.openPartitions = openPartitions
        host.updateEventLayer(eventLayer, day: eventDay)
        renderer.update(
            campus: campus,
            scope: scope,
            venueLevel: venueLevel,
            selectedMapID: selectedMapID,
            selectedTableID: selectedTableID,
            circlePlacements: circlePlacements,
            circleArtwork: circleArtwork,
            searchMatches: searchMatches,
            searchActive: searchActive,
            genrePlacements: genrePlacements,
            bookmarks: bookmarks,
            primarySharedPlanCircles: primarySharedPlanCircles,
            locatedUser: locatedUser,
            destination: destination,
            locationFocusBottomInset: locationFocusBottomInset,
            overviewInsets: overviewChromeInsets,
            chromeObstacles: chromeObstacles,
            cameraFitRequest: cameraFitRequest
        )
        // MapLocationControls shows the destination pin beside "Where am I?"
        // only while a destination exists.
        host.updateLocationControlCount(destination == nil ? 1 : 2)
        host.updateVenueTables(campus: campus)
        host.updateBasemap(camera: renderer.basemapCamera)
        host.updateAccessibility(renderer: renderer, scope: scope)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private struct CompassInput: Equatable {
            let rotation: CGFloat
            let gridAlignedRotation: CGFloat
        }

        private weak var host: UnifiedMapHostView?
        private weak var renderer: UnifiedBigSightScene?
        /// Moves the camera for device measurements, with
        /// `-cominavi.map.autopilot YES`.
        private var autopilot: MapAutopilot?
        private var onSelectVenue: (Int) -> Void = { _ in }
        private var onShowCampus: () -> Void = {}
        private var onSelectTable: (CatalogMapTable, Int) -> Void = { _, _ in }
        private var onSelectLocatedUser: () -> Void = {}
        private var onSelectFacility: (BigSightFacilityLocation?) -> Void = { _ in }
        private var onSelectEventFeature: ([String]) -> Void = { _ in }
        private var onSelectVenueFacilities: ([String]) -> Void = { _ in }
        private var onCameraRotationChange: (CGFloat) -> Void = { _ in }
        private var onLocate: (Int, CGPoint, CatalogMapTable, Int) -> Void = { _, _, _, _ in }
        private var lastPublishedCameraRotation: CGFloat?
        /// When the pan last moved the map, in `CACurrentMediaTime` seconds.
        private var lastPanMovementTime: CFTimeInterval = 0
        /// A pause longer than this between the last movement and the lift
        /// ends a drag without a coast.
        private static let flickRestInterval: CFTimeInterval = 0.08
        private var lastPublishedCompassInput: CompassInput?

        func connect(host: UnifiedMapHostView, renderer: UnifiedBigSightScene) {
            self.host = host
            self.renderer = renderer
            let compassInput = CompassInput(
                rotation: renderer.cameraRotation,
                gridAlignedRotation: renderer.gridAlignedCameraRotation
            )
            // A newly connected renderer must publish its retained rotation to
            // SwiftUI on the first real camera frame. Compass state is already
            // initialized below, but the external binding may belong to a
            // replacement representable and cannot be assumed current.
            lastPublishedCameraRotation = nil
            lastPublishedCompassInput = compassInput
            renderer.onRestingChange = { [weak host] isResting in
                host?.overlayRestingDidChange(isResting)
            }
            renderer.onCameraChange = { [weak self, weak host, weak renderer] in
                guard let self, let host, let renderer else { return }
                host.updateBasemap(camera: renderer.basemapCamera)
                host.updateAccessibility(renderer: renderer, scope: renderer.scope)
                let rotation = renderer.cameraRotation
                let compassInput = CompassInput(
                    rotation: rotation,
                    gridAlignedRotation: renderer.gridAlignedCameraRotation
                )
                if compassInput != self.lastPublishedCompassInput {
                    self.lastPublishedCompassInput = compassInput
                    host.updateCompass(
                        rotation: compassInput.rotation,
                        gridAlignedRotation: compassInput.gridAlignedRotation
                    )
                }
                if rotation != self.lastPublishedCameraRotation {
                    self.lastPublishedCameraRotation = rotation
                    self.onCameraRotationChange(rotation)
                }
            }
            renderer.onSemanticScopeChange = { [weak self] scope, mapID in
                guard let self else { return }
                switch scope {
                case .campus:
                    self.onShowCampus()
                case .venue:
                    if let mapID { self.onSelectVenue(mapID) }
                }
            }
            if MapAutopilot.isEnabled, autopilot == nil {
                let autopilot = MapAutopilot(
                    renderer: renderer,
                    view: host.mapView,
                    onStart: { [weak host] in host?.beginFrameLog() },
                    onFinish: { [weak host] in host?.finishFrameLog() }
                )
                autopilot.schedule()
                self.autopilot = autopilot
            }

            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 2
            pan.delegate = self

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.delegate = self

            let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotate(_:)))
            rotation.delegate = self

            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            tap.delegate = self

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = self
            tap.require(toFail: doubleTap)

            let longPress = UILongPressGestureRecognizer(
                target: self, action: #selector(longPress(_:)))
            longPress.minimumPressDuration = 0.55
            longPress.allowableMovement = 18
            longPress.delegate = self

            [pan, pinch, rotation, tap, doubleTap, longPress].forEach(
                host.mapView.addGestureRecognizer)
            host.compassButton.addTarget(
                self, action: #selector(advanceCompassRotation), for: .touchUpInside)
            host.updateCompass(
                rotation: compassInput.rotation,
                gridAlignedRotation: compassInput.gridAlignedRotation
            )
            host.onActivateFacility = { [weak self] facility in
                self?.onSelectFacility(facility)
            }
            host.onActivateEventFeature = { [weak self] id in
                self?.onSelectFacility(nil)
                self?.onSelectVenueFacilities([])
                self?.onSelectEventFeature([id])
            }
            host.onActivateVenueFacilities = { [weak self] ids in
                self?.onSelectFacility(nil)
                self?.onSelectEventFeature([])
                self?.onSelectVenueFacilities(ids)
            }
            host.onActivateVenue = { [weak self, weak renderer] mapID in
                guard let self else { return }
                renderer?.requestVenue(mapID)
                self.onSelectVenue(mapID)
            }
        }

        func updateCallbacks(
            onSelectVenue: @escaping (Int) -> Void,
            onShowCampus: @escaping () -> Void,
            onSelectTable: @escaping (CatalogMapTable, Int) -> Void,
            onSelectLocatedUser: @escaping () -> Void,
            onSelectFacility: @escaping (BigSightFacilityLocation?) -> Void = { _ in },
            onSelectEventFeature: @escaping ([String]) -> Void = { _ in },
            onSelectVenueFacilities: @escaping ([String]) -> Void = { _ in },
            onCameraRotationChange: @escaping (CGFloat) -> Void,
            onLocate: @escaping (Int, CGPoint, CatalogMapTable, Int) -> Void
        ) {
            self.onSelectVenue = onSelectVenue
            self.onShowCampus = onShowCampus
            self.onSelectTable = onSelectTable
            self.onSelectLocatedUser = onSelectLocatedUser
            self.onSelectFacility = onSelectFacility
            self.onSelectEventFeature = onSelectEventFeature
            self.onSelectVenueFacilities = onSelectVenueFacilities
            self.onCameraRotationChange = onCameraRotationChange
            self.onLocate = onLocate
        }

        /// A finger that lands on a coasting map stops it at once, before
        /// any gesture is recognized, as in Apple Maps.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            renderer?.stopPanInertia()
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            let navigationTypes: [UIGestureRecognizer.Type] = [
                UIPanGestureRecognizer.self,
                UIPinchGestureRecognizer.self,
                UIRotationGestureRecognizer.self,
            ]
            let firstIsNavigation = navigationTypes.contains {
                gestureRecognizer.isKind(of: $0)
            }
            let secondIsNavigation = navigationTypes.contains {
                otherGestureRecognizer.isKind(of: $0)
            }
            return firstIsNavigation && secondIsNavigation
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            guard let mapView = host?.mapView, let renderer else { return }
            let now = CACurrentMediaTime()
            if gesture.state == .began { renderer.beginGesture() }
            // Read before `setTranslation`, which resets the velocity.
            let velocity = gesture.velocity(in: mapView)
            let translation = gesture.translation(in: mapView)
            if translation != .zero {
                renderer.pan(by: translation, in: mapView)
                gesture.setTranslation(.zero, in: mapView)
                lastPanMovementTime = now
            }
            if gesture.state == .ended || gesture.state == .cancelled {
                // A finger that rested before lifting is not a flick, even
                // if UIKit still reports the speed of its last movement.
                let rested = now - lastPanMovementTime > Self.flickRestInterval
                renderer.endPan(velocity: rested ? .zero : velocity, in: mapView)
            }
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let mapView = host?.mapView, let renderer else { return }
            if gesture.state == .began { renderer.beginGesture() }
            renderer.zoom(
                by: gesture.scale,
                around: gesture.location(in: mapView),
                in: mapView
            )
            gesture.scale = 1
            if gesture.state == .ended || gesture.state == .cancelled {
                renderer.endGesture()
            }
        }

        @objc private func rotate(_ gesture: UIRotationGestureRecognizer) {
            guard let mapView = host?.mapView, let renderer else { return }
            if gesture.state == .began { renderer.beginGesture() }
            renderer.rotate(
                by: gesture.rotation,
                around: gesture.location(in: mapView),
                in: mapView
            )
            gesture.rotation = 0
            if gesture.state == .ended || gesture.state == .cancelled {
                renderer.endGesture()
            }
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            guard let mapView = host?.mapView, let renderer else { return }
            let point = gesture.location(in: mapView)
            let hit = renderer.hit(at: point, in: mapView)
            // A tap anywhere but on a facility closes its callout.
            if case .facility(let facility) = hit {
                onSelectFacility(facility)
            } else {
                onSelectFacility(nil)
            }
            // Under a tap that opens no table or user: a base map facility
            // icon of the vector map shows its group's detail, an event
            // layer feature its own. A hall's purpose gives way to opening
            // the hall. In order: a first-aid room or a closed area's label
            // right under the finger (drawn over the icons); an icon right
            // under it; an entrance,
            // route or first-aid room in reach of it; an icon in reach of
            // it; then the event areas, which the icons cover.
            var venueFacilities: [String] = []
            var eventFeature: EventLayerHit?
            switch hit {
            case nil, .venue:
                let eventOnTop = host?.hasEventFeatureOverFacilities(at: point) == true
                if !eventOnTop {
                    venueFacilities = host?.venueFacilities(at: point, side: 0) ?? []
                }
                if venueFacilities.isEmpty {
                    eventFeature = host?.eventFeature(at: point)
                    if case .venue = hit, eventFeature?.isHallUse == true { eventFeature = nil }
                    if !eventOnTop, eventFeature?.isMark != true, let reach = host?.venueFacilities(at: point), !reach.isEmpty {
                        venueFacilities = reach
                        eventFeature = nil
                    }
                }
            default:
                break
            }
            onSelectVenueFacilities(venueFacilities)
            onSelectEventFeature(eventFeature?.ids ?? [])
            if !venueFacilities.isEmpty || eventFeature != nil { return }

            switch hit {
            case nil, .facility:
                break
            case .userLocation:
                onSelectLocatedUser()
            case .venue(let venue):
                renderer.requestVenue(venue.id)
                onSelectVenue(venue.id)
            case .table(let table, let subspace):
                onSelectTable(table, subspace)
            }
        }

        @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let mapView = host?.mapView, let renderer else { return }
            renderer.animatedZoom(by: 2, around: gesture.location(in: mapView), in: mapView)
        }

        @objc private func longPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began,
                let mapView = host?.mapView,
                let renderer,
                let location = renderer.locationHit(
                    at: gesture.location(in: mapView),
                    in: mapView
                )
            else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLocate(
                location.mapID,
                location.localPoint,
                location.table,
                location.subspace
            )
        }

        @objc private func advanceCompassRotation() {
            renderer?.advanceCompassRotation()
        }
    }
}

/// What the event layer's VoiceOver buttons depend on.
private struct EventAccessibilityKey: Equatable {
    let camera: UnifiedBasemapCamera?
    let bounds: CGRect
    let level: Int
    let day: Int?
    let time: String?
    let publishedAt: Date
}

/// The event layer features under a tap: their `id`s, topmost first, and
/// whether they are a hall's purpose, which gives way to opening the hall.
struct EventLayerHit: Equatable {
    let ids: [String]
    let isHallUse: Bool
    /// An entrance, a route or a first-aid room: a mark that a facility
    /// icon in reach of the finger does not take the tap from.
    var isMark = false
}

/// Load state of the MapLibre street basemap underneath the venue overlay.
/// The venue overlay never depends on it, so `.unavailable` only explains
/// the missing street context.
enum UnifiedBasemapState: Equatable {
    case loading
    case ready
    case unavailable
}

@MainActor
final class UnifiedMapHostView: UIView {
    /// Fallback only. Both appearances bundle their style so the map never
    /// needs the network before it can draw the venue context.
    private static let openStreetMapStyleURL = URL(string: "https://americanamap.org/style.json")!
    /// Tiles that have not rendered by then are treated as unreachable. The
    /// state still returns to `.ready` if MapLibre completes a render later.
    private static let basemapLoadTimeout: TimeInterval = 10
    /// The attribution button's `titleTextAttributesTransformer` makes UIKit
    /// build an `AttributeContainer` in the UIKit attribute scope. The first
    /// one in the process looks the scope up in the Swift conformance tables:
    /// about 30 ms on the main thread in the simulator, when the map view was
    /// made. Building one on a background thread before the map view exists
    /// leaves the runtime's cache warm, and the button draws the same.
    nonisolated static func prewarmChrome() {
        Task.detached(priority: .userInitiated) {
            _ = try? AttributeContainer([.font: UIFont.systemFont(ofSize: 11)], including: \.uiKit)
        }
    }

    private static let ambientCacheConfiguration: Void = {
        let cacheSize = UInt(150 * 1_024 * 1_024)
        let logger = Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "ComiNavi",
            category: "MapTileCache"
        )
        MLNOfflineStorage.shared.setMaximumAmbientCacheSize(cacheSize) { error in
            if let error {
                logger.error(
                    "Unable to configure the map tile cache: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }()

    let basemapView: MLNMapView
    /// `VectorBaseMapSwitch`, read once when the map is created: MapLibre
    /// draws the venue from our base map, and the scene hides the raster.
    let usesVectorBaseMap: Bool
    /// The level the vector venue shows (`docs/design/map-vector.md`,
    /// "Levels"). The level switcher (#82) sets it.
    var venueLevel = VenueStyleFilter.defaultLevel {
        didSet {
            guard venueLevel != oldValue else { return }
            applyVenueFilters()
        }
    }

    /// The movable partitions drawn as open; the others are walls.
    var openPartitions: Set<String> = [] {
        didSet {
            guard openPartitions != oldValue else { return }
            applyVenueFilters()
        }
    }

    /// The run-time venue sources made from the campus's tables
    /// (`VenueTableFeatures`), kept to fill a style that loads again.
    private(set) var venueTables: VenueTableFeatures.Output?
    /// The same sources as GeoJSON files, which MapLibre parses off the
    /// main thread; nil when they could not be written.
    private var venueTableFiles: VenueTableFeatures.Files?
    /// The event layer, its day, and the `"HH:MM"` that filters its time
    /// windows (`EventLayerFeatures.filterTime`).
    private var eventLayer: EventLayer?
    private var eventDay: Int?
    private var eventTime: String?
    private var eventLayerObject: [String: Any] = [:]
    private lazy var eventBaseMap: [String: Any] = (try? VenueBaseMap.load()) ?? [:]
    private var eventClock: Timer?
    /// The clock of the time windows; tests replace it.
    var now: () -> Date = Date.init
    private var venueTablesCampusID: BigSightCampusScene.ID?
    private var venueTablesTask: Task<Void, Never>?
    let mapView = MapCanvasView(frame: .zero)
    let compassButton = MapCompassButton(type: .system)
    private let dataAttributionButton = MapAttributionButton(type: .system)
    private let campusAccessibilityProxy = UIView(frame: .zero)
    private let venueAccessibilityProxy = UIView(frame: .zero)
    private var requestedBasemapCamera: UnifiedBasemapCamera?
    private var lastBasemapCamera: UnifiedBasemapCamera?
    private var appearance: UnifiedMapAppearance
    private var compassState = CompassState.north
    private let basemapStatusChip = MapStatusChip(
        text: String(localized: "Street map unavailable offline. The venue map still works.")
    )
    private let campusHintChip = MapStatusChip(
        text: String(localized: "Tap a hall to open its floor map")
    )
    private let statusChipStack = UIStackView()
    private let venueAccessibilityContainer = MapAccessibilityContainerView(frame: .zero)
    /// Frame timing for device measurements, with `-cominavi.map.frameLog YES`.
    private let frameLog: MapFrameLog? = MapFrameLog.isEnabled ? MapFrameLog() : nil

    /// Starts the frame log without a touch, for `MapAutopilot`.
    func beginFrameLog() {
        frameLog?.touchBegan()
    }

    /// Ends the frame log when `MapAutopilot` has run its script.
    func finishFrameLog() {
        frameLog?.finish()
    }

    /// The renderer and scope that the VoiceOver buttons describe, kept
    /// for when an assistive technology reads them.
    private weak var accessibilityRenderer: UnifiedBigSightScene?
    private var accessibilityScope: MapScreenModel.Scope?
    /// Rebuilds the VoiceOver buttons once the camera has settled, while
    /// VoiceOver or Switch Control runs.
    private var accessibilitySettle: DispatchWorkItem?
    private var venueAccessibilityElements: [Int: MapVenueAccessibilityElement] = [:]
    private var basemapTimeoutWorkItem: DispatchWorkItem?
    /// Opens a hall from its VoiceOver button, matching a tap on the badge.
    var onActivateVenue: ((Int) -> Void)?
    /// Shows a facility's callout from its VoiceOver button, matching a tap
    /// on its icon.
    var onActivateFacility: ((BigSightFacilityLocation) -> Void)?
    /// Shows an event layer feature's detail from its VoiceOver button,
    /// matching a tap on it.
    var onActivateEventFeature: ((String) -> Void)?
    /// Shows a base map facility group's detail from its VoiceOver button,
    /// matching a tap on its icon.
    var onActivateVenueFacilities: (([String]) -> Void)?
    /// The base map facilities that a closed area hides now, which their
    /// callout and VoiceOver leave out.
    private(set) var hiddenFacilityIDs: Set<String> = []
    var onHiddenFacilitiesChange: ((Set<String>) -> Void)?
    private var venueFacilityAccessibilityElements: [String: MapVenueAccessibilityElement] = [:]
    private var venueFacilityAccessibilityTargets: [(id: String, frame: CGRect)] = []
    private var venueFacilityAccessibilityKey: EventAccessibilityKey?
    private var eventAccessibilityElements: [String: MapVenueAccessibilityElement] = [:]
    private var eventAccessibilityTargets: [(id: String, frame: CGRect)] = []
    private var eventAccessibilityKey: EventAccessibilityKey?
    /// A source or filter change that MapLibre has yet to draw.
    private var eventAccessibilityPending = false
    /// How many more partial frames may still show that change.
    private var eventAccessibilityFramesLeft = 0
    private var eventAccessibilitySettle: DispatchWorkItem?
    private var facilityAccessibilityElements: [String: MapVenueAccessibilityElement] = [:]
    private static let campusHintSeenKey = "map.campusHallHint.seen"
    /// Cached because accessibility refreshes on every camera frame.
    private var hasSeenCampusHint = UserDefaults.standard.bool(
        forKey: UnifiedMapHostView.campusHintSeenKey
    )
    private(set) var basemapState = UnifiedBasemapState.loading
    /// Number of SwiftUI location buttons trailing the compass.
    private(set) var locationControlCount = 1
    private var compassTrailingConstraint: NSLayoutConstraint!

    private enum CompassState: Equatable {
        case north
        case gridAligned
        case free
    }

    init(
        frame: CGRect = .zero,
        appearance: UnifiedMapAppearance = .light,
        usesVectorBaseMap: Bool = VectorBaseMapSwitch.isEnabled
    ) {
        self.appearance = appearance
        _ = Self.ambientCacheConfiguration
        // A style that cannot be composed falls back to the current map as a
        // whole, so the scene keeps drawing the raster venue.
        if usesVectorBaseMap, let json = Self.vectorStyleJSON(for: appearance, level: VenueStyleFilter.defaultLevel) {
            // Venue labels draw offline from the first launch.
            BundledMapGlyphs.install()
            self.usesVectorBaseMap = true
            basemapView = MLNMapView(frame: .zero, styleJSON: json)
        } else {
            self.usesVectorBaseMap = false
            basemapView = MLNMapView(frame: .zero, styleURL: Self.rasterBasemapStyleURL(for: appearance))
        }
        super.init(frame: frame)
        backgroundColor = appearance.palette.mapBackground

        basemapView.translatesAutoresizingMaskIntoConstraints = false
        basemapView.isUserInteractionEnabled = false
        basemapView.automaticallyAdjustsContentInset = false
        basemapView.contentInset = .zero
        basemapView.maximumZoomLevel = 25.5
        basemapView.logoView.isHidden = true
        basemapView.attributionButton.isHidden = true
        basemapView.compassView.isHidden = true
        basemapView.delegate = self
        // MapLibre exposes its own zoom slider, compass, and attribution
        // elements even when they are visually hidden. The SpriteKit canvas
        // already describes the map, so the basemap stays silent.
        basemapView.accessibilityElementsHidden = true
        addSubview(basemapView)

        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.backgroundColor = .clear
        mapView.allowsTransparency = true
        mapView.isOpaque = false
        mapView.isAccessibilityElement = true
        mapView.accessibilityIdentifier = "unified-map-canvas"
        mapView.accessibilityHint = String(
            localized:
                "Drag to move, pinch to zoom, rotate with two fingers, or tap a venue or table."
        )
        mapView.accessibilityValueProvider = { [weak self] in
            self?.accessibilityRenderer?.accessibilitySummary
        }
        addSubview(mapView)

        // Holds one button element per visible hall badge, read right after
        // the canvas itself.
        venueAccessibilityContainer.translatesAutoresizingMaskIntoConstraints = false
        venueAccessibilityContainer.backgroundColor = .clear
        venueAccessibilityContainer.isUserInteractionEnabled = false
        venueAccessibilityContainer.isAccessibilityElement = false
        venueAccessibilityContainer.rebuild = { [weak self] in
            self?.rebuildAccessibilityElements(announcesChanges: false)
        }
        addSubview(venueAccessibilityContainer)
        if let frameLog {
            addSubview(MapFrameLog.View(log: frameLog))
            let touches = MapFrameLog.TouchObserver(target: nil, action: nil)
            touches.onTouch = { [weak frameLog] in frameLog?.touchBegan() }
            addGestureRecognizer(touches)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(assistiveTechnologyStatusDidChange),
            name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(assistiveTechnologyStatusDidChange),
            name: UIAccessibility.switchControlStatusDidChangeNotification, object: nil)

        for proxy in [campusAccessibilityProxy, venueAccessibilityProxy] {
            proxy.translatesAutoresizingMaskIntoConstraints = false
            proxy.backgroundColor = .clear
            proxy.isUserInteractionEnabled = false
            addSubview(proxy)
            NSLayoutConstraint.activate([
                proxy.leadingAnchor.constraint(equalTo: leadingAnchor),
                proxy.trailingAnchor.constraint(equalTo: trailingAnchor),
                proxy.topAnchor.constraint(equalTo: topAnchor),
                proxy.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        // The proxies keep their scope-specific identifiers for automation,
        // but VoiceOver reads only `mapView` so the canvas is announced once.
        campusAccessibilityProxy.isAccessibilityElement = false
        campusAccessibilityProxy.accessibilityIdentifier = "campus-map-canvas"
        venueAccessibilityProxy.isAccessibilityElement = false
        venueAccessibilityProxy.accessibilityIdentifier = "interactive-map-canvas"

        // The compass draws its own material circle, so it matches the
        // SwiftUI location buttons beside it.
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        compassButton.configuration = configuration
        compassButton.accessibilityLabel = String(localized: "Align map to venue grid")
        compassButton.accessibilityIdentifier = "map-compass-button"
        compassButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(compassButton)

        var attributionConfiguration = UIButton.Configuration.plain()
        attributionConfiguration.title = "© OpenStreetMap"
        attributionConfiguration.baseForegroundColor = .secondaryLabel
        attributionConfiguration.titleTextAttributesTransformer =
            UIConfigurationTextAttributesTransformer {
                incoming in
                var outgoing = incoming
                // Caption 2 follows Dynamic Type. The 13 pt cap keeps the
                // credit one compact line beside the bottom controls at
                // accessibility sizes, so it does not cover the map.
                outgoing.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
                    for: .systemFont(ofSize: 11, weight: .regular),
                    maximumPointSize: 13
                )
                return outgoing
            }
        attributionConfiguration.contentInsets = NSDirectionalEdgeInsets(
            top: Spacing.xSmall,
            leading: Spacing.small,
            bottom: Spacing.xSmall,
            trailing: Spacing.small
        )
        dataAttributionButton.configuration = attributionConfiguration
        dataAttributionButton.contentHorizontalAlignment = .trailing
        dataAttributionButton.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.72)
        // A pill, like the other floating map chrome. The button sets the
        // capsule radius from its height in `layoutSubviews`.
        dataAttributionButton.layer.cornerCurve = .continuous
        dataAttributionButton.accessibilityLabel = String(localized: "Map data attribution")
        dataAttributionButton.accessibilityValue =
            self.usesVectorBaseMap
            ? "OpenStreetMap, OpenStreetMap US, OpenMapTiles, MapLibre, and \(VectorVenueAttribution.accessibilityName)"
            : "OpenStreetMap, OpenStreetMap US, OpenMapTiles, and MapLibre"
        dataAttributionButton.accessibilityIdentifier = "map-data-attribution-button"
        dataAttributionButton.translatesAutoresizingMaskIntoConstraints = false
        updateAttributionMenu()
        dataAttributionButton.showsMenuAsPrimaryAction = true
        addSubview(dataAttributionButton)

        campusHintChip.accessibilityIdentifier = "map-campus-hint"
        campusHintChip.isHidden = true
        basemapStatusChip.accessibilityIdentifier = "map-basemap-status"
        basemapStatusChip.isHidden = true
        statusChipStack.axis = .vertical
        statusChipStack.alignment = .leading
        statusChipStack.spacing = MapChromeLayout.controlSpacing
        statusChipStack.isUserInteractionEnabled = false
        // The chips stack up from the bottom of the map; past AX1 they
        // reach under the top panel.
        statusChipStack.maximumContentSizeCategory = .accessibilityMedium
        statusChipStack.translatesAutoresizingMaskIntoConstraints = false
        statusChipStack.addArrangedSubview(campusHintChip)
        statusChipStack.addArrangedSubview(basemapStatusChip)
        addSubview(statusChipStack)

        compassTrailingConstraint = compassButton.trailingAnchor.constraint(
            equalTo: safeAreaLayoutGuide.trailingAnchor,
            constant: -MapChromeLayout.adjacentChromeTrailingInset(
                locationControlCount: locationControlCount
            )
        )

        NSLayoutConstraint.activate([
            basemapView.leadingAnchor.constraint(equalTo: leadingAnchor),
            basemapView.trailingAnchor.constraint(equalTo: trailingAnchor),
            basemapView.topAnchor.constraint(equalTo: topAnchor),
            basemapView.bottomAnchor.constraint(equalTo: bottomAnchor),
            mapView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mapView.topAnchor.constraint(equalTo: topAnchor),
            mapView.bottomAnchor.constraint(equalTo: bottomAnchor),
            compassButton.widthAnchor.constraint(equalToConstant: MapChromeLayout.controlSize),
            compassButton.heightAnchor.constraint(equalToConstant: MapChromeLayout.controlSize),
            compassTrailingConstraint,
            compassButton.bottomAnchor.constraint(
                equalTo: safeAreaLayoutGuide.bottomAnchor,
                constant: -MapChromeLayout.edgeInset
            ),
            dataAttributionButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor,
                constant: MapChromeLayout.edgeInset
            ),
            // The credit follows the compass, so the bottom row keeps one
            // gap size and one center line.
            dataAttributionButton.trailingAnchor.constraint(
                equalTo: compassButton.leadingAnchor,
                constant: -MapChromeLayout.controlSpacing
            ),
            dataAttributionButton.centerYAnchor.constraint(
                equalTo: compassButton.centerYAnchor
            ),
            venueAccessibilityContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            venueAccessibilityContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            venueAccessibilityContainer.topAnchor.constraint(equalTo: topAnchor),
            venueAccessibilityContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            statusChipStack.leadingAnchor.constraint(
                equalTo: safeAreaLayoutGuide.leadingAnchor,
                constant: MapChromeLayout.edgeInset
            ),
            // On the vector map the level switcher stands at the trailing
            // edge above the bottom row, so the chips stop before it.
            statusChipStack.trailingAnchor.constraint(
                lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor,
                constant: self.usesVectorBaseMap
                    ? -(MapChromeLayout.edgeInset + MapChromeLayout.controlSize + MapChromeLayout.controlSpacing)
                    : -MapChromeLayout.edgeInset
            ),
            // Sit above the bottom control row so the chips never cover the
            // compass, location buttons, or attribution.
            statusChipStack.bottomAnchor.constraint(
                equalTo: safeAreaLayoutGuide.bottomAnchor,
                constant: -(MapChromeLayout.edgeInset + MapChromeLayout.controlSize
                    + MapChromeLayout.controlSpacing)
            ),
        ])
        beginBasemapLoad()

        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        applyChromeAppearance()
        center.addObserver(
            self,
            selector: #selector(willEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The Low Power Mode frame-rate cap, or nil for the screen maximum.
    var frameRateCap: Int? {
        didSet {
            guard frameRateCap != oldValue else { return }
            applyPreferredFrameRate()
        }
    }

    /// The overlay and the basemap draw at the same rate: the screen's,
    /// or the Low Power Mode cap. MapLibre's own default is at most 60
    /// frames per second, so on a 120 Hz screen the venue, tables and
    /// labels it draws moved at half the rate of the markers above them
    /// (cominavi/cominavi#100, finding 2).
    private func applyPreferredFrameRate() {
        guard let screen = window?.windowScene?.screen else { return }
        let maximum = screen.maximumFramesPerSecond
        let rate = frameRateCap.map { min(max(1, $0), maximum) } ?? maximum
        if mapView.preferredFramesPerSecond != rate {
            mapView.preferredFramesPerSecond = rate
        }
        let basemapRate = Self.basemapFramesPerSecond(
            rate: rate, isOverlayResting: isOverlayResting, isBasemapIdle: isBasemapIdle)
        if basemapView.preferredFramesPerSecond != MLNMapViewPreferredFramesPerSecond(basemapRate) {
            basemapView.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(basemapRate)
        }
    }

    // MARK: A resting basemap

    /// MapLibre has no pause: its display link runs at
    /// `preferredFramesPerSecond` as long as the map is on screen, also when
    /// it has nothing to draw. That wakes the main thread 120 times a
    /// second and keeps a ProMotion screen at 120 Hz for a still map. Once
    /// the SpriteKit overlay rests and MapLibre reports that it is idle (no
    /// camera change, tile, transition or fade left), the link runs at this
    /// rate. A change on the overlay, or a frame that MapLibre starts on its
    /// own (a new source, a tile), restores the full rate first.
    static let restingBasemapFramesPerSecond = 10
    /// The basemap's rate: the map's rate, or the resting rate while both
    /// the overlay and MapLibre rest.
    static func basemapFramesPerSecond(rate: Int, isOverlayResting: Bool, isBasemapIdle: Bool) -> Int {
        isOverlayResting && isBasemapIdle ? min(rate, restingBasemapFramesPerSecond) : rate
    }
    /// The SpriteKit overlay has paused its view at rest.
    private var isOverlayResting = false
    /// MapLibre reported `mapViewDidBecomeIdle` and has started no frame
    /// since.
    private var isBasemapIdle = false

    func overlayRestingDidChange(_ isResting: Bool) {
        guard isOverlayResting != isResting else { return }
        isOverlayResting = isResting
        applyPreferredFrameRate()
    }

    fileprivate func basemapIdleDidChange(_ isIdle: Bool) {
        guard isBasemapIdle != isIdle else { return }
        isBasemapIdle = isIdle
        applyPreferredFrameRate()
    }

    /// The street layers of the loaded vector style
    /// (`streetLayerIdentifiers(in:)`); empty until a check reads them.
    private var streetLayerIDs: Set<String> = []

    /// The layers that draw the street tiles.
    static func streetLayerIdentifiers(in style: MLNStyle) -> Set<String> {
        Set(style.layers.compactMap { layer in
            (layer as? MLNVectorStyleLayer)?.sourceIdentifier == VectorVenueStyle.streetSourceID
                ? layer.identifier : nil
        })
    }

    /// When `markStreetMapReadyIfDrawn` last looked.
    private var lastStreetCheck: CFTimeInterval = 0

    /// With a weak signal one street tile can fail while the others draw.
    /// MapLibre then reports no full render, and after `basemapLoadTimeout`
    /// the map said the street map was unavailable over a street map it had
    /// drawn. A street feature on screen shows that the tiles arrive.
    /// Offline none draws, and the notice stays. Until the map is ready, the
    /// timeout and the drawn frames (at most once a second) look.
    @discardableResult
    private func markStreetMapReadyIfDrawn(throttled: Bool = false) -> Bool {
        guard usesVectorBaseMap, basemapState != .ready, basemapView.bounds.width > 1 else { return false }
        let now = CACurrentMediaTime()
        if throttled, now - lastStreetCheck < 1 { return false }
        lastStreetCheck = now
        // In a weak-signal probe, `didFinishLoading` had not named the first
        // style's layers when the checks ran, so the check reads them too.
        if streetLayerIDs.isEmpty, let style = basemapView.style {
            streetLayerIDs = Self.streetLayerIdentifiers(in: style)
        }
        guard !streetLayerIDs.isEmpty else { return false }
        let drawn = basemapView.visibleFeatures(in: basemapView.bounds, styleLayerIdentifiers: streetLayerIDs)
        guard !drawn.isEmpty else { return false }
        setBasemapState(.ready)
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        (mapView.scene as? UnifiedBigSightScene)?.setNeedsRender()
        applyPreferredFrameRate()
        synchronizeBasemapFromScene()
        updateReservedChrome()

        // SpriteKit applies `.resizeFill` after the SKView receives its final
        // bounds. Re-read the fitted camera on the next main-loop turn so the
        // first MapLibre frame cannot remain at its default world camera.
        DispatchQueue.main.async { [weak self] in
            self?.synchronizeBasemapFromScene()
        }
    }

    /// Tells the renderer which screen rects the UIKit chrome covers: the
    /// bottom row of attribution and compass, and any visible status chip.
    /// The SKView fills this view, so the frames need no conversion.
    private func updateReservedChrome() {
        guard let renderer = mapView.scene as? UnifiedBigSightScene else { return }
        var rects = [dataAttributionButton.frame.union(compassButton.frame)]
        if statusChipStack.arrangedSubviews.contains(where: { !$0.isHidden }) {
            rects.append(statusChipStack.frame)
        }
        renderer.hostChromeRects = rects.filter { !$0.isEmpty }
    }

    func updateAppearance(_ appearance: UnifiedMapAppearance) {
        guard self.appearance != appearance else { return }
        self.appearance = appearance
        backgroundColor = appearance.palette.mapBackground
        applyChromeAppearance()
        if usesVectorBaseMap, let json = Self.vectorStyleJSON(for: appearance, level: venueLevel) {
            basemapView.styleJSON = json
        } else {
            basemapView.styleURL = Self.rasterBasemapStyleURL(for: appearance)
        }
        beginBasemapLoad()
        lastBasemapCamera = nil
        applyRequestedBasemapCamera()
    }

    /// Places the campus's tables, block letters and hall codes on the
    /// vector map. The work (free spots for the labels) runs off the main
    /// thread once per campus.
    func updateVenueTables(campus: BigSightCampusScene) {
        guard usesVectorBaseMap, campus.id != venueTablesCampusID else { return }
        venueTablesCampusID = campus.id
        venueTablesTask?.cancel()
        let venues = campus.venues
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        venueTablesTask = Task { [weak self] in
            let (output, files) = await Task.detached(priority: .userInitiated) {
                let output = VenueTableFeatures.make(
                    venues: venues, baseMap: (try? VenueBaseMap.load()) ?? [:], language: language)
                return (output, VenueTableFeatures.writeFiles(output))
            }.value
            guard !Task.isCancelled, let self else { return }
            self.venueTables = output
            self.venueTableFiles = files
            self.applyVenueTables()
        }
    }

    private func applyVenueTables() {
        guard usesVectorBaseMap, let style = basemapView.style, let venueTables else { return }
        if let files = venueTableFiles {
            for (id, url) in [
                (VectorVenueStyle.tablesSourceID, files.tables),
                (VectorVenueStyle.spaceNumbersSourceID, files.numbers),
                (VectorVenueStyle.blockLabelsSourceID, files.labels),
            ] {
                guard let source = style.source(withIdentifier: id) as? MLNShapeSource, source.url != url else {
                    continue
                }
                source.url = url
            }
            return
        }
        for (id, collection) in [
            (VectorVenueStyle.tablesSourceID, venueTables.tables),
            (VectorVenueStyle.spaceNumbersSourceID, venueTables.numbers),
            (VectorVenueStyle.blockLabelsSourceID, venueTables.labels),
        ] {
            guard let source = style.source(withIdentifier: id) as? MLNShapeSource,
                let shape = try? MLNShape(
                    data: VenueTableFeatures.data(collection),
                    encoding: String.Encoding.utf8.rawValue
                )
            else { continue }
            source.shape = shape
        }
    }

    private func beginBasemapLoad() {
        basemapTimeoutWorkItem?.cancel()
        // Keep showing `.unavailable` across a style swap while offline; a
        // successful render clears it.
        if basemapState != .unavailable { setBasemapState(.loading) }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.basemapState == .loading else { return }
            if self.markStreetMapReadyIfDrawn() { return }
            self.setBasemapState(.unavailable)
        }
        basemapTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.basemapLoadTimeout, execute: timeout)
    }

    fileprivate func setBasemapState(_ state: UnifiedBasemapState) {
        if state != .loading {
            basemapTimeoutWorkItem?.cancel()
            basemapTimeoutWorkItem = nil
        }
        guard state != basemapState else { return }
        basemapState = state
        let isHidden = state != .unavailable
        guard basemapStatusChip.isHidden != isHidden else { return }
        basemapStatusChip.isHidden = isHidden
        setNeedsLayout()
        if !isHidden {
            UIAccessibility.post(notification: .announcement, argument: basemapStatusChip.text)
        }
    }

    @objc private func didEnterBackground() {
        if let renderer = mapView.scene as? UnifiedBigSightScene {
            renderer.isRenderingSuspended = true
        } else {
            mapView.isPaused = true
        }
        basemapView.isHidden = true
    }

    @objc private func willEnterForeground() {
        if let renderer = mapView.scene as? UnifiedBigSightScene {
            renderer.isRenderingSuspended = false
        } else {
            mapView.isPaused = false
        }
        basemapView.isHidden = false
        updateEventTime()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        eventClock?.invalidate()
        eventClock = nil
        guard window != nil, usesVectorBaseMap else { return }
        updateEventTime()
        // A time window opens or closes on a minute; checking twice a
        // minute keeps the map at most 30 s behind.
        let clock = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateEventTime() }
        }
        clock.tolerance = 5
        RunLoop.main.add(clock, forMode: .common)
        eventClock = clock
    }

    // MARK: Event layer

    /// Draws `layer` for event day `day`, or nothing for nil.
    func updateEventLayer(_ layer: EventLayer?, day: Int?) {
        guard usesVectorBaseMap, layer != eventLayer || day != eventDay else { return }
        let layerChanged = layer != eventLayer
        eventLayer = layer
        eventDay = layer == nil ? nil : day
        if layerChanged {
            eventLayerObject =
                layer.flatMap { try? JSONSerialization.jsonObject(with: $0.data) as? [String: Any] } ?? [:]
            updateAttributionMenu()
        }
        eventTime = layer.flatMap { EventLayerFeatures.filterTime(layer: $0, day: eventDay, now: now()) }
        applyEventLayer()
        applyVenueFilters()
    }

    /// Follows the clock into and out of the time windows of today's
    /// features.
    func updateEventTime() {
        guard let eventLayer else { return }
        let time = EventLayerFeatures.filterTime(layer: eventLayer, day: eventDay, now: now())
        guard time != eventTime else { return }
        eventTime = time
        applyEventLayer()
        applyVenueFilters()
    }

    /// Fills `venue-event` and `venue-hall-use` from the event layer.
    private func applyEventLayer() {
        guard usesVectorBaseMap, let style = basemapView.style else { return }
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        let empty: [String: Any] = ["type": "FeatureCollection", "features": [Any]()]
        var collections = [(EventLayerFeatures.eventSourceID, empty), (EventLayerFeatures.hallUseSourceID, empty)]
        if let eventLayer {
            collections = [
                (
                    EventLayerFeatures.eventSourceID,
                    EventLayerFeatures.eventCollection(
                        layer: eventLayer,
                        data: eventLayerObject,
                        baseMap: eventBaseMap,
                        language: language
                    )
                ),
                (
                    EventLayerFeatures.hallUseSourceID,
                    EventLayerFeatures.hallUseCollection(
                        layer: eventLayer,
                        baseMap: eventBaseMap,
                        day: eventDay,
                        time: eventTime,
                        language: language
                    )
                ),
            ]
        }
        for (id, collection) in collections {
            guard let source = style.source(withIdentifier: id) as? MLNShapeSource,
                let shape = try? MLNShape(
                    data: EventLayerFeatures.data(collection),
                    encoding: String.Encoding.utf8.rawValue
                )
            else { continue }
            source.shape = shape
        }
        markEventAccessibilityStale()
    }

    /// Sets every venue layer's filter for the level, and the event layer's
    /// day and time.
    private func applyVenueFilters() {
        guard usesVectorBaseMap, let style = basemapView.style else { return }
        let hiddenFacilityIDs =
            eventLayer.map {
                EventLayerFeatures.closedFacilityIDs(
                    layer: $0,
                    data: eventLayerObject,
                    baseMap: eventBaseMap,
                    level: venueLevel,
                    day: eventDay,
                    time: eventTime
                )
            } ?? []
        VectorVenueStyle.apply(
            level: venueLevel,
            day: eventDay,
            time: eventTime,
            hiddenFacilityIDs: hiddenFacilityIDs,
            openPartitions: openPartitions,
            to: style
        )
        if Set(hiddenFacilityIDs) != self.hiddenFacilityIDs {
            self.hiddenFacilityIDs = Set(hiddenFacilityIDs)
            onHiddenFacilitiesChange?(self.hiddenFacilityIDs)
        }
        markEventAccessibilityStale()
    }

    private func markEventAccessibilityStale() {
        eventAccessibilityPending = true
        eventAccessibilityFramesLeft = 30
        // A last pass once the tiles had time to finish: a fade can use up
        // the frame passes before a slow tile shows the change.
        eventAccessibilitySettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // The frame passes still run after this one: a later frame may
            // show the change first.
            let pending = self.eventAccessibilityPending
            self.refreshEventAccessibilityIfPending(force: true)
            self.eventAccessibilityPending = pending
        }
        eventAccessibilitySettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: settle)
    }

    fileprivate func refreshEventAccessibilityAfterFrame(fullyRendered: Bool) {
        guard eventAccessibilityPending else { return }
        refreshEventAccessibilityIfPending(force: true)
        eventAccessibilityFramesLeft -= 1
        // Keep finding them on the next frames until one is full: a
        // partial frame may not show the change yet.
        if !fullyRendered, eventAccessibilityFramesLeft > 0 {
            eventAccessibilityPending = true
        }
    }

    /// Finds the event features on screen again after a render that shows a
    /// change (`eventAccessibilityPending`), or after any full render.
    fileprivate func refreshEventAccessibilityIfPending(force: Bool) {
        guard eventLayer != nil || usesVectorBaseMap || eventAccessibilityPending,
            force || eventAccessibilityPending,
            let renderer = mapView.scene as? UnifiedBigSightScene
        else { return }
        eventAccessibilityPending = false
        eventAccessibilityKey = nil
        venueFacilityAccessibilityKey = nil
        updateAccessibility(renderer: renderer, scope: renderer.scope)
    }

    /// The credits of the map data. With the event layer, the menu also
    /// states the date of its official information and that staff
    /// directions on the day take priority.
    private func updateAttributionMenu() {
        let credits = [
            attributionAction(
                title: "OpenStreetMap US Tileservice",
                url: "https://tiles.openstreetmap.us"
            ),
            attributionAction(
                title: "OpenStreetMap contributors",
                url: "https://www.openstreetmap.org/copyright"
            ),
            attributionAction(title: "OpenMapTiles", url: "https://www.openmaptiles.org"),
            attributionAction(title: "MapLibre", url: "https://maplibre.org"),
        ] + (usesVectorBaseMap
            ? [attributionAction(title: VectorVenueAttribution.gsiCredit, url: VectorVenueAttribution.gsiURL)]
            : [])
        var children: [UIMenuElement] = [UIMenu(options: .displayInline, children: credits)]
        if let eventLayer {
            // Enabled, so that it reads at full contrast; a tap leaves the
            // menu open on it.
            let information = UIAction(
                title: EventLayerFeatures.informationText(asOf: eventLayer.informationAsOf),
                attributes: .keepsMenuPresented
            ) { _ in }
            children.append(UIMenu(options: .displayInline, children: [information]))
        }
        dataAttributionButton.menu = UIMenu(title: String(localized: "Map data attribution"), children: children)
    }

    /// The event layer feature drawn under `point`: an entrance or a route
    /// first, then a waiting line or an area, then a hall's purpose.
    func eventFeature(at point: CGPoint) -> EventLayerHit? {
        guard usesVectorBaseMap, eventLayer != nil else { return nil }
        let target = CGRect(
            x: point.x - HitArea.minimum / 2,
            y: point.y - HitArea.minimum / 2,
            width: HitArea.minimum,
            height: HitArea.minimum
        )
        let groups: [(layers: Set<String>, rect: CGRect?)] = [
            // Marks, before the areas: see `EventLayerHit.isMark`.
            // A placed label first: two entrances at one point, one until
            // and one from the same time, both draw outside an event day,
            // and the label on screen names the one to open.
            ([VectorVenueStyle.entranceLabelLayerID], target),
            (["venue-event-entrance"], target),
            ([VectorVenueStyle.routeLinkLayerID, "venue-event-route-line", "venue-event-route-arrow"], target),
            // A closed area's label can reach past a narrow area: its text
            // at the tap point first, then the fills, then the label in
            // reach of the finger.
            ([VectorVenueStyle.closedLabelLayerID], nil),
            // A first-aid room's icon is small: in reach of the finger.
            ([VectorVenueStyle.firstAidLayerID], target),
            (["venue-event-queue-fill", "venue-event-area-fill", VectorVenueStyle.closedFillLayerID], nil),
            ([VectorVenueStyle.closedLabelLayerID], target),
            ([VectorVenueStyle.hallUseFillLayerID, VectorVenueStyle.hallUseLabelLayerID], nil),
        ]
        for group in groups {
            let features =
                group.rect.map { basemapView.visibleFeatures(in: $0, styleLayerIdentifiers: group.layers) }
                ?? basemapView.visibleFeatures(at: point, styleLayerIdentifiers: group.layers)
            // Every feature of the group, once each: a waiting area and a
            // cosplay area can share one polygon, and both have a detail.
            var ids: [String] = []
            for feature in features {
                if let id = feature.attribute(forKey: EventLayerFeatures.featureIDProperty) as? String,
                    !ids.contains(id)
                {
                    ids.append(id)
                }
            }
            if !ids.isEmpty {
                return EventLayerHit(
                    ids: ids,
                    isHallUse: group.layers.contains(VectorVenueStyle.hallUseFillLayerID),
                    isMark: !group.layers.isDisjoint(with: Self.eventMarkLayerIDs)
                )
            }
        }
        return nil
    }

    /// The event layers whose features are marks (`EventLayerHit.isMark`).
    private static let eventMarkLayerIDs: Set<String> = [
        VectorVenueStyle.entranceLabelLayerID, "venue-event-entrance", VectorVenueStyle.routeLinkLayerID,
        "venue-event-route-line", "venue-event-route-arrow", VectorVenueStyle.firstAidLayerID,
    ]

    /// Whether a first-aid room or a closed area's label is drawn right
    /// under `point`: of the event layer, only these are drawn over the
    /// facility icons. The entrances and routes are drawn under them.
    func hasEventFeatureOverFacilities(at point: CGPoint) -> Bool {
        guard usesVectorBaseMap, eventLayer != nil else { return false }
        return !basemapView.visibleFeatures(at: point, styleLayerIdentifiers: Self.eventLayerIDsOverFacilities).isEmpty
    }

    /// The event layers drawn over the facility icons.
    nonisolated static let eventLayerIDsOverFacilities: Set<String> = [
        VectorVenueStyle.firstAidLayerID, VectorVenueStyle.closedLabelLayerID,
    ]

    /// The group of the base map facility icon under a tap, in a target of
    /// `side` points around the finger (44 by default; 0 is the icon right
    /// under it): the icon nearest to it. Empty when none.
    func venueFacilities(at point: CGPoint, side: CGFloat = HitArea.minimum) -> [String] {
        guard usesVectorBaseMap else { return [] }
        let layers: Set<String> = [VectorVenueStyle.facilityIconLayerID]
        let features =
            side > 0
            ? basemapView.visibleFeatures(
                in: CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                styleLayerIdentifiers: layers)
            : basemapView.visibleFeatures(at: point, styleLayerIdentifiers: layers)
        let nearest = features
            .compactMap { feature -> (id: String, distance: CGFloat)? in
                guard let id = Self.venueFeatureID(feature) else { return nil }
                let center = basemapView.convert(feature.coordinate, toPointTo: self)
                // Right under the finger: on the icon itself, not on the
                // padding that MapLibre adds around it.
                if side == 0, max(abs(center.x - point.x), abs(center.y - point.y)) > FacilityIcons.table.size / 2 {
                    return nil
                }
                return (id, hypot(center.x - point.x, center.y - point.y))
            }
            .min { $0.distance < $1.distance }
        return nearest.map { VenueFacilityDetails.groupIDs(of: $0.id) } ?? []
    }

    /// A base map feature's `id` property.
    private static func venueFeatureID(_ feature: MLNFeature) -> String? {
        (feature.attribute(forKey: "id") as? String) ?? (feature.identifier as? String)
    }

    /// One button per base map facility icon on screen, read with the halls
    /// and the event layer, that opens its group's detail as a tap does.
    private func venueFacilityAccessibilityElementsOnScreen() -> [MapVenueAccessibilityElement] {
        guard usesVectorBaseMap, bounds.width > 1 else { return [] }
        let key = EventAccessibilityKey(
            camera: lastBasemapCamera, bounds: bounds, level: venueLevel, day: eventDay, time: eventTime,
            publishedAt: eventLayer?.publishedAt ?? .distantPast
        )
        if key != venueFacilityAccessibilityKey {
            venueFacilityAccessibilityKey = key
            var frames: [String: CGRect] = [:]
            var order: [String] = []
            for feature in basemapView.visibleFeatures(in: bounds, styleLayerIdentifiers: [VectorVenueStyle.facilityIconLayerID]) {
                guard let id = Self.venueFeatureID(feature), frames[id] == nil else { continue }
                let center = basemapView.convert(feature.coordinate, toPointTo: self)
                // An icon whose point is off screen is not read either.
                guard bounds.contains(center) else { continue }
                order.append(id)
                frames[id] = CGRect(x: center.x, y: center.y, width: 0, height: 0)
            }
            venueFacilityAccessibilityTargets = order.compactMap { id in frames[id].map { (id, $0) } }
        }
        let minimumSide = MapChromeLayout.controlSize
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        return venueFacilityAccessibilityTargets.compactMap { target in
            let ids = VenueFacilityDetails.groupIDs(of: target.id)
            let details = VenueFacilityDetails.details(
                ids: ids, level: venueLevel, hidden: hiddenFacilityIDs, language: language)
            guard let first = details.first else { return nil }
            let element =
                venueFacilityAccessibilityElements[target.id]
                ?? MapVenueAccessibilityElement(accessibilityContainer: venueAccessibilityContainer)
            venueFacilityAccessibilityElements[target.id] = element
            // "Accessible toilet, Toilets (men)": every name of the group.
            element.accessibilityLabel = details.map(\.title).joined(separator: ", ")
            element.accessibilityValue = [first.kind, VenueLevels.accessibilityName(venueLevel)].joined(separator: ", ")
            element.accessibilityHint = String(
                localized: "Shows its details and official source.",
                comment: "VoiceOver hint of a facility on the vector map: a toilet, a shop, first aid"
            )
            element.accessibilityTraits = .button
            element.accessibilityIdentifier = "map-venue-facility-\(target.id)"
            element.accessibilityFrameInContainerSpace = target.frame.insetBy(
                dx: min(0, (target.frame.width - minimumSide) / 2),
                dy: min(0, (target.frame.height - minimumSide) / 2)
            )
            element.onActivate = { [weak self] in
                self?.onActivateVenueFacilities?(ids)
            }
            return element
        }
    }

    /// The event layer features on screen, for VoiceOver: each feature
    /// once, with the screen rect of its drawn part.
    private func visibleEventFeatures() -> [(id: String, frame: CGRect)] {
        guard usesVectorBaseMap, eventLayer != nil, bounds.width > 1 else { return [] }
        let layers: Set<String> = [
            VectorVenueStyle.entranceLabelLayerID, "venue-event-entrance",
            VectorVenueStyle.routeLinkLayerID, "venue-event-route-line",
            "venue-event-queue-fill", "venue-event-area-fill", VectorVenueStyle.closedFillLayerID,
            VectorVenueStyle.closedLabelLayerID, VectorVenueStyle.firstAidLayerID,
            VectorVenueStyle.hallUseFillLayerID,
        ]
        var frames: [String: CGRect] = [:]
        var order: [String] = []
        for feature in basemapView.visibleFeatures(in: bounds, styleLayerIdentifiers: layers) {
            guard let id = feature.attribute(forKey: EventLayerFeatures.featureIDProperty) as? String else { continue }
            let frame: CGRect
            if let shape = feature as? MLNShape & MLNOverlay {
                frame = basemapView.convert(shape.overlayBounds, toRectTo: self)
            } else {
                let center = basemapView.convert(feature.coordinate, toPointTo: self)
                frame = CGRect(x: center.x, y: center.y, width: 0, height: 0)
            }
            if frames[id] == nil { order.append(id) }
            frames[id] = frames[id].map { $0.union(frame) } ?? frame
        }
        return order.compactMap { id in
            guard let frame = frames[id]?.intersection(bounds), !frame.isNull else { return nil }
            return (id, frame)
        }
    }

    func updateCompass(rotation: CGFloat, gridAlignedRotation: CGFloat) {
        let state: CompassState
        if MapCameraMath.isRotation(rotation, alignedWith: gridAlignedRotation) {
            state = .gridAligned
        } else if MapCameraMath.isRotation(rotation, alignedWith: 0) {
            state = .north
        } else {
            state = .free
        }
        if state != compassState {
            compassState = state
            updateCompassAccessibility()
            applyCompassAppearance()
        }
        compassButton.updateIndicator(
            rotation: MapCameraMath.northIndicatorRotation(mapRotation: rotation)
        )
    }

    /// Moves the compass next to the visible location buttons, so the gap
    /// between every bottom control stays `MapChromeLayout.controlSpacing`.
    func updateLocationControlCount(_ count: Int) {
        guard count != locationControlCount else { return }
        locationControlCount = count
        compassTrailingConstraint.constant =
            -MapChromeLayout.adjacentChromeTrailingInset(locationControlCount: count)
        setNeedsLayout()
    }

    func updateBasemap(camera: UnifiedBasemapCamera) {
        requestedBasemapCamera = camera
        applyRequestedBasemapCamera()
    }

    private func synchronizeBasemapFromScene() {
        if let renderer = mapView.scene as? UnifiedBigSightScene {
            requestedBasemapCamera = renderer.basemapCamera
        }
        applyRequestedBasemapCamera()
    }

    private func applyRequestedBasemapCamera() {
        guard bounds.width > 1,
            bounds.height > 1,
            let camera = requestedBasemapCamera,
            camera != lastBasemapCamera
        else { return }
        lastBasemapCamera = camera
        basemapView.setCenter(
            camera.coordinate,
            zoomLevel: camera.zoomLevel,
            direction: camera.direction,
            animated: false
        )
    }

    private func applyChromeAppearance() {
        let palette = appearance.palette
        applyCompassAppearance()

        var attributionConfiguration = dataAttributionButton.configuration
        attributionConfiguration?.baseForegroundColor = palette.secondaryText
        dataAttributionButton.configuration = attributionConfiguration
        dataAttributionButton.backgroundColor = palette.chromeBackground.withAlphaComponent(0.76)
    }

    private func applyCompassAppearance() {
        let palette = appearance.palette
        var compassConfiguration = compassButton.configuration
        compassConfiguration?.baseForegroundColor = palette.primaryText
        compassButton.configuration = compassConfiguration
        compassButton.updateIndicatorColor(
            palette.primaryText,
            isGridAligned: compassState == .gridAligned
        )
    }

    private func updateCompassAccessibility() {
        switch compassState {
        case .north:
            compassButton.accessibilityLabel = String(localized: "Align map to venue grid")
        case .gridAligned, .free:
            compassButton.accessibilityLabel = String(localized: "Reset map to north")
        }
        compassButton.accessibilityValue = compassState == .gridAligned
            ? String(localized: "Grid aligned")
            : nil
    }

    /// Americana under the vector venue, or nil (and the Americana style
    /// alone) when a bundled file is missing or malformed.
    private static func vectorStyleJSON(for appearance: UnifiedMapAppearance, level: Int) -> String? {
        do {
            return try VectorVenueStyle.cachedStyleJSON(for: appearance, level: level)
        } catch {
            // Logged, not asserted, so Debug builds reach the fallback too.
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "ComiNavi", category: "VectorVenueMap").error(
                "Unable to compose the vector venue style: \(String(describing: error), privacy: .public)"
            )
            return nil
        }
    }

    /// The street basemap under the raster venue map. A Debug launch switch
    /// blanks it for screenshots (`BlankBasemapForUITesting`).
    private static func rasterBasemapStyleURL(for appearance: UnifiedMapAppearance) -> URL {
        #if DEBUG
        if let blank = BlankBasemapForUITesting.styleURL(for: appearance) { return blank }
        #endif
        return styleURL(for: appearance)
    }

    private static func styleURL(for appearance: UnifiedMapAppearance) -> URL {
        let name = appearance == .dark ? "AmericanaDark" : "AmericanaLight"
        if let direct = Bundle.main.url(
            forResource: name,
            withExtension: "json",
            subdirectory: "MapStyles"
        ) ?? Bundle.main.url(forResource: name, withExtension: "json") {
            return direct
        }
        let fileName = "\(name).json"
        if let resourceURL = Bundle.main.resourceURL,
            let enumerator = FileManager.default.enumerator(
                at: resourceURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        {
            for case let url as URL in enumerator where url.lastPathComponent == fileName {
                return url
            }
        }
        assertionFailure("Missing bundled \(fileName) map style")
        return openStreetMapStyleURL
    }

    func alignmentResidual(
        at campusPoint: CGPoint,
        renderer: UnifiedBigSightScene
    ) -> CGVector {
        let geographic = BigSightCampusLayout.coordinate(from: campusPoint)
        let basemapPoint = basemapView.convert(
            CLLocationCoordinate2D(
                latitude: geographic.latitude,
                longitude: geographic.longitude
            ),
            toPointTo: basemapView
        )
        let overlayPoint = renderer.viewPoint(forCampus: campusPoint, in: mapView)
        return CGVector(
            dx: overlayPoint.x - basemapPoint.x,
            dy: overlayPoint.y - basemapPoint.y
        )
    }

    /// Marks the map's accessibility out of date after a camera, scope or
    /// content change. This runs on every camera frame, so it does no work
    /// itself: the hall, facility and event buttons are built when an
    /// assistive technology or UI automation reads them
    /// (`MapAccessibilityContainerView`), and, while VoiceOver or Switch
    /// Control runs, once the camera has settled. Asking MapLibre for the
    /// rendered features on every frame cost half the main thread on a
    /// device (cominavi/cominavi#100).
    func updateAccessibility(renderer: UnifiedBigSightScene, scope: MapScreenModel.Scope) {
        accessibilityRenderer = renderer
        if scope != accessibilityScope {
            accessibilityScope = scope
            mapView.accessibilityLabel =
                scope == .campus
                ? String(localized: "Tokyo Big Sight unified campus map")
                : String(localized: "Interactive unified venue map")
            // The proxies only mark the scope for UI automation. They carry
            // no label, so assistive technology meets one map canvas, not two.
            campusAccessibilityProxy.isHidden = scope != .campus
            venueAccessibilityProxy.isHidden = scope != .venue
        }
        venueAccessibilityContainer.markStale()
        updateCampusHint(scope: scope, isSearchActive: renderer.isSearchModeActive)
        scheduleSettledAccessibilityRebuild()
    }

    /// Whether an assistive technology that follows the screen without
    /// being asked runs. Others, and UI automation, read the buttons on
    /// demand.
    private static var assistiveTechnologyIsRunning: Bool {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    private func scheduleSettledAccessibilityRebuild() {
        guard Self.assistiveTechnologyIsRunning else { return }
        accessibilitySettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            self?.rebuildAccessibilityElements(announcesChanges: true)
        }
        accessibilitySettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.accessibilitySettleDelay, execute: settle)
    }

    /// How long the camera stays still before VoiceOver's buttons follow it.
    static let accessibilitySettleDelay: TimeInterval = 0.25

    @objc private func assistiveTechnologyStatusDidChange() {
        venueAccessibilityContainer.markStale()
        scheduleSettledAccessibilityRebuild()
    }

    private func rebuildAccessibilityElements(announcesChanges: Bool) {
        accessibilitySettle?.cancel()
        accessibilitySettle = nil
        guard let renderer = accessibilityRenderer, let scope = accessibilityScope else { return }
        venueAccessibilityContainer.markFresh()
        updateVenueAccessibilityElements(renderer: renderer, scope: scope, announcesChanges: announcesChanges)
    }

    /// Exposes each visible hall badge as a button so VoiceOver users can open
    /// a hall from the campus overview without the venue menu, and each
    /// visible facility icon as a button that shows its callout.
    private func updateVenueAccessibilityElements(
        renderer: UnifiedBigSightScene,
        scope: MapScreenModel.Scope,
        announcesChanges: Bool
    ) {
        let targets = scope == .campus ? renderer.venueBadgeTargets() : []
        let minimumSide = MapChromeLayout.controlSize
        var elements: [MapVenueAccessibilityElement] = []
        for target in targets {
            let element =
                venueAccessibilityElements[target.venueID]
                ?? MapVenueAccessibilityElement(accessibilityContainer: venueAccessibilityContainer)
            venueAccessibilityElements[target.venueID] = element
            element.accessibilityLabel = target.title
            element.accessibilityValue = target.matchCount.map {
                String(localized: "\($0) matching circles")
            }
            element.accessibilityHint = String(localized: "Opens the floor map for this hall.")
            element.accessibilityTraits = .button
            element.accessibilityIdentifier = "map-venue-badge-\(target.venueID)"
            element.accessibilityFrameInContainerSpace = target.frame.insetBy(
                dx: min(0, (target.frame.width - minimumSide) / 2),
                dy: min(0, (target.frame.height - minimumSide) / 2)
            )
            let venueID = target.venueID
            element.onActivate = { [weak self] in
                self?.onActivateVenue?(venueID)
            }
            elements.append(element)
        }
        for target in renderer.facilityTargets() {
            let facility = target.facility
            let element =
                facilityAccessibilityElements[facility.id]
                ?? MapVenueAccessibilityElement(accessibilityContainer: venueAccessibilityContainer)
            facilityAccessibilityElements[facility.id] = element
            element.accessibilityLabel = facility.name
            element.accessibilityValue = facility.summary
            element.accessibilityTraits = .button
            element.accessibilityIdentifier = "map-facility-\(facility.id)"
            element.accessibilityFrameInContainerSpace = target.frame.insetBy(
                dx: min(0, (target.frame.width - minimumSide) / 2),
                dy: min(0, (target.frame.height - minimumSide) / 2)
            )
            element.onActivate = { [weak self] in
                self?.onActivateFacility?(facility)
            }
            elements.append(element)
        }
        elements += eventAccessibilityElementsOnScreen()
        elements += venueFacilityAccessibilityElementsOnScreen()
        // Read badges top to bottom, then leading to trailing.
        elements.sort { lhs, rhs in
            let left = lhs.accessibilityFrameInContainerSpace
            let right = rhs.accessibilityFrameInContainerSpace
            if abs(left.midY - right.midY) > minimumSide / 2 {
                return left.midY < right.midY
            }
            return left.midX < right.midX
        }
        let currentIDs = venueAccessibilityContainer.storedElements
            .map { ($0 as? MapVenueAccessibilityElement)?.accessibilityIdentifier }
        venueAccessibilityContainer.storedElements = elements
        // A reader that asked for the buttons has them already; VoiceOver,
        // which follows the screen, hears that they changed.
        if announcesChanges, currentIDs != elements.map(\.accessibilityIdentifier) {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    /// One button per event layer feature on screen, read with the halls and
    /// facilities, that opens the feature's detail as a tap does. MapLibre is
    /// asked again only when the camera, the level or the filters changed.
    private func eventAccessibilityElementsOnScreen() -> [MapVenueAccessibilityElement] {
        guard let eventLayer else { return [] }
        let key = EventAccessibilityKey(
            camera: lastBasemapCamera, bounds: bounds, level: venueLevel, day: eventDay, time: eventTime,
            publishedAt: eventLayer.publishedAt
        )
        if key != eventAccessibilityKey {
            eventAccessibilityKey = key
            eventAccessibilityTargets = visibleEventFeatures()
        }
        let minimumSide = MapChromeLayout.controlSize
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        return eventAccessibilityTargets.compactMap { target in
            guard let detail = EventLayerFeatureDetail(
                featureID: target.id,
                layer: eventLayer,
                hallNames: VenueBaseMap.bundledHallNames,
                language: language
            ) else { return nil }
            let element =
                eventAccessibilityElements[target.id]
                ?? MapVenueAccessibilityElement(accessibilityContainer: venueAccessibilityContainer)
            eventAccessibilityElements[target.id] = element
            element.accessibilityLabel = detail.title
            element.accessibilityValue = [detail.kind, detail.when].compactMap { $0 }.joined(separator: ", ")
            element.accessibilityHint = String(
                localized: "Shows its tickets, times and official source.",
                comment: "VoiceOver hint of an entrance, route or area on the event map"
            )
            element.accessibilityTraits = .button
            element.accessibilityIdentifier = "map-event-feature-\(target.id)"
            element.accessibilityFrameInContainerSpace = target.frame.insetBy(
                dx: min(0, (target.frame.width - minimumSide) / 2),
                dy: min(0, (target.frame.height - minimumSide) / 2)
            )
            let id = target.id
            element.onActivate = { [weak self] in
                self?.onActivateEventFeature?(id)
            }
            return element
        }
    }

    /// Shows "Tap a hall to open its floor map" on the campus overview until
    /// the attendee opens a hall for the first time. Search results replace
    /// the hint while search is active.
    private func updateCampusHint(scope: MapScreenModel.Scope, isSearchActive: Bool) {
        if scope == .venue, !hasSeenCampusHint {
            hasSeenCampusHint = true
            UserDefaults.standard.set(true, forKey: Self.campusHintSeenKey)
        }
        let isHidden = scope != .campus || hasSeenCampusHint || isSearchActive
        if campusHintChip.isHidden != isHidden {
            campusHintChip.isHidden = isHidden
            setNeedsLayout()
        }
    }

    private func attributionAction(title: String, url: String) -> UIAction {
        UIAction(title: title) { _ in
            guard let url = URL(string: url) else { return }
            UIApplication.shared.open(url)
        }
    }
}

/// The SpriteKit canvas of the map. Its VoiceOver value, a summary of
/// what is on the map, is made when it is read, not on every camera frame.
final class MapCanvasView: SKView {
    var accessibilityValueProvider: (() -> String?)?

    /// The scene pauses this view while the map rests; a touch starts it
    /// before any gesture is recognized, so the first frame is not late.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        (scene as? UnifiedBigSightScene)?.setNeedsRender()
        super.touchesBegan(touches, with: event)
    }

    /// A view that leaves and enters a window again draws its scene anew.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { (scene as? UnifiedBigSightScene)?.setNeedsRender() }
    }

    override var accessibilityValue: String? {
        get { accessibilityValueProvider?() ?? super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }
}

/// Holds the map's hall, facility and event buttons. They depend on the
/// camera, and finding the features on screen asks MapLibre for its
/// rendered features, so the host only marks them stale while the map
/// moves; the container builds them when an assistive technology or UI
/// automation reads them.
final class MapAccessibilityContainerView: UIView {
    /// Builds the buttons into `storedElements`.
    var rebuild: (() -> Void)?
    var storedElements: [Any] = []
    private var isStale = true

    func markStale() { isStale = true }
    func markFresh() { isStale = false }

    override var accessibilityElements: [Any]? {
        get {
            if isStale {
                isStale = false
                rebuild?()
            }
            return storedElements
        }
        set { storedElements = newValue ?? [] }
    }
}

/// The map data credit stays visually compact, but accepts touches across a
/// full 44-point target around its label.
final class MapAttributionButton: UIButton {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let minimumSide = MapChromeLayout.controlSize
        let target = bounds.insetBy(
            dx: min(0, (bounds.width - minimumSide) / 2),
            dy: min(0, (bounds.height - minimumSide) / 2)
        )
        return target.contains(point)
    }

    /// Reports the same 44-point target to assistive technology, so the
    /// VoiceOver cursor and Switch Control match the touch area.
    override var accessibilityFrame: CGRect {
        get {
            let frame = super.accessibilityFrame
            let minimumSide = MapChromeLayout.controlSize
            return frame.insetBy(
                dx: min(0, (frame.width - minimumSide) / 2),
                dy: min(0, (frame.height - minimumSide) / 2)
            )
        }
        set { super.accessibilityFrame = newValue }
    }
}

/// A hall badge drawn by SpriteKit, exposed to VoiceOver as a button.
final class MapVenueAccessibilityElement: UIAccessibilityElement {
    var onActivate: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

extension UnifiedMapHostView: MLNMapViewDelegate {
    nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        Task { @MainActor [weak self] in
            guard let self, self.usesVectorBaseMap else { return }
            if let style = self.basemapView.style {
                self.streetLayerIDs = Self.streetLayerIdentifiers(in: style)
                RouteArrowImage.install(in: style)
                ClosedAreaHatch.install(in: style)
                FirstAidIcon.install(in: style)
                FacilityIcons.install(in: style)
            }
            // A new style starts with empty table and event sources.
            self.applyVenueTables()
            self.applyEventLayer()
            // The style was composed for the default level and no day; the
            // level and the event layer may have changed while it loaded.
            self.applyVenueFilters()
        }
    }

    /// The route arrowhead, the closed-area hatch and the first-aid and
    /// facility icons, whenever MapLibre lacks them: a style that loads its
    /// sprite sheet again can drop images that the app added.
    nonisolated func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
        switch imageName {
        case VectorVenueStyle.routeArrowImageName: MainActor.assumeIsolated { RouteArrowImage.make() }
        case VectorVenueStyle.closedHatchImageName: MainActor.assumeIsolated { ClosedAreaHatch.make() }
        case VectorVenueStyle.firstAidIconName: MainActor.assumeIsolated { FirstAidIcon.make() }
        default: MainActor.assumeIsolated { FacilityIcons.image(named: imageName) }
        }
    }

    nonisolated func mapViewDidFinishLoadingMap(_ mapView: MLNMapView) {
        Task { @MainActor [weak self] in
            self?.setBasemapState(.ready)
        }
    }

    nonisolated func mapViewDidFinishRenderingMap(
        _ mapView: MLNMapView,
        fullyRendered: Bool
    ) {
        // Partial renders happen while tiles stream in; only a full render
        // proves the street tiles are reachable.
        guard fullyRendered else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.setBasemapState(.ready)
            self.refreshEventAccessibilityIfPending(force: true)
        }
    }

    /// Each frame after a source or filter change: the event features'
    /// VoiceOver buttons come from what MapLibre drew, so they are found
    /// again from the frames that show the change, even with the camera
    /// still. Offline, the street tiles never load and no frame is full, so
    /// a partial frame counts too, until a full one or a few frames on.
    nonisolated func mapViewDidFinishRenderingFrame(_ mapView: MLNMapView, fullyRendered: Bool) {
        // MapLibre calls this on the main thread for every frame; no task
        // per frame.
        MainActor.assumeIsolated {
            frameLog?.basemapFrameFinished()
            refreshEventAccessibilityAfterFrame(fullyRendered: fullyRendered)
            if basemapState != .ready { markStreetMapReadyIfDrawn(throttled: true) }
        }
    }

    /// MapLibre calls these on the main thread.
    nonisolated func mapViewDidBecomeIdle(_ mapView: MLNMapView) {
        MainActor.assumeIsolated { basemapIdleDidChange(true) }
    }

    nonisolated func mapViewWillStartRenderingFrame(_ mapView: MLNMapView) {
        MainActor.assumeIsolated { basemapIdleDidChange(false) }
    }

    nonisolated func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
        Task { @MainActor [weak self] in
            self?.setBasemapState(.unavailable)
        }
    }
}

/// A compact material chip for passive map status text. It never intercepts
/// touches, so the map stays fully interactive underneath it.
///
/// It is floating map chrome: a capsule while the text fits on one line, and
/// a `Radius.panel` rounded rectangle when the text wraps.
final class MapStatusChip: UIView {
    private let effectView = UIVisualEffectView(
        effect: UIBlurEffect(style: .systemMaterial)
    )
    private let label = UILabel()

    var text: String {
        get { label.text ?? "" }
        set {
            label.text = newValue
            accessibilityLabel = newValue
            setNeedsLayout()
        }
    }

    init(text: String) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText

        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.layer.cornerCurve = .continuous
        effectView.layer.borderWidth = 0.5
        effectView.clipsToBounds = true
        addSubview(effectView)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        // A status sentence wraps fully; it never truncates.
        label.numberOfLines = 0
        effectView.contentView.addSubview(label)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(
                equalTo: effectView.contentView.leadingAnchor, constant: Spacing.medium),
            label.trailingAnchor.constraint(
                equalTo: effectView.contentView.trailingAnchor, constant: -Spacing.medium),
            label.topAnchor.constraint(
                equalTo: effectView.contentView.topAnchor, constant: Spacing.small),
            label.bottomAnchor.constraint(
                equalTo: effectView.contentView.bottomAnchor, constant: -Spacing.small),
        ])
        self.text = text
        updateBorderColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (chip: MapStatusChip, _: UITraitCollection) in
            chip.updateBorderColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Measured from the chip's own height, which is final here; the
        // label inside the effect view may not have its frame yet.
        let isSingleLine = bounds.height < label.font.lineHeight * 1.5 + Spacing.small * 2
        effectView.layer.cornerRadius =
            isSingleLine ? bounds.height / 2 : min(Radius.panel, bounds.height / 2)
    }

    private func updateBorderColor() {
        // `Color.hairline` in UIKit form: separator at 24 % opacity.
        effectView.layer.borderColor =
            UIColor.separator.withAlphaComponent(0.24)
            .resolvedColor(with: traitCollection).cgColor
    }
}

struct UnifiedBasemapCamera: Equatable {
    let coordinate: CLLocationCoordinate2D
    let zoomLevel: Double
    let direction: CLLocationDirection

    static func == (lhs: Self, rhs: Self) -> Bool {
        abs(lhs.coordinate.latitude - rhs.coordinate.latitude) < 0.000_000_01
            && abs(lhs.coordinate.longitude - rhs.coordinate.longitude) < 0.000_000_01
            && abs(lhs.zoomLevel - rhs.zoomLevel) < 0.000_1
            && abs(lhs.direction - rhs.direction) < 0.001
    }

    static func zoomLevel(metersPerPoint: CGFloat, latitude: Double) -> Double {
        let earthCircumference = 2 * Double.pi * 6_378_137
        let latitudeScale = max(cos(latitude * .pi / 180), 0.01)
        let resolution = max(Double(metersPerPoint), 0.000_001)
        return log2(latitudeScale * earthCircumference / (512 * resolution))
    }
}

enum UnifiedMapProjection {
    static func scenePoint(fromCampus point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: -point.y)
    }

    static func campusPoint(fromScene point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: -point.y)
    }

    static func sceneTransform(for venue: BigSightVenuePlacement) -> CGAffineTransform {
        sceneTransform(fromCampus: venue.transform)
    }

    static func sceneTransform(fromCampus transform: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(
            a: transform.a,
            b: -transform.b,
            c: transform.c,
            d: -transform.d,
            tx: transform.tx,
            ty: -transform.ty
        )
    }

    static func sceneBounds(fromCampus rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: -rect.maxY, width: rect.width, height: rect.height)
    }
}

enum UnifiedMapLevelOfDetail {
    static func opacity(
        at zoom: CGFloat,
        minimumZoom: CGFloat,
        maximumZoom: CGFloat,
        fadeSpan: CGFloat = 1
    ) -> CGFloat {
        guard maximumZoom > minimumZoom,
            zoom >= minimumZoom,
            zoom <= maximumZoom
        else { return 0 }

        let availableSpan = maximumZoom - minimumZoom
        let span = min(max(fadeSpan, 0.001), availableSpan / 2)
        let fadeIn =
            minimumZoom <= 0
            ? 1
            : smoothstep((zoom - minimumZoom) / span)
        let fadeOut = smoothstep((maximumZoom - zoom) / span)
        return min(fadeIn, fadeOut)
    }

    private static func smoothstep(_ value: CGFloat) -> CGFloat {
        let clamped = min(max(value, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }
}

@MainActor
final class MapCompassButton: UIButton {
    /// The same material as the SwiftUI location buttons (`.regularMaterial`),
    /// so the bottom control row reads as one set of floating chrome.
    private let materialView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let indicatorView = UIView(frame: .zero)
    private let northNeedleLayer = CAShapeLayer()
    private let southNeedleLayer = CAShapeLayer()
    private let centerCapLayer = CAShapeLayer()
    private(set) var indicatorRotation: CGFloat = 0
    private(set) var isGridAligned = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        materialView.isUserInteractionEnabled = false
        materialView.clipsToBounds = true
        insertSubview(materialView, at: 0)
        indicatorView.isUserInteractionEnabled = false
        indicatorView.layer.addSublayer(southNeedleLayer)
        indicatorView.layer.addSublayer(northNeedleLayer)
        indicatorView.layer.addSublayer(centerCapLayer)
        addSubview(indicatorView)
        layer.cornerRadius = MapChromeLayout.controlSize / 2
        layer.borderWidth = 0.5
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateIndicator(rotation: CGFloat) {
        indicatorRotation = rotation
        indicatorView.transform = CGAffineTransform(rotationAngle: rotation)
    }

    func updateIndicatorColor(_ color: UIColor, isGridAligned: Bool) {
        self.isGridAligned = isGridAligned
        let accentColor = UIColor(named: "AccentColor") ?? color
        northNeedleLayer.fillColor = UIColor.systemRed.cgColor
        southNeedleLayer.fillColor = (
            isGridAligned ? accentColor : color.withAlphaComponent(0.72)
        ).cgColor
        centerCapLayer.fillColor = UIColor.systemBackground.cgColor
        // `Color.hairline` in UIKit form: separator at 24 % opacity.
        layer.borderColor = (
            isGridAligned
                ? accentColor.withAlphaComponent(0.58)
                : UIColor.separator.withAlphaComponent(0.24)
        ).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        materialView.frame = bounds
        materialView.layer.cornerRadius = bounds.height / 2
        sendSubviewToBack(materialView)
        bringSubviewToFront(indicatorView)
        indicatorView.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
        indicatorView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        indicatorView.transform = CGAffineTransform(rotationAngle: indicatorRotation)
        for layer in [northNeedleLayer, southNeedleLayer, centerCapLayer] {
            layer.frame = indicatorView.bounds
        }

        let center = CGPoint(x: indicatorView.bounds.midX, y: indicatorView.bounds.midY)
        northNeedleLayer.path = needlePath(
            tip: CGPoint(x: center.x, y: 1),
            center: center
        ).cgPath
        southNeedleLayer.path = needlePath(
            tip: CGPoint(x: center.x, y: 29),
            center: center
        ).cgPath
        centerCapLayer.path = UIBezierPath(
            ovalIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)
        ).cgPath
    }

    var indicatedNorthVector: CGVector {
        CGVector(dx: sin(indicatorRotation), dy: -cos(indicatorRotation))
    }

    var usesTwoToneNeedle: Bool {
        northNeedleLayer.fillColor != nil && southNeedleLayer.fillColor != nil
    }

    private func needlePath(tip: CGPoint, center: CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: center.x - 4.5, y: center.y))
        path.addLine(to: center)
        path.addLine(to: CGPoint(x: center.x + 4.5, y: center.y))
        path.close()
        return path
    }
}

enum UnifiedMapMarkerMetrics {
    static let venueIconSize: CGFloat = 32
    /// Facility titles wrap to two lines at this width instead of running
    /// off the screen. About 18 characters of 11 pt text per line.
    static let facilityLabelMaxWidth: CGFloat = 120
    /// Gap between a marker backing and its title.
    static let labelClearance: CGFloat = Spacing.xSmall
    /// Distance by which the halo extends past the outline of map text,
    /// in points.
    static let labelHaloWidth: CGFloat = 1.5

    // Shared by the SpriteKit badge and `BigSightVenueBadge`, so the two
    // renderers keep one shape.
    static let venueBadgeCornerRatio: CGFloat = 0.24
    static let venueBadgePlateInsetRatio: CGFloat = 0.075

    static func venueBadgeCornerRadius(side: CGFloat) -> CGFloat {
        side * venueBadgeCornerRatio
    }

    static func venueBadgePlateInset(side: CGFloat) -> CGFloat {
        side * venueBadgePlateInsetRatio
    }

    /// Concentric with the outer corner. `Radius.concentric` is not used
    /// because it clamps to 6 pt, and small badges scale below that.
    static func venueBadgePlateRadius(side: CGFloat) -> CGFloat {
        venueBadgeCornerRadius(side: side) - venueBadgePlateInset(side: side)
    }

    static func facilityIconSize(for kind: BigSightFacilityLocation.Kind) -> CGFloat {
        kind == .conferenceTower ? 22 : 18
    }

    static func backingSize(for icon: BigSightMapIcon, iconSize: CGFloat) -> CGFloat {
        iconSize + (icon.venueBadge == nil ? 6 : 10)
    }

    /// The rounded bold face of every map title.
    static func titleFont(size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        return base.fontDescriptor.withDesign(.rounded)
            .map { UIFont(descriptor: $0, size: size) } ?? base
    }

    static func titleWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: titleFont(size: fontSize)]).width)
    }

    /// A facility title laid out for at most two lines of `maxWidth`.
    ///
    /// A title that fits stays on one line. A longer title breaks at the word
    /// boundary that gives the two most equal lines, so "エントランスプラザ喫煙所"
    /// becomes "エントランスプラザ / 喫煙所", never "エントランスプラ / ザ喫煙所".
    /// The returned text holds the break as "\n", and `width` is the wrap
    /// width that keeps both lines whole. `nil` means that no word boundary
    /// gives two lines that fit: the map then shows the icon without a title.
    static func facilityTitle(
        _ text: String,
        fontSize: CGFloat,
        maxWidth: CGFloat
    ) -> (text: String, width: CGFloat)? {
        guard !text.isEmpty else { return (text, maxWidth) }
        if titleWidth(text, fontSize: fontSize) <= maxWidth {
            return (text, maxWidth)
        }
        // ICU word boundaries also split Japanese and Chinese into words.
        var wordStarts: [String.Index] = []
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex,
            options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            if range.lowerBound > text.startIndex {
                wordStarts.append(range.lowerBound)
            }
        }
        var best: (text: String, width: CGFloat)?
        for index in wordStarts {
            let first = text[..<index].trimmingCharacters(in: .whitespaces)
            let second = text[index...].trimmingCharacters(in: .whitespaces)
            guard !first.isEmpty, !second.isEmpty else { continue }
            let width = max(
                titleWidth(first, fontSize: fontSize),
                titleWidth(second, fontSize: fontSize)
            )
            guard width <= maxWidth else { continue }
            if best.map({ width < $0.width }) ?? true {
                best = ("\(first)\n\(second)", width)
            }
        }
        // One point of slack, so rounding never wraps a line a second time.
        return best.map { ($0.text, $0.width + 1) }
    }
}

@MainActor
final class UnifiedBigSightScene: SKScene {
    enum Hit {
        case userLocation
        case facility(BigSightFacilityLocation)
        case venue(BigSightVenuePlacement)
        case table(CatalogMapTable, Int)
    }

    struct LocationHit {
        let mapID: Int
        let localPoint: CGPoint
        let table: CatalogMapTable
        let subspace: Int
    }

    private struct ScreenSpaceMarker {
        let id: String
        let node: SKNode
        let label: SKLabelNode
        let minimumZoom: CGFloat
        let labelMinimumZoom: CGFloat
        let maximumZoom: CGFloat
        /// Side of the square or round backing, in screen points.
        let badgeSize: CGFloat
        let venueID: Int?
        /// Lower values claim screen space first: halls, then gates and
        /// help points, then food and restrooms, then everything else.
        let priority: Int
        /// The hall badge's plate and its match count, so that the
        /// level-of-detail pass does not search for them by name in every
        /// frame. `updateVenueMatchCountBadges` replaces the count.
        var titlePlate: SKNode?
        var matchCount: SKNode?
    }

    /// The on-screen footprint of a hall badge and its title, in the SKView's
    /// coordinate space.
    struct VenueBadgeTarget: Equatable {
        let venueID: Int
        let title: String
        let frame: CGRect
        /// Search matches in this hall, or `nil` outside search mode.
        var matchCount: Int? = nil
    }

    private static let venueTitlePlateName = "map-venue-title-plate"
    private static let venueMatchCountName = "map-venue-match-count"

    private static let darkArtworkShader = SKShader(
        source: """
            void main() {
                vec4 source = texture2D(u_texture, v_tex_coord);
                float luminance = dot(source.rgb, vec3(0.2126, 0.7152, 0.0722));
                float targetLuminance = clamp(0.86 - luminance * 0.78, 0.08, 0.86);
                vec3 hue = luminance > 0.005 ? source.rgb / luminance : vec3(1.0);
                vec3 darkColor = clamp(hue * targetLuminance, 0.0, 1.0);
                gl_FragColor = vec4(darkColor, source.a) * v_color_mix;
            }
            """)

    private(set) var scope: MapScreenModel.Scope = .campus
    private(set) var selectedMapID: Int?
    /// The level MapLibre shows. With the vector map the scene draws and
    /// hit-tests only the tables on it: its overlays (selection, search
    /// highlights, favourites, plan circles, genres, artwork, the
    /// destination pin) have no level of their own. The user's position
    /// shows on every level.
    private(set) var venueLevel = VenueStyleFilter.defaultLevel
    /// The level that tables must be on, or nil on the raster map.
    private var tableLevel: Int? { drawsVenueFromVectorMap ? venueLevel : nil }
    /// With `VectorBaseMapSwitch` on, MapLibre draws the venue from our base
    /// map. The scene then hides what it draws from other sources: the
    /// official raster artwork, its floors, tables, table numbers and block
    /// letters, and the OpenStreetMap footways. Hall badges, circle overlays
    /// and the user's position stay.
    var drawsVenueFromVectorMap = false {
        didSet {
            guard drawsVenueFromVectorMap != oldValue else { return }
            staticRoot.isHidden = drawsVenueFromVectorMap
            // Without the vector map no pass advances the fade; a running
            // one would make `update(_:)` run the pass on every frame.
            if !drawsVenueFromVectorMap { hallBadgeFade.reset() }
            applyLevelOfDetail()
        }
    }
    /// The facility icons give way only once the base map has facilities of
    /// its own (`VenueBaseMap.bundledHasFacilities`); until then they keep
    /// their taps and VoiceOver callouts. While the vector map draws the
    /// facilities, the scene does not build their icons: they would stay
    /// hidden, and their titles took a third of the scene's build time on
    /// the main thread when the map opened.
    var drawsFacilitiesFromVectorMap = false {
        didSet {
            guard drawsFacilitiesFromVectorMap != oldValue else { return }
            if !drawsFacilitiesFromVectorMap, facilityMarkers.isEmpty {
                setNeedsRender()
                buildFacilities()
            }
            applyLevelOfDetail()
        }
    }
    /// Halls whose badge faded only because the vector map names them. They
    /// keep their VoiceOver button.
    private var vectorFadedVenueIDs: Set<Int> = []
    /// The hall badges giving way to the vector hall names.
    private var hallBadgeFade = HallBadgeFade()
    /// A gesture or a camera animation is under way: from `beginGesture` or
    /// the start of a camera animation to `endGesture`.
    private var isCameraMoving = false
    var isRasterVenueHidden: Bool { staticRoot.isHidden }
    var onViewportChange: ((CatalogMapViewport) -> Void)?
    var onCameraChange: (() -> Void)?
    var onSemanticScopeChange: ((MapScreenModel.Scope, Int?) -> Void)?
    var reduceMotion = false {
        didSet {
            guard reduceMotion, reduceMotion != oldValue else { return }
            mapCamera.removeAllActions()
            panInertia = nil
            endGesture()
        }
    }
    /// The coast after a flick: its velocity in view points per second, and
    /// the frame time it was last advanced to (`nil` until the first frame).
    private var panInertia: (velocity: CGVector, time: TimeInterval?)?

    private var campus: BigSightCampusScene
    private var appearance: UnifiedMapAppearance
    private let mapCamera = SKCameraNode()
    private let staticRoot = SKNode()
    private let pedestrianRoot = SKNode()
    private let markerRoot = SKNode()
    private let venueRoot = SKNode()
    private let tableRoot = SKNode()
    private let blockLabelRoot = SKNode()
    private let tableLabelRoot = SKNode()
    private let genreRoot = SKNode()
    private let dynamicRoot = SKNode()
    private let destinationRoot = SKNode()
    private let userRoot = SKNode()
    private var venueMarkers: [ScreenSpaceMarker] = []
    private var facilityMarkers: [ScreenSpaceMarker] = []
    private var facilitiesByID: [String: BigSightFacilityLocation] = [:]
    private var blockLabels: [SKLabelNode] = []
    private var minimumCameraScale: CGFloat = 1
    private var maximumCameraScale: CGFloat = 0.01
    private var hasFittedInitialCamera = false
    /// True while the camera still shows the fitted campus overview. A size
    /// change then fits the overview again; after any pan, zoom, rotation,
    /// or focus, the user's camera stays where it is.
    private var isShowingOverviewFit = false
    /// The hall that the camera was fitted to, until a gesture moves it. A
    /// size change fits that hall again, the same as the overview. A focus
    /// that is asked for before the first layout (a launch route, a restored
    /// hall) waits here, because the scale needs the viewport size.
    private var venueFitMapID: Int?
    private var overviewInsets: MapViewportInsets?
    private var lastCameraFitRequestID: UUID?
    /// The overview never opens closer than this, so it stays clear of the
    /// 2.4x threshold at which the campus drills into a hall.
    private static let maximumOverviewZoomFactor: CGFloat = 2
    private var lastCameraPosition = CGPoint(x: CGFloat.infinity, y: CGFloat.infinity)
    private var lastCameraScale: CGFloat = .infinity
    private var lastCameraRotation: CGFloat = .infinity
    private var viewportWorkItem: DispatchWorkItem?
    private var requestedScopeInternally = false
    private var lastDynamicFingerprint: Int?
    private var lastRenderedLocatedUser: LocatedMapUser?
    private var artworkCount = 0
    private var favoriteCount = 0
    private var primarySharedPlanCircleCount = 0
    private var locatedUserSummary: String?
    private var destinationSummary: String?
    private var lastLocatedUserPlacedAt: Date?
    private var lastDestinationSelectedAt: Date?
    private var locationFocusBottomInset: CGFloat = 0
    private var isSearchActive = false
    /// Halls that contain at least one search match. Their badges stay at
    /// full opacity in search mode; the other halls dim.
    private var searchMatchedVenueIDs: Set<Int> = []
    /// Matches per hall on the current day, shown as a count on each badge
    /// in search mode.
    private(set) var searchMatchCountsByVenue: [Int: Int] = [:]
    /// Screen rects (SKView points) of SwiftUI chrome that MapView measures:
    /// the selector panel and the bottom-trailing control column.
    private var overlayChromeRects: [CGRect] = []
    /// Screen rects of the host's UIKit chrome: the attribution chip, the
    /// compass, and the status chips. The host sets them on layout.
    var hostChromeRects: [CGRect] = [] {
        didSet {
            guard hostChromeRects != oldValue else { return }
            applyLevelOfDetail()
        }
    }
    /// Opacity of the floor plans while search highlights are shown. High
    /// enough that hall outlines stay readable around the matches.
    private static let searchBaseMapAlpha: CGFloat = 0.5
    /// Opacity of a hall badge with no search match.
    private static let searchUnmatchedVenueAlpha: CGFloat = 0.35

    var cameraRotation: CGFloat { mapCamera.zRotation }
    var hasActiveCameraAnimation: Bool { mapCamera.hasActions() || panInertia != nil }
    var gridAlignedCameraRotation: CGFloat { campus.gridAlignedCameraRotation }
    var cameraCampusCenter: CGPoint {
        UnifiedMapProjection.campusPoint(fromScene: mapCamera.position)
    }
    var cameraMetersPerPoint: CGFloat { mapCamera.xScale }
    var basemapCamera: UnifiedBasemapCamera {
        let campusPoint = cameraCampusCenter
        let coordinate = BigSightCampusLayout.coordinate(from: campusPoint)
        let rawDirection = -Double(normalizedRotation(mapCamera.zRotation) * 180 / .pi)
        let direction = (rawDirection.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        return UnifiedBasemapCamera(
            coordinate: CLLocationCoordinate2D(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            ),
            zoomLevel: UnifiedBasemapCamera.zoomLevel(
                metersPerPoint: mapCamera.xScale,
                latitude: coordinate.latitude
            ),
            direction: direction
        )
    }
    var zoomFactor: CGFloat { minimumCameraScale / max(mapCamera.xScale, 0.000_1) }
    var staticShapeNodeCount: Int { staticRoot.descendants(of: SKShapeNode.self).count }
    var authoredMapNodeCount: Int { venueRoot.children.compactMap { $0 as? SKSpriteNode }.count }
    var openStreetMapFeatureNodeCount: Int {
        pedestrianRoot.children.filter {
            $0.name?.hasPrefix("openstreetmap-feature-") == true
        }.count
    }
    var darkArtworkNodeCount: Int {
        venueRoot.children.compactMap { $0 as? SKSpriteNode }.filter { $0.shader != nil }.count
    }
    var venueMarkerCount: Int { venueMarkers.count }
    var facilityMarkerCount: Int { facilityMarkers.count }
    var visibleFacilityMarkerCount: Int {
        facilityMarkers.filter { !$0.node.isHidden }.count
    }
    var isPersistentOverlayVisible: Bool { !dynamicRoot.isHidden }
    var persistentOverlayShapeCount: Int {
        dynamicRoot.children.compactMap { $0 as? SKShapeNode }.count
    }
    var favoriteOverlayRectCount: Int { favoriteOverlayFrames.count }
    var antialiasedOverlayShapeCount: Int {
        dynamicRoot.children.compactMap { $0 as? SKShapeNode }.filter(\.isAntialiased).count
    }
    var baseMapAlpha: CGFloat { staticRoot.alpha }
    var isSearchModeActive: Bool { isSearchActive }
    /// Search mode hides the facility icons. Hall badges stay visible so the
    /// user can still see where each match is.
    var areMapIconsHiddenForSearch: Bool {
        isSearchActive && facilityMarkers.allSatisfy(\.node.isHidden)
    }
    func isFacilityMarkerVisible(id: String) -> Bool {
        facilityMarkers.first(where: { $0.id == id }).map { !$0.node.isHidden } ?? false
    }
    var generatedBlockLabelCount: Int { blockLabels.count }
    var venueMarkerOpacities: [CGFloat] { venueMarkers.map(\.node.alpha) }
    var venueMarkerRotations: [CGFloat] { venueMarkers.map(\.node.zRotation) }
    var blockLabelRotations: [CGFloat] { blockLabels.map(\.zRotation) }
    func venueMarkerScreenRightVectors(in view: SKView) -> [CGVector] {
        venueMarkers.map { marker in
            let center = convertPoint(
                toView: marker.node.convert(.zero, to: self)
            )
            let right = convertPoint(
                toView: marker.node.convert(CGPoint(x: 1, y: 0), to: self)
            )
            return CGVector(dx: right.x - center.x, dy: right.y - center.y)
        }
    }
    var circleArtworkNodes: [SKSpriteNode] {
        dynamicRoot.children.compactMap { node in
            guard let sprite = node as? SKSpriteNode,
                sprite.name?.hasPrefix("circle-artwork-") == true
            else { return nil }
            return sprite
        }
    }
    var genreOverlayNodeCount: Int { genreRoot.children.count }
    var isGenreOverlayVisible: Bool {
        genreOverlayNodeCount > 0 && !genreRoot.isHidden && genreRoot.alpha > 0
    }
    var userMarkerCount: Int { userRoot.children.count }
    private(set) var dynamicOverlayRebuildCount = 0
    var destinationMarkerCount: Int {
        destinationRoot.children.filter { $0.name == "map-destination-marker" }.count
    }
    var userHeadingIndicatorCount: Int {
        userRoot.children.filter {
            $0.childNode(withName: "located-user-heading") != nil
        }.count
    }
    var userHeadingIndicatorRotation: CGFloat? {
        userRoot.childNode(withName: "located-user-marker")?
            .childNode(withName: "located-user-heading")?
            .zRotation
    }

    var accessibilitySummary: String {
        let zoom = Double(zoomFactor).formatted(.number.precision(.fractionLength(1)))
        var summary: String
        if scope == .campus {
            summary = String(
                localized:
                    "\(campus.venues.count) venues and \(campus.facilities.count) facilities, zoom \(zoom) times"
            )
        } else {
            summary = String(
                localized:
                    "Zoom \(zoom) times, \(artworkCount) circle images, \(favoriteCount) favorites, \(primarySharedPlanCircleCount) primary plan circles"
            )
        }
        if let locatedUserSummary {
            summary = String(localized: "\(summary), user location \(locatedUserSummary)")
        }
        if let destinationSummary {
            summary = String(localized: "\(summary), destination \(destinationSummary)")
        }
        return summary
    }

    init(
        campus: BigSightCampusScene,
        appearance: UnifiedMapAppearance = .light,
        drawsFacilitiesFromVectorMap: Bool = false
    ) {
        self.campus = campus
        self.appearance = appearance
        self.drawsFacilitiesFromVectorMap = drawsFacilitiesFromVectorMap
        super.init(size: CGSize(width: 390, height: 844))
        scaleMode = .resizeFill
        backgroundColor = .clear
        camera = mapCamera
        addChild(mapCamera)
        addChild(staticRoot)
        staticRoot.addChild(venueRoot)
        staticRoot.addChild(tableRoot)
        staticRoot.addChild(blockLabelRoot)
        addChild(tableLabelRoot)
        addChild(genreRoot)
        addChild(dynamicRoot)
        destinationRoot.zPosition = 90
        addChild(destinationRoot)
        userRoot.zPosition = 100
        addChild(userRoot)
        buildStaticScene()
    }

    func updateAppearance(_ appearance: UnifiedMapAppearance) {
        guard self.appearance != appearance else { return }
        self.appearance = appearance
        lastDynamicFingerprint = nil
        setNeedsRender()
        buildStaticScene()
        updateVenueMatchCountBadges()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        setNeedsRender()
        fitCameraIfNeeded(force: !hasFittedInitialCamera)
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        view.delegate = self
    }

    override func update(_ currentTime: TimeInterval) {
        super.update(currentTime)
        advancePanInertia(at: currentTime)
        if hallBadgeFade.isRunning { applyLevelOfDetail() }
    }

    override func didFinishUpdate() {
        super.didFinishUpdate()
        let cameraMoved = publishCameraChangeIfNeeded()
        pauseIfResting(cameraMoved: cameraMoved)
    }

    // MARK: Drawing only when the map changes

    /// While the view runs, SpriteKit draws every frame at the screen's
    /// rate, also when nothing on the map moves: about 120 frames a second
    /// of scene update, Metal encoding and compositing over the basemap, for
    /// a still picture. The scene pauses its view once the map has rested
    /// for `restingFramesBeforePause` frames. Whatever changes the map, from
    /// a touch to a model update, calls `setNeedsRender()` first.
    private static let restingFramesBeforePause = 12
    /// Frames in a row in which the map did not change.
    private var restingFrames = 0
    /// The app is in the background: the view stays paused, and
    /// `setNeedsRender()` does not start it.
    var isRenderingSuspended = false {
        didSet {
            guard isRenderingSuspended != oldValue else { return }
            restingFrames = 0
            view?.isPaused = isRenderingSuspended
            onRestingChange?(isRenderingSuspended)
        }
    }
    /// Called with true when the scene pauses its view at rest, and with
    /// false when a change starts it again, before the change is drawn.
    var onRestingChange: ((Bool) -> Void)?

    /// Starts the paused view again, for a change SpriteKit has to draw.
    func setNeedsRender() {
        restingFrames = 0
        guard !isRenderingSuspended, let view, view.isPaused else { return }
        view.isPaused = false
        onRestingChange?(false)
    }

    private func pauseIfResting(cameraMoved: Bool) {
        let isBusy = cameraMoved || isCameraMoving || panInertia != nil
            || hallBadgeFade.isRunning || mapCamera.hasActions()
        guard !isBusy else {
            restingFrames = 0
            return
        }
        restingFrames += 1
        guard restingFrames >= Self.restingFramesBeforePause, let view, !view.isPaused else { return }
        view.isPaused = true
        onRestingChange?(true)
    }

    // MARK: Drawing only what is on screen

    /// The scene rects of the circle overlays and of the genre overlays,
    /// taken when they are built.
    private var circleOverlayFrames: [CGRect] = []
    /// One scene rect per drawn favourite, filled by `addFavoriteOverlays`.
    private var favoriteOverlayFrames: [CGRect] = []
    private var genreOverlayFrames: [CGRect] = []
    /// The last frame found nothing to draw.
    private var wasOverlayEmpty = false
    /// Frames in which the scene moved the camera but drew nothing.
    private(set) var skippedFrameCount = 0

    /// How far outside the view a node still counts as on screen, in points:
    /// more than the radius of the position and destination markers.
    private static let overlayMargin: CGFloat = 64

    /// The scene rect that the view shows, with a margin around it.
    private var overlayRect: CGRect {
        let cosine = abs(cos(mapCamera.zRotation)), sine = abs(sin(mapCamera.zRotation))
        let width = (size.width * cosine + size.height * sine) * mapCamera.xScale
        let height = (size.width * sine + size.height * cosine) * mapCamera.yScale
        let margin = Self.overlayMargin * mapCamera.xScale
        return CGRect(
            x: mapCamera.position.x - width / 2, y: mapCamera.position.y - height / 2,
            width: width, height: height
        ).insetBy(dx: -margin, dy: -margin)
    }

    /// Nothing of the scene is on screen: the vector map draws the venue, its
    /// names have replaced the hall badges, and every circle, genre, position
    /// and destination marker is outside the view.
    private var isOverlayEmpty: Bool {
        guard drawsVenueFromVectorMap, !hallBadgeFade.isRunning,
            venueMarkers.allSatisfy({ $0.node.isHidden }), facilityMarkers.allSatisfy({ $0.node.isHidden })
        else { return false }
        let rect = overlayRect
        return !circleOverlayFrames.contains(where: rect.intersects)
            && (genreRoot.isHidden || !genreOverlayFrames.contains(where: rect.intersects))
            && !destinationRoot.children.contains { rect.contains($0.position) }
            && !userRoot.children.contains { rect.contains($0.position) }
    }

    /// Whether SpriteKit draws the frame at `time`. An empty overlay costs a
    /// full transparent screen over the basemap in every frame of a pan, so
    /// the scene then only moves the camera (cominavi/cominavi#100). The
    /// first empty frame is drawn: it clears the last content. A camera
    /// action needs SpriteKit's own update, so its frames are drawn too.
    func shouldDrawFrame(at time: TimeInterval) -> Bool {
        advancePanInertia(at: time)
        let isEmpty = !mapCamera.hasActions() && isOverlayEmpty
        defer { wasOverlayEmpty = isEmpty }
        guard isEmpty, wasOverlayEmpty else { return true }
        skippedFrameCount += 1
        pauseIfResting(cameraMoved: publishCameraChangeIfNeeded())
        return false
    }

    /// Returns whether the camera moved since the last frame.
    @discardableResult
    private func publishCameraChangeIfNeeded() -> Bool {
        let positionChanged = mapCamera.position != lastCameraPosition
        let scaleChanged = mapCamera.xScale != lastCameraScale
        let rotationChanged = mapCamera.zRotation != lastCameraRotation
        guard positionChanged || scaleChanged || rotationChanged else { return false }
        clampCamera()
        // Labels are laid out in screen space around the map chrome, so a
        // pan needs the level-of-detail pass as much as a zoom or rotation.
        applyLevelOfDetail()
        lastCameraPosition = mapCamera.position
        lastCameraScale = mapCamera.xScale
        lastCameraRotation = mapCamera.zRotation
        onCameraChange?()
        return true
    }

    func update(
        campus: BigSightCampusScene,
        scope: MapScreenModel.Scope,
        venueLevel: Int = VenueStyleFilter.defaultLevel,
        selectedMapID: Int,
        selectedTableID: CatalogMapTable.ID?,
        circlePlacements: [CatalogMapCirclePlacement],
        circleArtwork: [Int: CGImage],
        searchMatches: [CatalogMapSearchMatch],
        searchActive: Bool,
        genrePlacements: [CatalogMapGenrePlacement],
        bookmarks: [MapBookmark],
        primarySharedPlanCircles: [CatalogBookmarkLocation] = [],
        locatedUser: LocatedMapUser?,
        destination: MapDestination? = nil,
        locationFocusBottomInset: CGFloat = 0,
        overviewInsets: MapViewportInsets? = nil,
        chromeObstacles: [CGRect] = [],
        cameraFitRequest: MapCameraFitRequest? = nil
    ) {
        setNeedsRender()
        overlayChromeRects = chromeObstacles
        if overviewInsets != self.overviewInsets {
            self.overviewInsets = overviewInsets
            if hasFittedInitialCamera, isShowingOverviewFit, self.scope == .campus {
                focusCampus(animated: false)
            }
        }
        if self.campus.id != campus.id {
            self.campus = campus
            lastDynamicFingerprint = nil
            lastRenderedLocatedUser = nil
            buildStaticScene()
            updateVenueMatchCountBadges()
            hasFittedInitialCamera = false
            fitCameraIfNeeded(force: true)
        }

        let previousScope = self.scope
        let previousMapID = self.selectedMapID
        let sanitizedFocusInset = max(0, locationFocusBottomInset)
        let didFocusViewportChange =
            sanitizedFocusInset > 0
            && abs(sanitizedFocusInset - self.locationFocusBottomInset) > 0.5
        self.locationFocusBottomInset = sanitizedFocusInset
        let shouldFocusLocatedUser =
            locatedUser?.placedAt != lastLocatedUserPlacedAt
            || didFocusViewportChange
        let shouldFocusDestination = destination?.selectedAt != lastDestinationSelectedAt
        self.scope = scope
        self.selectedMapID = scope == .venue ? selectedMapID : nil
        self.venueLevel = venueLevel
        isSearchActive = searchActive
        searchMatchedVenueIDs = searchActive ? Set(searchMatches.map(\.mapID)) : []
        let matchCounts =
            searchActive
            ? Dictionary(grouping: searchMatches, by: \.mapID).mapValues(\.count) : [:]
        if matchCounts != searchMatchCountsByVenue {
            searchMatchCountsByVenue = matchCounts
            updateVenueMatchCountBadges()
        }
        applyLevelOfDetail()
        artworkCount = circleArtwork.count
        favoriteCount = bookmarks.count
        primarySharedPlanCircleCount = primarySharedPlanCircles.count
        locatedUserSummary = locatedUser?.spaceCode
        destinationSummary = destination?.spaceCode

        if requestedScopeInternally {
            requestedScopeInternally = false
        } else if scope != previousScope || self.selectedMapID != previousMapID {
            if scope == .campus {
                focusCampus(animated: true)
            } else {
                focusVenue(mapID: selectedMapID, animated: true)
            }
        }

        let fingerprint = dynamicFingerprint(
            selectedTableID: selectedTableID,
            placements: circlePlacements,
            artwork: circleArtwork,
            matches: searchMatches,
            searchActive: searchActive,
            genres: genrePlacements,
            bookmarks: bookmarks,
            primarySharedPlanCircles: primarySharedPlanCircles,
            locatedUser: locatedUser,
            destination: destination
        )
        if fingerprint != lastDynamicFingerprint {
            lastDynamicFingerprint = fingerprint
            rebuildDynamicOverlay(
                selectedTableID: selectedTableID,
                circlePlacements: circlePlacements,
                circleArtwork: circleArtwork,
                searchMatches: searchMatches,
                searchActive: searchActive,
                genrePlacements: genrePlacements,
                bookmarks: bookmarks,
                primarySharedPlanCircles: primarySharedPlanCircles,
                locatedUser: locatedUser,
                destination: destination
            )
            lastRenderedLocatedUser = locatedUser
        } else if locatedUser != lastRenderedLocatedUser {
            rebuildUserOverlay(locatedUser)
            lastRenderedLocatedUser = locatedUser
        }
        lastLocatedUserPlacedAt = locatedUser?.placedAt
        lastDestinationSelectedAt = destination?.selectedAt
        if shouldFocusDestination, let destination {
            focus(on: destination, animated: true)
        } else if shouldFocusLocatedUser, let locatedUser {
            focus(on: locatedUser, animated: true)
        }
        if let cameraFitRequest, cameraFitRequest.id != lastCameraFitRequestID {
            lastCameraFitRequestID = cameraFitRequest.id
            fitCamera(to: cameraFitRequest.target, searchMatches: searchMatches)
        }
    }

    func beginGesture() {
        setNeedsRender()
        isCameraMoving = true
        isShowingOverviewFit = false
        venueFitMapID = nil
        mapCamera.removeAllActions()
        // A touch stops a coasting map where it is.
        panInertia = nil
    }

    func pan(by translation: CGPoint, in view: SKView) {
        guard translation != .zero else { return }
        setNeedsRender()
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let before = convertPoint(fromView: center)
        let after = convertPoint(
            fromView: CGPoint(
                x: center.x + translation.x,
                y: center.y + translation.y
            ))
        mapCamera.position.x -= after.x - before.x
        mapCamera.position.y -= after.y - before.y
        clampCamera()
    }

    /// Starts the coast after a drag. The map keeps the release velocity and
    /// slows down frame by frame (`MapPanInertia`), so it moves on exactly as
    /// fast as the finger left it, at every zoom. A drag that stopped before
    /// release does not coast.
    func endPan(velocity: CGPoint, in view: SKView) {
        setNeedsRender()
        guard !reduceMotion,
            let start = MapPanInertia.initialVelocity(
                release: CGVector(dx: velocity.x, dy: velocity.y)
            )
        else {
            endGesture()
            return
        }
        panInertia = (start, nil)
    }

    /// Stops a coast where the map is now.
    func stopPanInertia() {
        guard panInertia != nil else { return }
        panInertia = nil
        endGesture()
    }

    private func advancePanInertia(at time: TimeInterval) {
        guard let inertia = panInertia, let view else { return }
        // The first frame after release only records its time: SpriteKit
        // has already drawn the finger's last position.
        guard let previous = inertia.time else {
            panInertia = (inertia.velocity, time)
            return
        }
        // `shouldDrawFrame` has advanced this frame already.
        guard time > previous else { return }
        let step = MapPanInertia.advance(inertia.velocity, by: min(time - previous, 0.1))
        let before = mapCamera.position
        pan(by: CGPoint(x: step.offset.dx, y: step.offset.dy), in: view)
        let moved = hypot(mapCamera.position.x - before.x, mapCamera.position.y - before.y)
        let expected = hypot(step.offset.dx, step.offset.dy) * mapCamera.xScale
        let speed = hypot(step.velocity.dx, step.velocity.dy)
        // Stop when slow enough, or when the camera reaches the map's edge.
        if speed < MapPanInertia.stopSpeed || moved < expected * 0.5 {
            panInertia = nil
            endGesture()
        } else {
            panInertia = (step.velocity, time)
        }
    }

    func zoom(by scale: CGFloat, around viewPoint: CGPoint, in view: SKView) {
        guard scale.isFinite, scale > 0, scale != 1 else { return }
        setNeedsRender()
        let before = convertPoint(fromView: viewPoint)
        let target = max(maximumCameraScale, min(minimumCameraScale, mapCamera.xScale / scale))
        mapCamera.setScale(target)
        let after = convertPoint(fromView: viewPoint)
        mapCamera.position.x += before.x - after.x
        mapCamera.position.y += before.y - after.y
        clampCamera()
    }

    func rotate(by angle: CGFloat, around viewPoint: CGPoint, in view: SKView) {
        guard angle.isFinite, angle != 0 else { return }
        setNeedsRender()
        let before = convertPoint(fromView: viewPoint)
        // UIKit reports a positive rotation for a clockwise twist in its
        // top-left coordinate system. Applying that delta directly to the
        // SpriteKit camera keeps the map content under the user's fingers.
        mapCamera.zRotation = normalizedRotation(mapCamera.zRotation + angle)
        let after = convertPoint(fromView: viewPoint)
        mapCamera.position.x += before.x - after.x
        mapCamera.position.y += before.y - after.y
        clampCamera()
    }

    func animatedZoom(by scale: CGFloat, around viewPoint: CGPoint, in view: SKView) {
        beginGesture()
        let startPosition = mapCamera.position
        let startScale = mapCamera.xScale
        zoom(by: scale, around: viewPoint, in: view)
        let targetPosition = mapCamera.position
        let targetScale = mapCamera.xScale
        mapCamera.position = startPosition
        mapCamera.setScale(startScale)
        let duration = reduceMotion ? 0 : 0.24
        let group = SKAction.group([
            SKAction.move(to: targetPosition, duration: duration),
            SKAction.scale(to: targetScale, duration: duration),
        ])
        group.timingMode = .easeOut
        mapCamera.run(group) { [weak self] in self?.endGesture() }
    }

    func advanceCompassRotation() {
        setNeedsRender()
        let targetRotation = MapCameraMath.compassTargetRotation(
            currentRotation: mapCamera.zRotation,
            gridAlignedRotation: gridAlignedCameraRotation
        )
        mapCamera.removeAction(forKey: "compass-rotation")
        panInertia = nil
        isShowingOverviewFit = false
        venueFitMapID = nil

        if reduceMotion {
            mapCamera.zRotation = targetRotation
            endGesture()
            return
        }

        let action = SKAction.rotate(
            toAngle: targetRotation,
            duration: 0.22,
            shortestUnitArc: true
        )
        action.timingMode = .easeOut
        let commitRotation = SKAction.run { [weak self] in
            guard let self else { return }
            // SpriteKit can finish the shortest-arc animation with a tiny
            // remainder. Commit the exact target so the map, compass color,
            // and accessibility state all agree after the transition.
            self.mapCamera.zRotation = targetRotation
            self.endGesture()
        }
        mapCamera.run(
            .sequence([action, commitRotation]),
            withKey: "compass-rotation"
        )
    }

    func endGesture(updateSemanticScope shouldUpdateSemanticScope: Bool = true) {
        setNeedsRender()
        isCameraMoving = false
        clampCamera()
        refreshVisibleTableLabels()
        scheduleViewportUpdate(immediate: true)
        if shouldUpdateSemanticScope {
            updateSemanticScope()
        }
        // A zero-duration reduced-motion transition completes before
        // SpriteKit's next frame. Publish its final state now so compass
        // appearance and accessibility never remain one frame behind.
        publishCameraChangeIfNeeded()
        // The camera is at rest: the hall badges take the plain zoom rule,
        // also where the last frame did not move the camera.
        if drawsVenueFromVectorMap { applyLevelOfDetail() }
    }

    func requestVenue(_ mapID: Int) {
        setNeedsRender()
        requestedScopeInternally = true
        scope = .venue
        selectedMapID = mapID
        focusVenue(mapID: mapID, animated: true)
    }

    func hit(at viewPoint: CGPoint, in view: SKView, prefersTable: Bool = false) -> Hit? {
        if isUserMarker(at: viewPoint, in: view) {
            return .userLocation
        }
        if !prefersTable, let facility = facility(at: viewPoint) {
            return .facility(facility)
        }
        for (venue, campusPoint) in venueHits(at: viewPoint, in: view) {
            let isSelectedVenue = scope == .venue && venue.id == selectedMapID
            // With the vector map each table is placed by its own hall's
            // registration, so the table is found in campus coordinates.
            if prefersTable || (isSelectedVenue && zoomFactor >= 12),
                let hit = venue.table(atCampus: campusPoint, level: tableLevel)
            {
                return .table(hit.table, subspace(at: hit.localPoint, table: hit.table, scene: venue.scene))
            }
            // Once a venue is open, empty-space taps should not unexpectedly
            // zoom all the way back out to its fitted bounds.
            if isSelectedVenue {
                return nil
            }
            return .venue(venue)
        }
        return nil
    }

    /// The visible facility icon nearest to `viewPoint`, within a 44 pt
    /// target or the icon's backing if that is larger.
    private func facility(at viewPoint: CGPoint) -> BigSightFacilityLocation? {
        var nearest: (id: String, distance: CGFloat)?
        for marker in facilityMarkers where !marker.node.isHidden {
            let center = convertPoint(toView: marker.node.convert(.zero, to: self))
            let distance = hypot(viewPoint.x - center.x, viewPoint.y - center.y)
            let radius = max(marker.badgeSize, HitArea.minimum) / 2
            if distance <= radius, distance < nearest?.distance ?? .infinity {
                nearest = (marker.id, distance)
            }
        }
        guard let nearest else { return nil }
        return facilitiesByID[nearest.id]
    }

    func facilityMarkerViewPoint(id: String) -> CGPoint? {
        guard let marker = facilityMarkers.first(where: { $0.id == id }) else { return nil }
        return convertPoint(toView: marker.node.convert(.zero, to: self))
    }

    func userMarkerViewPoint(in view: SKView) -> CGPoint? {
        guard let marker = userRoot.childNode(withName: "located-user-marker") else { return nil }
        return convertPoint(toView: marker.convert(.zero, to: self))
    }

    private func isUserMarker(at viewPoint: CGPoint, in view: SKView) -> Bool {
        guard let markerViewPoint = userMarkerViewPoint(in: view) else { return false }
        return hypot(viewPoint.x - markerViewPoint.x, viewPoint.y - markerViewPoint.y) <= 28
    }

    func locationHit(at viewPoint: CGPoint, in view: SKView) -> LocationHit? {
        for (venue, campusPoint) in venueHits(at: viewPoint, in: view) {
            guard let (table, localPoint) = venue.nearestTable(toCampus: campusPoint, level: tableLevel) else { continue }

            return LocationHit(
                mapID: venue.id,
                localPoint: localPoint,
                table: table,
                subspace: WhereAmIResolver.subspace(
                    at: localPoint,
                    in: table,
                    scene: venue.scene
                )
            )
        }
        return nil
    }

    private func venueHits(
        at viewPoint: CGPoint,
        in view: SKView
    ) -> [(venue: BigSightVenuePlacement, campusPoint: CGPoint)] {
        let scenePoint = convertPoint(fromView: viewPoint)
        let campusPoint = UnifiedMapProjection.campusPoint(fromScene: scenePoint)
        return campus.venues
            .sorted { lhs, rhs in
                lhs.id == selectedMapID && rhs.id != selectedMapID
            }
            .compactMap { venue in
                guard venue.contains(campusPoint: campusPoint) else { return nil }
                return (venue, campusPoint)
            }
    }

    func viewPoint(forCampus campusPoint: CGPoint, in view: SKView) -> CGPoint {
        convertPoint(
            toView: UnifiedMapProjection.scenePoint(fromCampus: campusPoint)
        )
    }

    private var selectedVenue: BigSightVenuePlacement? {
        guard let selectedMapID else { return nil }
        return campus.venues.first(where: { $0.id == selectedMapID })
    }

    private func buildStaticScene() {
        setNeedsRender()
        let palette = appearance.palette
        staticRoot.removeAllChildren()
        pedestrianRoot.removeAllChildren()
        markerRoot.removeAllChildren()
        venueRoot.removeAllChildren()
        tableRoot.removeAllChildren()
        blockLabelRoot.removeAllChildren()
        tableLabelRoot.removeAllChildren()
        venueMarkers = []
        facilityMarkers = []
        facilitiesByID = [:]
        blockLabels = []
        staticRoot.addChild(pedestrianRoot)
        // Markers sit outside `staticRoot`, whose alpha dims the floor plans
        // in search mode. Hall badges keep their own search opacity, so a
        // hall with matches stays at full strength.
        if markerRoot.parent == nil {
            addChild(markerRoot)
        }
        staticRoot.addChild(venueRoot)
        staticRoot.addChild(tableRoot)
        staticRoot.addChild(blockLabelRoot)

        for feature in campus.openStreetMapFeatures where feature.points.count > 1 {
            let path = CGMutablePath()
            path.move(to: UnifiedMapProjection.scenePoint(fromCampus: feature.points[0]))
            for point in feature.points.dropFirst() {
                path.addLine(to: UnifiedMapProjection.scenePoint(fromCampus: point))
            }

            switch feature.kind {
            case .connectingBridge:
                path.closeSubpath()
                let shape = SKShapeNode(path: path)
                shape.name = "openstreetmap-feature-\(feature.id)"
                shape.fillColor = palette.bridgeFill
                shape.strokeColor = palette.bridgeStroke
                shape.lineWidth = 1.1
                shape.lineJoin = .round
                shape.isAntialiased = true
                shape.zPosition = -3
                pedestrianRoot.addChild(shape)

            case .footway, .steps:
                let underlay = SKShapeNode(path: path)
                underlay.strokeColor = palette.pedestrianUnderlay
                underlay.lineWidth = feature.isIndoor || feature.isCovered ? 3.4 : 2.8
                underlay.lineCap = .round
                underlay.lineJoin = .round
                underlay.isAntialiased = true
                underlay.zPosition = -2.5
                pedestrianRoot.addChild(underlay)

                let renderedPath: CGPath
                if feature.kind == .steps {
                    renderedPath = path.copy(
                        dashingWithPhase: 0,
                        lengths: [1.4, 1.1]
                    )
                } else {
                    renderedPath = path
                }
                let line = SKShapeNode(path: renderedPath)
                line.name = "openstreetmap-feature-\(feature.id)"
                line.strokeColor =
                    feature.kind == .steps
                    ? palette.pedestrianSteps
                    : palette.pedestrianFootway
                line.lineWidth = feature.kind == .steps ? 1.45 : 1.25
                line.lineCap = .round
                line.lineJoin = .round
                line.isAntialiased = true
                line.zPosition = -2
                pedestrianRoot.addChild(line)
            }
        }

        for venue in campus.venues {
            buildVenue(venue)
        }
        if !drawsFacilitiesFromVectorMap {
            buildFacilities()
        }
        applyLevelOfDetail()
    }

    private func buildFacilities() {
        for facility in campus.facilities {
            buildFacility(facility)
        }
    }

    private func buildVenue(_ venue: BigSightVenuePlacement) {
        let palette = appearance.palette
        var transform = UnifiedMapProjection.sceneTransform(for: venue)
        let floorPath = CGPath(
            rect: CGRect(origin: .zero, size: venue.scene.size),
            transform: &transform
        )
        let floor = SKShapeNode(path: floorPath)
        floor.fillColor = palette.floor
        floor.strokeColor = palette.floorStroke
        floor.lineWidth = 0.8
        floor.zPosition = -5
        venueRoot.addChild(floor)

        if let artwork = venue.scene.artwork {
            let texture = SKTexture(cgImage: artwork.image)
            texture.filteringMode = .linear
            let map = SKSpriteNode(texture: texture)
            map.name = "authored-map-\(artwork.name)"
            map.position = UnifiedMapProjection.scenePoint(fromCampus: venue.center)
            map.size = CGSize(
                width: artwork.pixelSize.width * venue.metersPerMapPoint,
                height: artwork.pixelSize.height * venue.verticalMetersPerMapPoint
            )
            map.zRotation = -venue.rotation
            map.zPosition = -4
            map.shader = appearance == .dark ? Self.darkArtworkShader : nil
            venueRoot.addChild(map)
        } else {
            for (blockID, tables) in Dictionary(grouping: venue.scene.tables, by: { $0.id.blockID })
            {
                let path = CGMutablePath()
                let dividerPath = CGMutablePath()
                for table in tables {
                    guard let campusTransform = venue.transform(for: table.id) else { continue }
                    let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
                    var tableTransform = UnifiedMapProjection.sceneTransform(fromCampus: campusTransform)
                    path.addPath(CGPath(rect: rect, transform: &tableTransform))
                    let divider = dividerSegment(for: rect, orientation: table.orientation)
                    let dividerTransform = tableTransform
                    dividerPath.move(to: divider.start, transform: dividerTransform)
                    dividerPath.addLine(to: divider.end, transform: dividerTransform)
                }

                let shape = SKShapeNode(path: path)
                shape.fillColor = blockColor(blockID)
                shape.strokeColor = palette.tableStroke
                shape.lineWidth = 0.065
                shape.isAntialiased = true
                shape.zPosition = 0
                tableRoot.addChild(shape)

                let dividers = SKShapeNode(path: dividerPath)
                dividers.strokeColor = palette.tableDivider
                dividers.lineWidth = 0.04
                dividers.zPosition = 1
                tableRoot.addChild(dividers)
            }
        }

        let venueMarker = markerNode(
            icon: venue.kind.icon,
            title: venue.kind.displayName,
            at: UnifiedMapProjection.scenePoint(fromCampus: venue.center),
            iconSize: UnifiedMapMarkerMetrics.venueIconSize,
            fontSize: 13,
            titleColor: palette.venueText,
            zPosition: 20
        )
        venueMarkers.append(
            ScreenSpaceMarker(
                id: "venue-\(venue.id)",
                node: venueMarker.node,
                label: venueMarker.label,
                minimumZoom: 0,
                labelMinimumZoom: 0,
                maximumZoom: 12,
                badgeSize: UnifiedMapMarkerMetrics.backingSize(
                    for: venue.kind.icon,
                    iconSize: UnifiedMapMarkerMetrics.venueIconSize
                ),
                venueID: venue.id,
                priority: 0,
                titlePlate: venueMarker.label.childNode(withName: Self.venueTitlePlateName)
            ))
        // Hall titles must stay readable where a neighboring badge overlaps
        // them, so they draw above every marker backing.
        venueMarker.label.zPosition = 30
        markerRoot.addChild(venueMarker.node)

        if venue.scene.artwork == nil {
            for block in venue.scene.blockLabels {
                let campusPoint = block.position.applying(venue.transform)
                let label = labelNode(
                    text: block.name,
                    at: UnifiedMapProjection.scenePoint(fromCampus: campusPoint),
                    fontSize: 19,
                    color: palette.blockText,
                    zPosition: 12,
                    halo: true
                )
                label.userData = NSMutableDictionary(dictionary: ["mapID": venue.id])
                blockLabels.append(label)
                blockLabelRoot.addChild(label)
            }
        }
    }

    private func buildFacility(_ facility: BigSightFacilityLocation) {
        facilitiesByID[facility.id] = facility
        let presentation = facilityMarkerPresentation(facility)
        let isInsideVenue = campus.venues.contains {
            $0.contains(campusPoint: facility.center)
        }
        let marker = markerNode(
            icon: facility.kind.icon,
            title: presentation.title,
            at: UnifiedMapProjection.scenePoint(fromCampus: facility.center),
            iconSize: UnifiedMapMarkerMetrics.facilityIconSize(for: facility.kind),
            fontSize: 11,
            titleColor: appearance.palette.primaryText,
            zPosition: 22,
            labelMaxWidth: UnifiedMapMarkerMetrics.facilityLabelMaxWidth
        )
        facilityMarkers.append(
            ScreenSpaceMarker(
                id: facility.id,
                node: marker.node,
                label: marker.label,
                minimumZoom: facility.minimumZoom,
                labelMinimumZoom: presentation.labelMinimumZoom,
                maximumZoom: isInsideVenue ? facility.maximumZoom : .infinity,
                badgeSize: UnifiedMapMarkerMetrics.backingSize(
                    for: facility.kind.icon,
                    iconSize: UnifiedMapMarkerMetrics.facilityIconSize(for: facility.kind)
                ),
                venueID: nil,
                priority: Self.labelPriority(for: facility.kind)
            ))
        markerRoot.addChild(marker.node)
    }

    private static func labelPriority(for kind: BigSightFacilityLocation.Kind) -> Int {
        switch kind {
        case .entryGate, .information, .internationalDesk, .firstAid, .ticketExchange,
            .waitingArea, .train, .conferenceTower:
            1
        case .food, .restroom, .convenienceStore:
            2
        default:
            3
        }
    }

    private func facilityMarkerPresentation(
        _ facility: BigSightFacilityLocation
    ) -> (title: String, labelMinimumZoom: CGFloat) {
        if facility.minimumZoom >= 8 {
            switch facility.kind {
            case .restroom:
                return ("", facility.maximumZoom)
            case .information:
                return (String(localized: "Information"), 32)
            case .firstAid:
                return (String(localized: "First Aid"), 32)
            case .elevator:
                return (String(localized: "Elevator · Staff-directed"), 36)
            case .escalator:
                return (String(localized: "Escalator · Staff-directed"), 36)
            case .stairs:
                return (String(localized: "Stairs · Staff-directed"), 36)
            default:
                return (facility.name, 32)
            }
        }

        let compactTitle: String
        switch facility.kind {
        case .entryGate: compactTitle = String(localized: "Entry / Exit")
        case .waitingArea: compactTitle = String(localized: "Waiting Area")
        case .ticketExchange: compactTitle = String(localized: "Ticket Exchange")
        case .internationalDesk: compactTitle = String(localized: "International Desk")
        case .firstAid: compactTitle = String(localized: "First Aid & Emergency")
        case .cosplayArea, .cosplayChanging: compactTitle = String(localized: "Cosplay")
        case .food: compactTitle = String(localized: "Food")
        default: compactTitle = facility.name
        }
        let labelMinimum =
            facility.kind.labelsEarly
            ? max(facility.minimumZoom, 3.2)
            : max(facility.minimumZoom, 5)
        return (compactTitle, labelMinimum)
    }

    private func fitCameraIfNeeded(force: Bool) {
        guard size.width > 1, size.height > 1 else { return }
        let bounds = UnifiedMapProjection.sceneBounds(fromCampus: campus.bounds)
        // The zoom-out limit always follows the current viewport, even when
        // the user's camera is kept.
        minimumCameraScale = max(
            bounds.width / (size.width * 0.86), bounds.height / (size.height * 0.76))
        maximumCameraScale = max(minimumCameraScale / 180, 0.006)
        let refitsOverview = isShowingOverviewFit && scope == .campus
        let refitsVenue = venueFitMapID != nil && scope == .venue
        guard force || !hasFittedInitialCamera || refitsOverview || refitsVenue else {
            clampCamera()
            applyLevelOfDetail()
            return
        }
        if scope == .venue, let mapID = venueFitMapID ?? selectedMapID {
            focusVenue(mapID: mapID, animated: false)
            if !hasFittedInitialCamera { hallBadgeFade.reset() }
            hasFittedInitialCamera = true
            applyLevelOfDetail()
            return
        }
        let fit = campusOverviewFit()
        mapCamera.position = fit.position
        mapCamera.setScale(fit.scale)
        mapCamera.zRotation = 0
        isShowingOverviewFit = true
        venueFitMapID = nil
        if !hasFittedInitialCamera { hallBadgeFade.reset() }
        hasFittedInitialCamera = true
        applyLevelOfDetail()
    }

    private func focusCampus(animated: Bool) {
        setNeedsRender()
        let fit = campusOverviewFit()
        animateCamera(
            position: fit.position,
            scale: fit.scale,
            rotation: 0,
            animated: animated
        )
        isShowingOverviewFit = true
    }

    /// Chrome that covers the map edges. MapView can report measured insets;
    /// until it does, estimate the event banner and hall selector at the top
    /// and the control row at the bottom.
    private var effectiveOverviewInsets: MapViewportInsets {
        if let overviewInsets { return overviewInsets }
        let safeArea = view?.safeAreaInsets ?? .zero
        return MapViewportInsets(
            top: safeArea.top + 96,
            left: safeArea.left + MapChromeLayout.edgeInset,
            bottom: safeArea.bottom + MapChromeLayout.edgeInset + MapChromeLayout.controlSize
                + MapChromeLayout.controlSpacing,
            right: safeArea.right + MapChromeLayout.edgeInset
        )
    }

    /// The halls and the stations attendees walk from, in scene coordinates.
    /// `campus.bounds` also holds every facility and footway, which leaves
    /// the halls small on a large screen such as iPad.
    private var campusOverviewSceneRect: CGRect {
        var rect = campus.venues.reduce(CGRect.null) { $0.union($1.bounds) }
        for facility in campus.facilities where facility.kind == .train {
            rect = rect.union(CGRect(origin: facility.center, size: CGSize(width: 1, height: 1)))
        }
        return UnifiedMapProjection.sceneBounds(fromCampus: rect.isNull ? campus.bounds : rect)
    }

    private func campusOverviewFit() -> MapCameraFit {
        let rect = campusOverviewSceneRect
        let closestScale = minimumCameraScale / Self.maximumOverviewZoomFactor
        return MapCameraMath.spriteKitCameraFit(
            sceneRect: rect,
            viewportSize: size,
            insets: effectiveOverviewInsets,
            padding: MapCameraMath.locationMarkerViewportPadding,
            scaleRange: min(closestScale, minimumCameraScale)...minimumCameraScale
        )
            ?? MapCameraFit(
                position: CGPoint(x: rect.midX, y: rect.midY),
                scale: minimumCameraScale
            )
    }

    private func fitCamera(
        to target: MapCameraFitRequest.Target,
        searchMatches: [CatalogMapSearchMatch]
    ) {
        switch target {
        case .campusOverview:
            focusCampus(animated: true)
        case .searchMatches:
            let venuesByMapID = Dictionary(uniqueKeysWithValues: campus.venues.map { ($0.id, $0) })
            var rect = CGRect.null
            var matchedVenues: [Int: BigSightVenuePlacement] = [:]
            for match in searchMatches {
                guard let venue = venuesByMapID[match.mapID],
                    let table = venue.scene.tableByID[match.tableID],
                    let tableTransform = venue.transform(for: table.id)
                else { continue }
                let local = subspaceRect(table: table, subspace: match.subspace, scene: venue.scene)
                rect = rect.union(local.applying(tableTransform))
                matchedVenues[venue.id] = venue
            }
            // Matches in one hall read best in that hall's own orientation.
            let rotation =
                matchedVenues.count == 1
                ? -(matchedVenues.values.first?.rotation ?? 0)
                : mapCamera.zRotation
            fitCamera(toCampusRect: rect, rotation: rotation)
        }
    }

    private func fitCamera(toCampusRect rect: CGRect, rotation: CGFloat) {
        guard !rect.isNull else { return }
        let closestScale = max(maximumCameraScale, minimumCameraScale / 45)
        guard
            let fit = MapCameraMath.spriteKitCameraFit(
                sceneRect: UnifiedMapProjection.sceneBounds(fromCampus: rect),
                viewportSize: size,
                insets: effectiveOverviewInsets,
                padding: MapCameraMath.locationMarkerViewportPadding,
                cameraRotation: rotation,
                scaleRange: min(closestScale, minimumCameraScale)...minimumCameraScale
            )
        else { return }
        animateCamera(
            position: fit.position,
            scale: fit.scale,
            rotation: rotation,
            animated: true,
            updatesSemanticScope: true
        )
    }

    private func focusVenue(mapID: Int, animated: Bool) {
        setNeedsRender()
        guard let venue = campus.venues.first(where: { $0.id == mapID }) else { return }
        // Without a viewport the scale falls back to the campus limit, and
        // the camera only turned to the hall. The first layout focuses it.
        guard size.width > 1, size.height > 1 else {
            venueFitMapID = mapID
            return
        }
        let bounds = UnifiedMapProjection.sceneBounds(fromCampus: venue.bounds)
        let targetScale = max(
            maximumCameraScale,
            min(
                minimumCameraScale,
                max(bounds.width / (size.width * 0.82), bounds.height / (size.height * 0.68))
            )
        )
        animateCamera(
            position: CGPoint(x: bounds.midX, y: bounds.midY),
            scale: targetScale,
            rotation: -venue.rotation,
            animated: animated
        )
        venueFitMapID = mapID
    }

    private func focus(on user: LocatedMapUser, animated: Bool) {
        guard let venue = campus.venues.first(where: { $0.id == user.sceneID.mapID }) else {
            return
        }
        let campusPoint = user.point.applying(venue.transform(for: user.tableID) ?? venue.transform)
        let userPosition = UnifiedMapProjection.scenePoint(fromCampus: campusPoint)
        let viewportSize = view?.bounds.size ?? size
        let effectiveBottomInset =
            locationFocusBottomInset
            + (view?.safeAreaInsets.bottom ?? 0)
        let currentTransform = MapCameraMath.spriteKitViewTransform(
            viewportSize: viewportSize,
            cameraPosition: mapCamera.position,
            cameraScale: mapCamera.xScale,
            cameraRotation: mapCamera.zRotation
        )
        let zoomOutFactor = MapCameraMath.zoomOutFactorToReveal(
            location: userPosition,
            renderedBy: currentTransform,
            viewportSize: viewportSize,
            bottomInset: effectiveBottomInset,
            padding: MapCameraMath.locationMarkerViewportPadding
        )
        let targetScale = min(
            minimumCameraScale,
            mapCamera.xScale / max(zoomOutFactor, 0.000_1)
        )
        guard targetScale > mapCamera.xScale else { return }

        let visibleCenter = MapCameraMath.visibleViewportCenter(
            viewportSize: viewportSize,
            bottomInset: effectiveBottomInset
        )
        let anchoredScenePoint = visibleCenter.applying(currentTransform.inverted())
        let position = MapCameraMath.spriteKitCameraPosition(
            focusing: anchoredScenePoint,
            at: visibleCenter,
            viewportSize: viewportSize,
            cameraScale: targetScale,
            cameraRotation: mapCamera.zRotation
        )
        animateCamera(
            position: position,
            scale: targetScale,
            rotation: mapCamera.zRotation,
            animated: animated
        )
    }

    private func focus(on destination: MapDestination, animated: Bool) {
        guard let venue = campus.venues.first(where: { $0.id == destination.sceneID.mapID }) else {
            return
        }
        let destinationPoint = UnifiedMapProjection.scenePoint(
            fromCampus: destination.point.applying(venue.transform(for: destination.tableID) ?? venue.transform)
        )
        let targetScale = max(maximumCameraScale, minimumCameraScale / 45)
        animateCamera(
            position: destinationPoint,
            scale: targetScale,
            rotation: -venue.rotation,
            animated: animated
        )
    }

    private func animateCamera(
        position: CGPoint,
        scale: CGFloat,
        rotation: CGFloat,
        animated: Bool,
        updatesSemanticScope: Bool = false
    ) {
        mapCamera.removeAllActions()
        panInertia = nil
        isShowingOverviewFit = false
        venueFitMapID = nil
        let duration = animated && !reduceMotion ? 0.42 : 0
        guard duration > 0 else {
            mapCamera.position = position
            mapCamera.setScale(scale)
            mapCamera.zRotation = rotation
            endGesture(updateSemanticScope: updatesSemanticScope)
            return
        }
        let group = SKAction.group([
            SKAction.move(to: position, duration: duration),
            SKAction.scale(to: scale, duration: duration),
            SKAction.rotate(toAngle: rotation, duration: duration, shortestUnitArc: true),
        ])
        group.timingMode = .easeInEaseOut
        isCameraMoving = true
        mapCamera.run(group) { [weak self] in
            self?.endGesture(updateSemanticScope: updatesSemanticScope)
        }
    }

    private func clampCamera() {
        guard size.width > 0, size.height > 0 else { return }
        let bounds = UnifiedMapProjection.sceneBounds(fromCampus: campus.bounds)
        let scale = max(maximumCameraScale, min(minimumCameraScale, mapCamera.xScale))
        if scale != mapCamera.xScale { mapCamera.setScale(scale) }
        // Keep the camera center within the map boundary rather than keeping
        // the entire viewport inside it. Edge tables and circles must still be
        // able to reach the center of the screen at any zoom level.
        let margin = min(size.width, size.height) * scale * 0.08
        let minX = bounds.minX - margin
        let maxX = bounds.maxX + margin
        let minY = bounds.minY - margin
        let maxY = bounds.maxY + margin
        mapCamera.position.x =
            minX <= maxX
            ? max(minX, min(maxX, mapCamera.position.x))
            : bounds.midX
        mapCamera.position.y =
            minY <= maxY
            ? max(minY, min(maxY, mapCamera.position.y))
            : bounds.midY
    }

    private func applyLevelOfDetail() {
        setNeedsRender()
        let zoom = zoomFactor
        // SpriteKit's positive node rotation is visually opposite the camera
        // rotation after the scene-to-UIKit coordinate flip. Matching the
        // camera angle therefore keeps marker artwork and text screen-upright.
        let levelRotation = mapCamera.zRotation
        // The vector map names the halls from its own zoom on; the badges
        // give way to the names.
        let vectorBadgeOpacity =
            drawsVenueFromVectorMap
            ? CGFloat(
                hallBadgeFade.update(
                    mapZoom: basemapCamera.zoomLevel,
                    time: CACurrentMediaTime(),
                    animated: !reduceMotion,
                    cameraIsMoving: isCameraMoving
                )
            ) : 1
        pedestrianRoot.alpha = UnifiedMapLevelOfDetail.opacity(
            at: zoom,
            minimumZoom: 0,
            maximumZoom: 80,
            fadeSpan: 8
        )
        pedestrianRoot.isHidden = pedestrianRoot.alpha <= 0
        tableRoot.isHidden = zoom < 2.2
        blockLabelRoot.isHidden = zoom < 10 || zoom > 65
        tableLabelRoot.isHidden = zoom < 32 || drawsVenueFromVectorMap
        staticRoot.alpha = isSearchActive ? Self.searchBaseMapAlpha : 1
        tableLabelRoot.alpha = isSearchActive ? Self.searchBaseMapAlpha : 1
        genreRoot.alpha = isSearchActive ? 0.12 : 1
        genreRoot.isHidden = scope != .venue
        dynamicRoot.isHidden = false
        markerRoot.isHidden = false
        for marker in destinationRoot.children where marker.name == "map-destination-marker" {
            marker.setScale(mapCamera.xScale)
            marker.zRotation = levelRotation
        }
        for marker in venueMarkers + facilityMarkers {
            marker.node.setScale(mapCamera.xScale)
            marker.node.zRotation = levelRotation
            let isVenue = marker.venueID != nil
            // Search hides facility icons only. Hall badges stay, and halls
            // without a match dim.
            let isVisible = isVenue ? vectorBadgeOpacity > 0 : (!isSearchActive && !drawsFacilitiesFromVectorMap)
            var searchAlpha: CGFloat = 1
            if isSearchActive, let venueID = marker.venueID,
                !searchMatchedVenueIDs.contains(venueID)
            {
                searchAlpha = Self.searchUnmatchedVenueAlpha
            }
            marker.node.alpha =
                isVisible
                ? UnifiedMapLevelOfDetail.opacity(
                    at: zoom,
                    minimumZoom: marker.minimumZoom,
                    maximumZoom: marker.maximumZoom
                ) * searchAlpha * (isVenue ? vectorBadgeOpacity : 1)
                : 0
            marker.node.isHidden = marker.node.alpha <= 0
            if let venueID = marker.venueID {
                // Any part of the vector fade counts, also mid-way while
                // search dims an unmatched badge below the target cutoff.
                let fadedByVectorNames =
                    vectorBadgeOpacity < 1
                    && UnifiedMapLevelOfDetail.opacity(
                        at: zoom,
                        minimumZoom: marker.minimumZoom,
                        maximumZoom: marker.maximumZoom
                    ) > 0.05
                if fadedByVectorNames {
                    vectorFadedVenueIDs.insert(venueID)
                } else {
                    vectorFadedVenueIDs.remove(venueID)
                }
            }
            marker.label.alpha = UnifiedMapLevelOfDetail.opacity(
                at: zoom,
                minimumZoom: marker.labelMinimumZoom,
                maximumZoom: marker.maximumZoom
            )
            marker.label.isHidden = marker.label.alpha <= 0
            if let venueID = marker.venueID {
                // Inside the open hall the title sits on the floor plan, so a
                // plate keeps the table glyphs from running through it.
                marker.titlePlate?.isHidden =
                    !(scope == .venue && venueID == selectedMapID)
                marker.matchCount?.isHidden =
                    !isSearchActive || (searchMatchCountsByVenue[venueID] ?? 0) == 0
            }
        }
        // The vector map hides these labels. `drawsVenueFromVectorMap` runs
        // this pass when the raster map shows them again.
        if !drawsVenueFromVectorMap {
            for label in blockLabels {
                label.setScale(mapCamera.xScale)
                label.zRotation = levelRotation
                if let mapID = label.userData?["mapID"] as? Int {
                    label.isHidden =
                        zoom < 10 || zoom > 65 || (scope == .venue && mapID != selectedMapID)
                }
            }
            for child in tableLabelRoot.children {
                child.setScale(mapCamera.xScale)
                child.zRotation = levelRotation
            }
        }
        for child in userRoot.children {
            child.setScale(mapCamera.xScale)
        }
        layoutMarkerLabels()
    }

    /// Screen-space collision pass for every marker and title.
    ///
    /// 1. Hall badges claim their rects first.
    /// 2. Each hall title takes the first clear side of its badge: below,
    ///    trailing, leading, then above.
    /// 3. Facility icons follow in priority order. An icon that would cover a
    ///    hall badge, a hall title, or a higher-priority icon is hidden.
    /// 4. Facility titles take the first clear side of their icon: below,
    ///    above, trailing, then leading. A title with no clear side inside the
    ///    uncovered viewport is hidden, and its icon stays.
    ///
    /// The viewport excludes the top and bottom map chrome, so no title runs
    /// under the compass, the attribution, or off the screen edge. The
    /// measured chrome rects are obstacles too, so an icon under a control is
    /// hidden instead of drawn beneath it.
    private func layoutMarkerLabels() {
        guard let view else { return }
        let insets = effectiveOverviewInsets
        // Titles keep the 8 pt gap from the screen edges too, so no title
        // touches the edge of the display.
        let viewport = CGRect(
            x: insets.left,
            y: insets.top,
            width: view.bounds.width - insets.left - insets.right,
            height: view.bounds.height - insets.top - insets.bottom
        ).insetBy(dx: Spacing.small, dy: 0)
        let venues = venueMarkers.filter { !$0.node.isHidden }
        var obstacles = venues.map(badgeViewRect)

        let badgeRects = obstacles
        // Map chrome claims its rects before any title or facility icon, so
        // the attribution chip, the compass, and the control columns never
        // cover a restroom or a bus stop.
        obstacles += (overlayChromeRects + hostChromeRects).filter { !$0.isEmpty }
        for marker in venues {
            guard marker.label.alpha > 0 else { continue }
            let ownBadge = badgeViewRect(marker)
            place(
                marker.label,
                of: marker,
                sides: [.below, .trailing, .leading, .above],
                in: viewport,
                obstacles: &obstacles,
                // A hall title must sit closer to its own badge than to any
                // other badge, or "East 7" reads as the name of East 4–6.
                otherBadges: badgeRects.filter { $0 != ownBadge }
            )
        }

        let facilities = facilityMarkers.enumerated()
            .filter { !$0.element.node.isHidden }
            .sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
            .map(\.element)
        var placedFacilities: [ScreenSpaceMarker] = []
        for marker in facilities {
            let iconRect = badgeViewRect(marker)
            // Icons may touch, but not overlap by more than a point.
            let probe = iconRect.insetBy(dx: 1, dy: 1)
            if obstacles.contains(where: { $0.intersects(probe) }) {
                marker.node.isHidden = true
                continue
            }
            obstacles.append(iconRect)
            placedFacilities.append(marker)
        }

        for marker in placedFacilities {
            guard !marker.label.isHidden, marker.label.alpha > 0,
                marker.label.text?.isEmpty == false
            else { continue }
            place(
                marker.label,
                of: marker,
                sides: [.below, .above, .trailing, .leading],
                in: viewport,
                obstacles: &obstacles
            )
        }
    }

    private enum LabelSide {
        case below, above, trailing, leading
    }

    /// Moves `label` to the first side of its marker whose rect stays inside
    /// `viewport` and clear of `obstacles`, then adds that rect to
    /// `obstacles`. Hides the label when no side is clear.
    ///
    /// The own badge only needs to stay clear of the label; every other
    /// obstacle keeps an 8 pt gap, so two titles never stack into one block
    /// and a title never touches a neighbor badge. With `otherBadges`, a side
    /// is also rejected when the label would sit nearer to one of those
    /// badges than to its own.
    private func place(
        _ label: SKLabelNode,
        of marker: ScreenSpaceMarker,
        sides: [LabelSide],
        in viewport: CGRect,
        obstacles: inout [CGRect],
        otherBadges: [CGRect] = []
    ) {
        let ownBadge = badgeViewRect(marker)
        let center = markerViewCenter(marker)
        let size = label.frame.size
        let clearance = marker.badgeSize / 2 + UnifiedMapMarkerMetrics.labelClearance
        for side in sides {
            // Screen-space offset of the label center, y down.
            let offset: CGPoint =
                switch side {
                case .below: CGPoint(x: 0, y: clearance + size.height / 2)
                case .above: CGPoint(x: 0, y: -(clearance + size.height / 2))
                case .trailing: CGPoint(x: clearance + size.width / 2, y: 0)
                case .leading: CGPoint(x: -(clearance + size.width / 2), y: 0)
                }
            let rect = CGRect(
                x: center.x + offset.x - size.width / 2,
                y: center.y + offset.y - size.height / 2,
                width: size.width,
                height: size.height
            )
            let probe = rect.insetBy(dx: -Spacing.small, dy: -Spacing.small)
            let ownDistance = Self.distance(between: rect, and: ownBadge)
            guard viewport.contains(rect),
                !obstacles.contains(where: { obstacle in
                    obstacle == ownBadge ? obstacle.intersects(rect) : obstacle.intersects(probe)
                }),
                !otherBadges.contains(where: {
                    Self.distance(between: rect, and: $0) <= ownDistance + Spacing.xSmall
                })
            else { continue }
            // The marker is scaled and rotated to stay screen-upright, so one
            // local unit is one screen point with the y axis pointing up.
            label.position = CGPoint(x: offset.x, y: -offset.y)
            label.isHidden = false
            obstacles.append(rect)
            return
        }
        label.isHidden = true
    }

    /// The shortest gap between two rects; zero when they touch or overlap.
    private static func distance(between a: CGRect, and b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
        let dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    private func markerViewCenter(_ marker: ScreenSpaceMarker) -> CGPoint {
        convertPoint(toView: marker.node.convert(.zero, to: self))
    }

    private func badgeViewRect(_ marker: ScreenSpaceMarker) -> CGRect {
        let center = markerViewCenter(marker)
        return CGRect(
            x: center.x - marker.badgeSize / 2,
            y: center.y - marker.badgeSize / 2,
            width: marker.badgeSize,
            height: marker.badgeSize
        )
    }

    /// Hall badges that are currently drawn, with frames that cover the badge
    /// and its visible title. The host exposes each one as a VoiceOver button.
    /// Each visible facility icon and its frame in the SKView, for
    /// VoiceOver.
    func facilityTargets() -> [(facility: BigSightFacilityLocation, frame: CGRect)] {
        guard let view else { return [] }
        return facilityMarkers.compactMap { marker in
            guard !marker.node.isHidden, marker.node.alpha > 0.05,
                let facility = facilitiesByID[marker.id]
            else { return nil }
            let frame = badgeViewRect(marker)
            // Icons off screen are not drawn, so VoiceOver skips them too.
            guard view.bounds.intersects(frame) else { return nil }
            return (facility, frame)
        }
    }

    func venueBadgeTargets() -> [VenueBadgeTarget] {
        guard view != nil else { return [] }
        return venueMarkers.compactMap { marker in
            guard let venueID = marker.venueID,
                (!marker.node.isHidden && marker.node.alpha > 0.05) || vectorFadedVenueIDs.contains(venueID)
            else { return nil }
            var frame = badgeViewRect(marker)
            if !marker.label.isHidden {
                let center = markerViewCenter(marker)
                let size = marker.label.frame.size
                frame = frame.union(
                    CGRect(
                        x: center.x + marker.label.position.x - size.width / 2,
                        y: center.y - marker.label.position.y - size.height / 2,
                        width: size.width,
                        height: size.height
                    ))
            }
            return VenueBadgeTarget(
                venueID: venueID,
                title: marker.label.text ?? "",
                frame: frame,
                matchCount: isSearchActive ? searchMatchCountsByVenue[venueID] ?? 0 : nil
            )
        }
    }

    private func refreshVisibleTableLabels() {
        tableLabelRoot.removeAllChildren()
        guard zoomFactor >= 32,
            let venue = selectedVenue,
            venue.scene.artwork == nil,
            let view
        else { return }
        let visibleRect = visibleLocalRect(for: venue, in: view).insetBy(
            dx: -venue.scene.tableSize.width,
            dy: -venue.scene.tableSize.height
        )
        for table in venue.scene.tables.lazy.filter({
            CGRect(origin: $0.origin, size: venue.scene.tableSize).intersects(visibleRect)
        }).prefix(180) {
            guard let tableTransform = venue.transform(for: table.id) else { continue }
            let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
            let campusPoint = CGPoint(x: rect.midX, y: rect.midY).applying(tableTransform)
            let label = labelNode(
                text: "\(table.blockName)\(table.id.spaceNumber)",
                at: UnifiedMapProjection.scenePoint(fromCampus: campusPoint),
                fontSize: 8,
                color: appearance.palette.primaryText.withAlphaComponent(0.86),
                zPosition: 30
            )
            label.setScale(mapCamera.xScale)
            tableLabelRoot.addChild(label)
        }
    }

    private func rebuildDynamicOverlay(
        selectedTableID: CatalogMapTable.ID?,
        circlePlacements: [CatalogMapCirclePlacement],
        circleArtwork: [Int: CGImage],
        searchMatches: [CatalogMapSearchMatch],
        searchActive: Bool,
        genrePlacements: [CatalogMapGenrePlacement],
        bookmarks: [MapBookmark],
        primarySharedPlanCircles: [CatalogBookmarkLocation],
        locatedUser: LocatedMapUser?,
        destination: MapDestination?
    ) {
        dynamicOverlayRebuildCount += 1
        defer {
            // A favourite batch spans the campus, so it counts by its rects.
            circleOverlayFrames = dynamicRoot.children
                .filter { $0.name != Self.favoriteBatchName }
                .map { $0.calculateAccumulatedFrame() } + favoriteOverlayFrames
            genreOverlayFrames = genreRoot.children.map { $0.calculateAccumulatedFrame() }
        }
        genreRoot.removeAllChildren()
        dynamicRoot.removeAllChildren()
        destinationRoot.removeAllChildren()
        favoriteOverlayFrames.removeAll(keepingCapacity: true)

        let venuesByMapID = Dictionary(uniqueKeysWithValues: campus.venues.map { ($0.id, $0) })
        if let destination,
            venuesByMapID[destination.sceneID.mapID].map({ isShown(destination.tableID, in: $0) }) ?? true
        {
            addDestinationMarker(destination)
        }
        rebuildUserOverlay(locatedUser)

        for match in searchMatches {
            guard let venue = venuesByMapID[match.mapID],
                  let table = venue.scene.tableByID[match.tableID],
                  isShown(table.id, in: venue),
                  let tableTransform = venue.transform(for: table.id)
            else { continue }
            addRectOverlay(
                subspaceRect(table: table, subspace: match.subspace, scene: venue.scene),
                transform: tableTransform,
                fill: UIColor.systemYellow.withAlphaComponent(searchActive ? 0.82 : 0.45),
                stroke: .systemOrange,
                zPosition: 44
            )
        }

        for circle in primarySharedPlanCircles {
            guard let venue = venuesByMapID[circle.mapID],
                  let table = venue.scene.tableByID[circle.tableID],
                  isShown(table.id, in: venue),
                  let tableTransform = venue.transform(for: table.id)
            else { continue }
            addRectOverlay(
                subspaceRect(
                    table: table,
                    subspace: circle.subspace,
                    scene: venue.scene
                ),
                transform: tableTransform,
                fill: UIColor.systemGreen.withAlphaComponent(0.48),
                stroke: .systemGreen,
                zPosition: 42
            )
            if let marker = circle.planMarker {
                addPlanMarker(
                    marker,
                    in: subspaceRect(table: table, subspace: circle.subspace, scene: venue.scene),
                    transform: tableTransform
                )
            }
        }

        addFavoriteOverlays(bookmarks, venuesByMapID: venuesByMapID)

        guard let venue = selectedVenue else { return }
        let scene = venue.scene

        if let selectedTableID, let table = scene.tableByID[selectedTableID],
            isShown(table.id, in: venue),
            let tableTransform = venue.transform(for: table.id)
        {
            addRectOverlay(
                CGRect(origin: table.origin, size: scene.tableSize),
                transform: tableTransform,
                fill: UIColor.systemGreen.withAlphaComponent(0.24),
                stroke: .systemGreen,
                zPosition: 40
            )
        }

        addGenreOverlays(genrePlacements, scene: scene, venue: venue)

        if zoomFactor >= 32, !searchActive {
            let favoriteColors = Dictionary(
                bookmarks.map { ($0.catalogCircleID, $0.color.uiColor) }, uniquingKeysWith: { first, _ in first })
            let planCircleIDs = Set(primarySharedPlanCircles.map(\.catalogCircleID))
            for placement in circlePlacements {
                guard let table = scene.tableByID[placement.tableID],
                    isShown(table.id, in: venue),
                    let image = circleArtwork[placement.circleID],
                    let tableTransform = venue.transform(for: table.id)
                else { continue }
                let frame = TablePlacementFrame(tableTransform)
                let rect = subspaceRect(table: table, subspace: placement.subspace, scene: scene)
                let center = CGPoint(x: rect.midX, y: rect.midY).applying(tableTransform)
                let geometry = CatalogCircleArtworkGeometry.fitting(
                    pixelSize: CGSize(width: image.width, height: image.height),
                    in: rect.size,
                    orientation: table.orientation
                )
                let texture = SKTexture(cgImage: image)
                texture.filteringMode = .linear
                let sprite = SKSpriteNode(texture: texture)
                sprite.name = "circle-artwork-\(placement.circleID)"
                sprite.position = UnifiedMapProjection.scenePoint(fromCampus: center)
                sprite.size = CGSize(
                    width: geometry.imageSize.width * frame.metersPerMapPoint,
                    height: geometry.imageSize.height * frame.verticalMetersPerMapPoint
                )
                sprite.zRotation = -frame.rotation - geometry.rotation
                sprite.zPosition = 46
                let favoriteColor = favoriteColors[placement.circleID]
                let planColor = planCircleIDs.contains(placement.circleID) ? UIColor.systemGreen : nil
                if let markColor = favoriteColor ?? planColor {
                    let markRect = CircleFavoriteMarkGeometry.rect(in: sprite.size)
                    let mark = SKShapeNode(
                        rectOf: markRect.size,
                        cornerRadius: 0
                    )
                    mark.fillColor = markColor
                    mark.strokeColor = .clear
                    mark.position = CGPoint(
                        x: -sprite.size.width / 2 + markRect.midX,
                        y: sprite.size.height / 2 - markRect.midY
                    )
                    mark.zPosition = 1
                    sprite.addChild(mark)
                }
                dynamicRoot.addChild(sprite)
            }
        }

    }

    /// Whether the table's overlays draw: on the vector map, only on its
    /// hall's level.
    private func isShown(_ tableID: CatalogMapTable.ID, in venue: BigSightVenuePlacement) -> Bool {
        guard let tableLevel else { return true }
        return venue.shows(tableID, on: tableLevel)
    }

    /// A plan circle's state glyph centred in its space (§5.20), so the
    /// state is never told by the green fill alone.
    private func addPlanMarker(_ marker: SharedPlanMapMarker, in rect: CGRect, transform: CGAffineTransform) {
        let configuration = UIImage.SymbolConfiguration(pointSize: 64, weight: .bold)
        guard let image = UIImage(systemName: marker.symbolName, withConfiguration: configuration)?
            .withTintColor(.label.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)), renderingMode: .alwaysOriginal)
        else { return }
        let texture = SKTexture(image: image)
        let sprite = SKSpriteNode(texture: texture)
        sprite.name = "plan-marker-\(marker.rawValue)"
        let frame = TablePlacementFrame(transform)
        let center = CGPoint(x: rect.midX, y: rect.midY).applying(transform)
        sprite.position = UnifiedMapProjection.scenePoint(fromCampus: center)
        let side = min(rect.width, rect.height) * 0.7
        let aspect = image.size.width / max(image.size.height, 1)
        sprite.size = CGSize(
            width: side * min(aspect, 1) * frame.metersPerMapPoint,
            height: side / max(aspect, 1) * frame.verticalMetersPerMapPoint
        )
        sprite.zRotation = -frame.rotation
        sprite.zPosition = 43.5
        dynamicRoot.addChild(sprite)
    }

    private func addDestinationMarker(_ destination: MapDestination) {
        guard let venue = campus.venues.first(where: { $0.id == destination.sceneID.mapID }) else {
            return
        }
        let campusPoint = destination.point.applying(venue.transform(for: destination.tableID) ?? venue.transform)
        let marker = SKNode()
        marker.name = "map-destination-marker"
        marker.position = UnifiedMapProjection.scenePoint(fromCampus: campusPoint)
        marker.setScale(mapCamera.xScale)
        marker.zRotation = mapCamera.zRotation
        marker.zPosition = 2

        let halo = SKShapeNode(circleOfRadius: 17)
        halo.fillColor = UIColor.systemRed.withAlphaComponent(0.16)
        halo.strokeColor = .clear
        marker.addChild(halo)

        let ring = SKShapeNode(circleOfRadius: 10)
        ring.fillColor = .white
        ring.strokeColor = .systemRed
        ring.lineWidth = 3
        marker.addChild(ring)

        let center = SKShapeNode(circleOfRadius: 3.5)
        center.fillColor = .systemRed
        center.strokeColor = .clear
        center.zPosition = 1
        marker.addChild(center)

        destinationRoot.addChild(marker)
    }

    private func addUser(_ user: LocatedMapUser, venue: BigSightVenuePlacement) {
        let campusPoint = user.point.applying(venue.transform(for: user.tableID) ?? venue.transform)
        let center = UnifiedMapProjection.scenePoint(fromCampus: campusPoint)
        let marker = SKNode()
        marker.name = "located-user-marker"
        marker.position = center
        marker.setScale(mapCamera.xScale)

        let halo = SKShapeNode(circleOfRadius: 15)
        halo.fillColor = UIColor.systemBlue.withAlphaComponent(0.18)
        halo.strokeColor = .clear
        marker.addChild(halo)

        if let headingDegrees = user.headingDegrees {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 26))
            path.addLine(to: CGPoint(x: -7, y: 5))
            path.addLine(to: CGPoint(x: 7, y: 5))
            path.closeSubpath()

            let heading = SKShapeNode(path: path)
            heading.name = "located-user-heading"
            heading.fillColor = .systemBlue
            heading.strokeColor = .white
            heading.lineWidth = 1.5
            heading.lineJoin = .round
            heading.zRotation = -CGFloat(headingDegrees * .pi / 180)
            heading.zPosition = 0.5
            marker.addChild(heading)
        }

        let puck = SKShapeNode(circleOfRadius: 7)
        puck.fillColor = .systemBlue
        puck.strokeColor = .white
        puck.lineWidth = 2.5
        puck.zPosition = 1
        marker.addChild(puck)
        userRoot.addChild(marker)
    }

    /// A filled rect in a table's map units; `transform` is the table's
    /// campus transform (`BigSightVenuePlacement.transform(for:)`).
    private func addRectOverlay(
        _ rect: CGRect,
        transform campusTransform: CGAffineTransform,
        fill: UIColor,
        stroke: UIColor = .clear,
        zPosition: CGFloat
    ) {
        var transform = UnifiedMapProjection.sceneTransform(fromCampus: campusTransform)
        let path = CGPath(rect: rect, transform: &transform)
        let node = SKShapeNode(path: path)
        node.fillColor = fill
        node.strokeColor = stroke
        node.lineWidth = stroke == .clear ? 0 : Self.rectOverlayLineWidth
        // SpriteKit smooths a stroke in scene units, which are metres here:
        // zoomed in, the smoothing grows into a wide blur around the rect.
        node.isAntialiased = false
        node.zPosition = zPosition
        dynamicRoot.addChild(node)
    }

    /// The outline of a rect overlay, in metres.
    private static let rectOverlayLineWidth: CGFloat = 0.07
    static let favoriteBatchName = "favorite-overlay"

    /// The favourites, one shape per colour: a map full of them draws as
    /// at most nine nodes. Each rect still counts on its own for
    /// `isOverlayEmpty`.
    private func addFavoriteOverlays(
        _ bookmarks: [MapBookmark],
        venuesByMapID: [Int: BigSightVenuePlacement]
    ) {
        var pathsByColor: [BookmarkColor: CGMutablePath] = [:]
        for bookmark in bookmarks {
            guard let venue = venuesByMapID[bookmark.mapID],
                  let table = venue.scene.tableByID[bookmark.tableID],
                  isShown(table.id, in: venue),
                  let tableTransform = venue.transform(for: table.id)
            else { continue }
            var transform = UnifiedMapProjection.sceneTransform(fromCampus: tableTransform)
            let rect = subspaceRect(table: table, subspace: bookmark.subspace, scene: venue.scene)
            let path = pathsByColor[bookmark.color] ?? CGMutablePath()
            path.addRect(rect, transform: transform)
            pathsByColor[bookmark.color] = path
            favoriteOverlayFrames.append(
                CGPath(rect: rect, transform: &transform).boundingBoxOfPath
                    .insetBy(dx: -Self.rectOverlayLineWidth, dy: -Self.rectOverlayLineWidth))
        }
        for color in BookmarkColor.allCases {
            guard let path = pathsByColor[color] else { continue }
            let node = SKShapeNode(path: path)
            node.name = Self.favoriteBatchName
            node.fillColor = color.uiColor.withAlphaComponent(0.62)
            node.strokeColor = color.uiColor
            node.lineWidth = Self.rectOverlayLineWidth
            node.isAntialiased = false
            node.zPosition = 43
            dynamicRoot.addChild(node)
        }
    }

    private func addGenreOverlays(
        _ placements: [CatalogMapGenrePlacement],
        scene: CatalogMapScene,
        venue: BigSightVenuePlacement
    ) {
        var pathsByGenre: [Int: CGMutablePath] = [:]

        for placement in placements {
            guard let table = scene.tableByID[placement.tableID],
                isShown(table.id, in: venue),
                let campusTransform = venue.transform(for: table.id)
            else { continue }
            let path = pathsByGenre[placement.genreID] ?? CGMutablePath()
            path.addRect(
                subspaceRect(table: table, subspace: placement.subspace, scene: scene),
                transform: UnifiedMapProjection.sceneTransform(fromCampus: campusTransform)
            )
            pathsByGenre[placement.genreID] = path
        }

        for genreID in pathsByGenre.keys.sorted() {
            guard let path = pathsByGenre[genreID] else { continue }
            let node = SKShapeNode(path: path)
            node.name = "genre-overlay-\(genreID)"
            node.fillColor = genreColor(genreID).withAlphaComponent(0.42)
            node.strokeColor = .clear
            node.lineWidth = 0
            node.zPosition = 41
            genreRoot.addChild(node)
        }
    }

    private func scheduleViewportUpdate(immediate: Bool) {
        viewportWorkItem?.cancel()
        guard let venue = selectedVenue, let view else { return }
        let viewport = CatalogMapViewport(
            sceneID: venue.scene.id,
            mapRect: visibleLocalRect(for: venue, in: view),
            renderedScale: min(venue.metersPerMapPoint, venue.verticalMetersPerMapPoint)
                / max(mapCamera.xScale, 0.000_1)
        )
        let work = DispatchWorkItem { [weak self] in self?.onViewportChange?(viewport) }
        viewportWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.12), execute: work)
    }

    /// The viewport in the venue's map units. With the vector map, in the
    /// frame of every hall and region, so a query by this rectangle finds
    /// each visible table whatever its registration.
    private func visibleLocalRect(for venue: BigSightVenuePlacement, in view: SKView) -> CGRect {
        let points = [
            CGPoint(x: view.bounds.minX, y: view.bounds.minY),
            CGPoint(x: view.bounds.maxX, y: view.bounds.minY),
            CGPoint(x: view.bounds.minX, y: view.bounds.maxY),
            CGPoint(x: view.bounds.maxX, y: view.bounds.maxY),
        ].map { point -> CGPoint in
            UnifiedMapProjection.campusPoint(fromScene: convertPoint(fromView: point))
        }
        let bounds = venue.localBounds(ofCampus: points)
        return bounds.isNull ? CGRect(origin: .zero, size: venue.scene.size) : bounds
    }

    private func updateSemanticScope() {
        // A fitted hall is about 3x the campus scale. Only return to the
        // campus scope once the user is genuinely close to the campus fit.
        if zoomFactor < 1.6, scope == .venue {
            requestedScopeInternally = true
            scope = .campus
            selectedMapID = nil
            onSemanticScopeChange?(.campus, nil)
            return
        }
        guard zoomFactor >= 2.4, scope == .campus else { return }
        let campusPoint = UnifiedMapProjection.campusPoint(fromScene: mapCamera.position)
        guard
            let venue = campus.venues.first(where: { $0.contains(campusPoint: campusPoint) })
        else { return }
        requestedScopeInternally = true
        scope = .venue
        selectedMapID = venue.id
        onSemanticScopeChange?(.venue, venue.id)
    }

    private func dynamicFingerprint(
        selectedTableID: CatalogMapTable.ID?,
        placements: [CatalogMapCirclePlacement],
        artwork: [Int: CGImage],
        matches: [CatalogMapSearchMatch],
        searchActive: Bool,
        genres: [CatalogMapGenrePlacement],
        bookmarks: [MapBookmark],
        primarySharedPlanCircles: [CatalogBookmarkLocation],
        locatedUser: LocatedMapUser?,
        destination: MapDestination?
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(selectedMapID)
        hasher.combine(tableLevel)
        hasher.combine(selectedTableID)
        hasher.combine(placements.count)
        placements.forEach { hasher.combine($0.circleID) }
        hasher.combine(artwork.count)
        artwork.keys.sorted().forEach { hasher.combine($0) }
        hasher.combine(matches.count)
        matches.forEach {
            hasher.combine($0.id)
            hasher.combine($0.mapID)
            hasher.combine($0.tableID)
            hasher.combine($0.subspace)
        }
        hasher.combine(searchActive)
        hasher.combine(genres.count)
        genres.forEach {
            hasher.combine($0.id)
            hasher.combine($0.genreID)
        }
        hasher.combine(bookmarks.count)
        // The model's favourites come from a dictionary, whose order changes
        // with every new copy: sorted, the same favourites hash the same.
        bookmarks.sorted { $0.publicCircleID < $1.publicCircleID }.forEach {
            hasher.combine($0.publicCircleID)
            hasher.combine($0.mapID)
            hasher.combine($0.tableID)
            hasher.combine($0.subspace)
            hasher.combine($0.color.rawValue)
        }
        hasher.combine(primarySharedPlanCircles.count)
        primarySharedPlanCircles.forEach {
            hasher.combine($0.publicCircleID)
            hasher.combine($0.catalogCircleID)
            hasher.combine($0.mapID)
            hasher.combine($0.tableID)
            hasher.combine($0.subspace)
        }
        hasher.combine(locatedUser?.placedAt)
        hasher.combine(destination?.selectedAt)
        return hasher.finalize()
    }

    private func rebuildUserOverlay(_ locatedUser: LocatedMapUser?) {
        userRoot.removeAllChildren()
        guard let locatedUser,
            let venue = campus.venues.first(where: { $0.id == locatedUser.sceneID.mapID })
        else { return }
        addUser(locatedUser, venue: venue)
    }

    private func labelNode(
        text: String,
        at position: CGPoint,
        fontSize: CGFloat,
        color: UIColor,
        zPosition: CGFloat,
        halo: Bool = false,
        maxWidth: CGFloat? = nil
    ) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: ".AppleSystemUIFontRounded-Bold")
        label.text = text
        label.fontSize = fontSize
        label.fontColor = color
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .center
        label.position = position
        label.zPosition = zPosition
        if let maxWidth {
            // Long facility names take two lines, broken only between words.
            // A name that cannot fit loses its title; the icon stays.
            label.numberOfLines = 2
            label.lineBreakMode = .byWordWrapping
            if let title = UnifiedMapMarkerMetrics.facilityTitle(
                text,
                fontSize: fontSize,
                maxWidth: maxWidth
            ) {
                label.text = title.text
                label.preferredMaxLayoutWidth = title.width
            } else {
                label.text = ""
            }
        }
        if halo, let shownText = label.text, !shownText.isEmpty {
            label.addChild(haloNode(for: label, text: shownText, fontSize: fontSize))
        }
        return label
    }

    /// The halo behind a map label: copies of the label in the floor color,
    /// offset in eight directions by the halo width, so roads and floor
    /// artwork never cut through the text.
    ///
    /// The copies use the same font, wrap width, and alignment as the label,
    /// so they line up glyph for glyph. A stroked `attributedText` copy did
    /// not: SpriteKit draws attributed text with other metrics and clips the
    /// stroke at the glyph bounds, so the halo drew as a smear beside the
    /// text.
    private func haloNode(for label: SKLabelNode, text: String, fontSize: CGFloat) -> SKNode {
        let haloColor = appearance.palette.labelHalo
        let radius = UnifiedMapMarkerMetrics.labelHaloWidth
        let container = SKNode()
        container.name = "map-label-halo"
        container.zPosition = -0.05
        let diagonal = radius * 0.7071
        let offsets: [CGPoint] = [
            CGPoint(x: radius, y: 0), CGPoint(x: -radius, y: 0),
            CGPoint(x: 0, y: radius), CGPoint(x: 0, y: -radius),
            CGPoint(x: diagonal, y: diagonal), CGPoint(x: -diagonal, y: diagonal),
            CGPoint(x: diagonal, y: -diagonal), CGPoint(x: -diagonal, y: -diagonal),
        ]
        for offset in offsets {
            let copy = SKLabelNode(fontNamed: label.fontName)
            copy.text = text
            copy.fontSize = fontSize
            copy.fontColor = haloColor
            copy.numberOfLines = label.numberOfLines
            copy.lineBreakMode = label.lineBreakMode
            copy.preferredMaxLayoutWidth = label.preferredMaxLayoutWidth
            copy.horizontalAlignmentMode = label.horizontalAlignmentMode
            copy.verticalAlignmentMode = label.verticalAlignmentMode
            copy.position = offset
            container.addChild(copy)
        }
        return container
    }

    private func markerNode(
        icon: BigSightMapIcon,
        title: String,
        at position: CGPoint,
        iconSize: CGFloat,
        fontSize: CGFloat,
        titleColor: UIColor,
        zPosition: CGFloat,
        labelMaxWidth: CGFloat? = nil
    ) -> (node: SKNode, label: SKLabelNode) {
        let container = SKNode()
        let iconName = icon.rawValue
        container.name = "map-marker-\(iconName)-\(title)"
        container.position = position
        container.zPosition = zPosition

        let backingSize = UnifiedMapMarkerMetrics.backingSize(
            for: icon,
            iconSize: iconSize
        )
        let backing: SKShapeNode
        switch icon.backdrop {
        case .standard:
            backing = SKShapeNode(
                rectOf: CGSize(width: backingSize, height: backingSize),
                cornerRadius: Radius.xSmall
            )
            backing.fillColor = appearance.palette.iconBackground
            backing.strokeColor = appearance.palette.markerStroke
            backing.lineWidth = 0.75
        case .transitYellowCircle:
            backing = SKShapeNode(circleOfRadius: backingSize / 2)
            backing.fillColor = UIColor(
                red: 250.0 / 255.0,
                green: 192.0 / 255.0,
                blue: 44.0 / 255.0,
                alpha: 1
            )
            backing.strokeColor = .clear
            backing.lineWidth = 0
        case .venueBilingualBadge:
            backing = SKShapeNode(
                rectOf: CGSize(width: backingSize, height: backingSize),
                cornerRadius: UnifiedMapMarkerMetrics.venueBadgeCornerRadius(side: backingSize)
            )
            backing.fillColor = appearance.venueBadgeRim
            backing.strokeColor = appearance.venueBadgeRimStroke
            backing.lineWidth = 0.65
        }
        backing.name = "map-marker-backdrop-\(iconName)"
        backing.zPosition = 0
        container.addChild(backing)

        if let badge = icon.venueBadge {
            let inset = UnifiedMapMarkerMetrics.venueBadgePlateInset(side: backingSize)
            let plateSize = backingSize - inset * 2
            let plate = SKShapeNode(
                rectOf: CGSize(width: plateSize, height: plateSize),
                cornerRadius: UnifiedMapMarkerMetrics.venueBadgePlateRadius(side: backingSize)
            )
            plate.name = "map-marker-venue-color-\(iconName)"
            plate.fillColor = markerAccentColor(icon)
            plate.strokeColor = .clear
            plate.lineWidth = 0
            plate.zPosition = 0.5
            container.addChild(plate)

            addVenueBadgeText(
                badge,
                iconName: iconName,
                iconSize: iconSize,
                to: container
            )
        } else if let assetName = icon.assetName,
            let image = UIImage(named: assetName)
        {
            let texture = SKTexture(image: image)
            texture.filteringMode = .linear
            let sprite = SKSpriteNode(texture: texture)
            sprite.name = "map-marker-icon-\(iconName)"
            sprite.size = CGSize(width: iconSize, height: iconSize)
            sprite.color = markerIconColor(icon)
            sprite.colorBlendFactor = 1
            sprite.zPosition = 1
            container.addChild(sprite)
        } else {
            assertionFailure("Missing map marker content: \(iconName)")
        }

        let label = labelNode(
            text: title,
            at: .zero,
            fontSize: fontSize,
            color: titleColor,
            zPosition: 2,
            halo: true,
            maxWidth: labelMaxWidth
        )
        // Below the backing until the screen-space layout picks a side.
        label.position = CGPoint(
            x: 0,
            y: -(backingSize / 2 + UnifiedMapMarkerMetrics.labelClearance + label.frame.height / 2)
        )
        if icon.venueBadge != nil, !title.isEmpty {
            label.addChild(venueTitlePlate(for: label))
        }
        container.addChild(label)
        return (container, label)
    }

    /// A capsule behind a hall title, shown only while that hall is open.
    /// It moves with the title wherever the collision pass places it.
    private func venueTitlePlate(for label: SKLabelNode) -> SKShapeNode {
        let textSize = label.frame.size
        let size = CGSize(
            width: textSize.width + Spacing.small * 2,
            height: textSize.height + Spacing.xSmall
        )
        let plate = SKShapeNode(
            rectOf: size,
            cornerRadius: size.height / 2
        )
        plate.name = Self.venueTitlePlateName
        plate.fillColor = appearance.palette.chromeBackground
        plate.strokeColor = appearance.palette.markerStroke
        plate.lineWidth = 0.5
        // Below the halo copies (-0.05) and the text.
        plate.zPosition = -0.1
        plate.isHidden = true
        return plate
    }

    /// Adds or refreshes the match count on every hall badge. The count is a
    /// lime capsule with dark text, like `StatusBadge(tone: .accent)`, at the
    /// top-trailing corner of the badge.
    private func updateVenueMatchCountBadges() {
        let fontSize: CGFloat = 11
        for index in venueMarkers.indices {
            let marker = venueMarkers[index]
            guard let venueID = marker.venueID else { continue }
            marker.matchCount?.removeFromParent()
            venueMarkers[index].matchCount = nil
            guard let count = searchMatchCountsByVenue[venueID], count > 0 else { continue }

            let text = count.formatted()
            let label = SKLabelNode(fontNamed: ".AppleSystemUIFontRounded-Bold")
            label.text = text
            label.fontSize = fontSize
            label.fontColor = UIColor(named: "OnAccentFill") ?? .black
            label.horizontalAlignmentMode = .center
            label.verticalAlignmentMode = .center
            label.zPosition = 0.1

            let width = max(
                UnifiedMapMarkerMetrics.titleWidth(text, fontSize: fontSize) + Spacing.small,
                fontSize + Spacing.xSmall
            )
            let height = fontSize + Spacing.xSmall
            let capsule = SKShapeNode(
                rectOf: CGSize(width: width, height: height),
                cornerRadius: height / 2
            )
            capsule.name = Self.venueMatchCountName
            capsule.fillColor = UIColor(named: "AccentFill") ?? .systemYellow
            capsule.strokeColor = appearance.palette.markerStroke
            capsule.lineWidth = 0.5
            // Above the plate and glyphs of the badge, below its title.
            capsule.zPosition = 1.5
            let corner = marker.badgeSize / 2 - Spacing.xxSmall
            capsule.position = CGPoint(x: corner, y: corner)
            capsule.isHidden = !isSearchActive
            capsule.addChild(label)
            marker.node.addChild(capsule)
            venueMarkers[index].matchCount = capsule
        }
    }

    private func markerIconColor(_ icon: BigSightMapIcon) -> UIColor {
        return switch icon.backdrop {
        case .standard:
            markerAccentColor(icon)
        case .transitYellowCircle:
            UIColor(red: 0.13, green: 0.09, blue: 0.08, alpha: 1)
        case .venueBilingualBadge:
            .white
        }
    }

    private func markerAccentColor(_ icon: BigSightMapIcon) -> UIColor {
        if let badge = icon.venueBadge {
            return UIColor(
                red: CGFloat(badge.color.red),
                green: CGFloat(badge.color.green),
                blue: CGFloat(badge.color.blue),
                alpha: 1
            )
        }

        return switch icon.accent {
        case .ink: UIColor(red: 0.13, green: 0.09, blue: 0.08, alpha: 1)
        case .red: UIColor(red: 0.85, green: 0.04, blue: 0.16, alpha: 1)
        case .green: UIColor(red: 0, green: 0.60, blue: 0.24, alpha: 1)
        case .blue: UIColor(red: 0, green: 0.34, blue: 0.63, alpha: 1)
        case .amber: UIColor(red: 0.82, green: 0.52, blue: 0.02, alpha: 1)
        case .taupe: UIColor(red: 0.47, green: 0.42, blue: 0.36, alpha: 1)
        }
    }

    private func addVenueBadgeText(
        _ badge: BigSightMapIcon.VenueBadge,
        iconName: String,
        iconSize: CGFloat,
        to container: SKNode
    ) {
        let japanese = labelNode(
            text: badge.japanese,
            at: CGPoint(x: 0, y: iconSize * 0.11),
            fontSize: iconSize * 0.54,
            color: .white,
            zPosition: 1
        )
        japanese.name = "map-marker-venue-kanji-\(iconName)"
        container.addChild(japanese)

        let english = labelNode(
            text: badge.english,
            at: CGPoint(x: 0, y: -iconSize * 0.31),
            fontSize: iconSize * 0.17,
            color: .white,
            zPosition: 1
        )
        english.name = "map-marker-venue-english-\(iconName)"
        container.addChild(english)
    }

    private func dividerSegment(
        for rect: CGRect,
        orientation: CatalogMapTable.Orientation
    ) -> (start: CGPoint, end: CGPoint) {
        switch orientation {
        case .aLeft, .aRight:
            (CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.midX, y: rect.maxY))
        case .aTop, .aBottom:
            (CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY))
        }
    }

    private func subspaceRect(
        table: CatalogMapTable,
        subspace: Int,
        scene: CatalogMapScene
    ) -> CGRect {
        let rect = CGRect(origin: table.origin, size: scene.tableSize)
        switch table.orientation {
        case .aLeft:
            return subspace == 0
                ? CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height)
                : CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .aBottom:
            return subspace == 0
                ? CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2)
                : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)
        case .aRight:
            return subspace == 0
                ? CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height)
                : CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .aTop:
            return subspace == 0
                ? CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)
                : CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2)
        }
    }

    private func subspace(
        at point: CGPoint,
        table: CatalogMapTable,
        scene: CatalogMapScene
    ) -> Int {
        let rect = CGRect(origin: table.origin, size: scene.tableSize)
        return switch table.orientation {
        case .aLeft: point.x < rect.midX ? 0 : 1
        case .aBottom: point.y >= rect.midY ? 0 : 1
        case .aRight: point.x >= rect.midX ? 0 : 1
        case .aTop: point.y < rect.midY ? 0 : 1
        }
    }

    private func normalizedRotation(_ radians: CGFloat) -> CGFloat {
        var value = radians.truncatingRemainder(dividingBy: .pi * 2)
        if value >= .pi { value -= .pi * 2 }
        if value < -.pi { value += .pi * 2 }
        return value
    }

    private func blockColor(_ blockID: Int) -> UIColor {
        UIColor(
            hue: CGFloat((blockID * 47) % 360) / 360,
            saturation: appearance == .dark ? 0.24 : 0.14,
            brightness: appearance == .dark ? 0.28 : 0.98,
            alpha: 1
        )
    }

    private func genreColor(_ genreID: Int) -> UIColor {
        UIColor(
            hue: CGFloat((genreID * 67) % 360) / 360, saturation: 0.58, brightness: 0.92, alpha: 1)
    }

}

extension SKNode {
    fileprivate func descendants<T: SKNode>(of type: T.Type) -> [T] {
        children.flatMap { child in
            let matchingChild = (child as? T).map { [$0] } ?? []
            return matchingChild + child.descendants(of: type)
        }
    }
}

extension UnifiedBigSightScene: @preconcurrency SKViewDelegate {
    func view(_ view: SKView, shouldRenderAtTime time: TimeInterval) -> Bool {
        shouldDrawFrame(at: time)
    }
}
