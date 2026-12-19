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
                guard state.hasVenueMap else { return }
                EventLayerStore.shared.load(comiketNo: state.eventLayerComiketNo)
            }
            .task { UnifiedMapHostView.prewarmChrome() }
            // While the catalog opens, compose the vector style off the
            // main thread, so the map does not compose it when it appears.
            .task(id: state.hasVenueMap) {
                guard state.hasVenueMap else { return }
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
                    },
                    onSelectVenueLevel: model.select(level:),
                    onSelectVenueFacilities: { ids in
                        state.selectedVenueFacilityIDs = ids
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
                    chromeObstacles: state.chromeFrames.obstacles,
                    selection: state.mapSelection,
                    calloutFrame: state.chromeFrames.calloutInMap
                )
                .allowsHitTesting(model.phase == .ready)
            } else if case .failed(let message) = model.phase {
                // Between the chrome: centered in that room, and scrolled
                // when the largest text sizes make it taller.
                GeometryReader { room in
                    ScrollView {
                        failure(message)
                            .frame(maxWidth: .infinity, minHeight: room.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .padding(chromeInsets)
            } else {
                MapLoadingView(
                    message: model.scope == .campus ? "Loading campus…" : "Loading venue…"
                )
            }

        }
    }
}

extension MapCanvasLayer {
    /// A plain stack, not `ContentUnavailableView`: in a scroll view that
    /// view lays out wider than the room, and its text was cut at the side.
    fileprivate func failure(_ message: String) -> some View {
        VStack(spacing: Spacing.medium) {
            LucideIcon("map.fill", size: 40)
                .foregroundStyle(.secondary)
            Text("Map unavailable")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .foregroundStyle(.secondary)
            // A Comiket with no map has nothing to retry.
            if state.hasVenueMap {
                Button {
                    model.load()
                } label: {
                    LucideLabel("Try Again", icon: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("map-retry-button")
            }
        }
        .multilineTextAlignment(.center)
        .padding(Spacing.large)
    }

    /// The room under the selectors and beside the location controls, as
    /// padding. The canvas ignores the safe area, so these insets also keep
    /// the text off the iPhone's side tab bar.
    fileprivate var chromeInsets: EdgeInsets {
        guard let insets = state.chromeFrames.contentInsets else { return EdgeInsets() }
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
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
