import Combine
import SwiftUI
import UIKit

/// The map, or its loading and failure states, under the chrome. The same
/// view in the SwiftUI screen and in `MapViewController`.
struct MapCanvasLayer: View {
    private static let currentLocationSheetHeight: CGFloat = 430

    let state: MapScreenState

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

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
            .task { UnifiedMapHostView.prewarmChrome() }
            // While the catalog opens, compose the vector style off the
            // main thread, so the map does not compose it when it appears.
            .task(id: state.usesVectorMap) {
                guard state.usesVectorMap else { return }
                VectorVenueStyle.prewarm(UnifiedMapAppearance(colorScheme))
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
