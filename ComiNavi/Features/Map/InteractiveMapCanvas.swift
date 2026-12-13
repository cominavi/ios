import Combine
import SwiftUI
import UIKit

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

struct InteractiveMapCanvas: View {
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
