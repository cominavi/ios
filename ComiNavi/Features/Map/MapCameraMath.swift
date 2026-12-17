import CoreGraphics
import Foundation

/// How the map coasts after a drag, in screen points, the same at every zoom.
///
/// Measured against Apple Maps on 2026-12-06 (cominavi/cominavi#75): after
/// release the speed falls exponentially with a time constant of about
/// 0.19 s, at every zoom level. The coast continues from the release
/// velocity, so the map never jumps or stalls when the finger lifts.
enum MapPanInertia {
    /// Time for the speed to fall to 1/e of its value.
    static let timeConstant: TimeInterval = 0.19
    /// A release slower than this is a drag that stopped, not a flick: the
    /// map stays where the finger left it.
    static let minimumReleaseSpeed: CGFloat = 80
    /// The coast ends when the speed falls below this.
    static let stopSpeed: CGFloat = 10
    /// UIKit can report a spike on the last touch sample; a flick faster
    /// than this coasts as if it were this fast.
    static let maximumReleaseSpeed: CGFloat = 8_000

    /// The velocity the coast starts with, or `nil` when the release is too
    /// slow to coast.
    static func initialVelocity(release velocity: CGVector) -> CGVector? {
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed.isFinite, speed >= minimumReleaseSpeed else { return nil }
        let scale = min(1, maximumReleaseSpeed / speed)
        return CGVector(dx: velocity.dx * scale, dy: velocity.dy * scale)
    }

    /// Distance travelled and the remaining velocity after `elapsed` seconds
    /// of coasting from `velocity`.
    static func advance(
        _ velocity: CGVector,
        by elapsed: TimeInterval
    ) -> (offset: CGVector, velocity: CGVector) {
        let decay = CGFloat(exp(-max(0, elapsed) / timeConstant))
        let travel = CGFloat(timeConstant) * (1 - decay)
        return (
            CGVector(dx: velocity.dx * travel, dy: velocity.dy * travel),
            CGVector(dx: velocity.dx * decay, dy: velocity.dy * decay)
        )
    }

    /// The whole coast from a release velocity, until the speed falls below
    /// `stopSpeed`.
    static func coast(release velocity: CGVector) -> (offset: CGVector, duration: TimeInterval) {
        guard let start = initialVelocity(release: velocity) else { return (.zero, 0) }
        let speed = hypot(start.dx, start.dy)
        let duration = timeConstant * log(Double(speed / stopSpeed))
        return (advance(start, by: duration).offset, duration)
    }
}

/// Screen area covered by map chrome (banners, selectors, bottom controls),
/// in points from each edge of the map view, safe area included.
struct MapViewportInsets: Equatable, Sendable {
    var top: CGFloat
    var left: CGFloat
    var bottom: CGFloat
    var right: CGFloat

    static let zero = MapViewportInsets(top: 0, left: 0, bottom: 0, right: 0)
}

/// A one-shot request to frame part of the campus. A new `id` frames the
/// same target again, for example after the user panned away.
struct MapCameraFitRequest: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        /// Halls and stations, the initial campus view.
        case campusOverview
        /// Every space that matches the active search.
        case searchMatches
    }

    let id: UUID
    let target: Target

    init(_ target: Target, id: UUID = UUID()) {
        self.id = id
        self.target = target
    }
}

/// A SpriteKit camera position and scale, in scene units per screen point.
struct MapCameraFit: Equatable {
    let position: CGPoint
    let scale: CGFloat
}

enum MapCameraMath {
    static let compassAlignmentTolerance: CGFloat = .pi / 180
    static let locationMarkerViewportPadding: CGFloat = 28

    /// The point that remains visible when bottom chrome, such as a map sheet,
    /// obscures part of the full rendering surface.
    static func visibleViewportCenter(
        viewportSize: CGSize,
        bottomInset: CGFloat
    ) -> CGPoint {
        let visibleBottom = max(0, viewportSize.height - max(0, bottomInset))
        return CGPoint(x: viewportSize.width / 2, y: visibleBottom / 2)
    }

    /// Returns the largest zoom multiplier, no greater than one, that moves a
    /// rendered location into the unobscured viewport, using the visible
    /// viewport center as the stationary zoom anchor.
    static func zoomOutFactorToReveal(
        location: CGPoint,
        renderedBy transform: CGAffineTransform,
        viewportSize: CGSize,
        bottomInset: CGFloat,
        padding: CGFloat
    ) -> CGFloat {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1 }

        let visibleBottom = max(0, viewportSize.height - max(0, bottomInset))
        let horizontalPadding = min(max(0, padding), viewportSize.width / 2)
        let verticalPadding = min(max(0, padding), visibleBottom / 2)
        let safeRect = CGRect(
            x: horizontalPadding,
            y: verticalPadding,
            width: viewportSize.width - horizontalPadding * 2,
            height: visibleBottom - verticalPadding * 2
        )
        let renderedLocation = location.applying(transform)
        guard renderedLocation.x.isFinite, renderedLocation.y.isFinite else { return 1 }
        guard !safeRect.contains(renderedLocation) else { return 1 }

        let anchor = visibleViewportCenter(
            viewportSize: viewportSize,
            bottomInset: bottomInset
        )
        let delta = CGPoint(
            x: renderedLocation.x - anchor.x,
            y: renderedLocation.y - anchor.y
        )
        var factor: CGFloat = 1

        if renderedLocation.x < safeRect.minX, delta.x < 0 {
            factor = min(factor, (safeRect.minX - anchor.x) / delta.x)
        } else if renderedLocation.x > safeRect.maxX, delta.x > 0 {
            factor = min(factor, (safeRect.maxX - anchor.x) / delta.x)
        }
        if renderedLocation.y < safeRect.minY, delta.y < 0 {
            factor = min(factor, (safeRect.minY - anchor.y) / delta.y)
        } else if renderedLocation.y > safeRect.maxY, delta.y > 0 {
            factor = min(factor, (safeRect.maxY - anchor.y) / delta.y)
        }

        return min(max(factor, 0), 1)
    }

    /// Projects SpriteKit scene coordinates into UIKit view coordinates for a
    /// scaled and rotated camera.
    static func spriteKitViewTransform(
        viewportSize: CGSize,
        cameraPosition: CGPoint,
        cameraScale: CGFloat,
        cameraRotation: CGFloat
    ) -> CGAffineTransform {
        guard cameraScale.isFinite, cameraScale > 0 else { return .identity }

        let cosine = cos(cameraRotation) / cameraScale
        let sine = sin(cameraRotation) / cameraScale
        return CGAffineTransform(
            a: cosine,
            b: sine,
            c: sine,
            d: -cosine,
            tx: viewportSize.width / 2 - cosine * cameraPosition.x
                - sine * cameraPosition.y,
            ty: viewportSize.height / 2 - sine * cameraPosition.x
                + cosine * cameraPosition.y
        )
    }

    /// Positions a SpriteKit camera so `scenePoint` renders at a requested
    /// UIKit screen point, including when the camera is scaled and rotated.
    static func spriteKitCameraPosition(
        focusing scenePoint: CGPoint,
        at screenPoint: CGPoint,
        viewportSize: CGSize,
        cameraScale: CGFloat,
        cameraRotation: CGFloat
    ) -> CGPoint {
        let viewOffset = CGPoint(
            x: screenPoint.x - viewportSize.width / 2,
            y: screenPoint.y - viewportSize.height / 2
        )
        let cameraLocalOffset = CGPoint(
            x: viewOffset.x * cameraScale,
            y: -viewOffset.y * cameraScale
        )
        let cosine = cos(cameraRotation)
        let sine = sin(cameraRotation)
        let sceneOffset = CGPoint(
            x: cameraLocalOffset.x * cosine - cameraLocalOffset.y * sine,
            y: cameraLocalOffset.x * sine + cameraLocalOffset.y * cosine
        )
        return CGPoint(
            x: scenePoint.x - sceneOffset.x,
            y: scenePoint.y - sceneOffset.y
        )
    }

    /// Fits a scene-space rectangle into the part of the viewport that chrome
    /// does not cover, for a camera with the given rotation. Returns `nil`
    /// when the viewport or rectangle is degenerate.
    ///
    /// When the insets leave less than 40% of either viewport side, the
    /// insets are ignored so a short landscape view still frames the content.
    /// `scaleRange` clamps the result, and the clamped scale still centers
    /// the rectangle in the free area.
    static func spriteKitCameraFit(
        sceneRect: CGRect,
        viewportSize: CGSize,
        insets: MapViewportInsets,
        padding: CGFloat,
        cameraRotation: CGFloat = 0,
        scaleRange: ClosedRange<CGFloat>? = nil
    ) -> MapCameraFit? {
        guard viewportSize.width > 1, viewportSize.height > 1,
            !sceneRect.isNull, !sceneRect.isInfinite,
            sceneRect.width > 0 || sceneRect.height > 0
        else { return nil }

        var visible = CGRect(
            x: insets.left,
            y: insets.top,
            width: viewportSize.width - insets.left - insets.right,
            height: viewportSize.height - insets.top - insets.bottom
        )
        if visible.width < viewportSize.width * 0.4 || visible.height < viewportSize.height * 0.4 {
            visible = CGRect(origin: .zero, size: viewportSize)
        }
        let available = visible.insetBy(
            dx: min(max(0, padding), visible.width / 4),
            dy: min(max(0, padding), visible.height / 4)
        )

        // Measure the rectangle as the rotated camera sees it at one scene
        // unit per point, then scale so that extent fits the free area.
        let center = CGPoint(x: sceneRect.midX, y: sceneRect.midY)
        let unitTransform = spriteKitViewTransform(
            viewportSize: viewportSize,
            cameraPosition: center,
            cameraScale: 1,
            cameraRotation: cameraRotation
        )
        let corners = [
            CGPoint(x: sceneRect.minX, y: sceneRect.minY),
            CGPoint(x: sceneRect.maxX, y: sceneRect.minY),
            CGPoint(x: sceneRect.minX, y: sceneRect.maxY),
            CGPoint(x: sceneRect.maxX, y: sceneRect.maxY),
        ].map { $0.applying(unitTransform) }
        let extentWidth = (corners.map(\.x).max() ?? 0) - (corners.map(\.x).min() ?? 0)
        let extentHeight = (corners.map(\.y).max() ?? 0) - (corners.map(\.y).min() ?? 0)
        var scale = max(
            extentWidth / max(available.width, 1),
            extentHeight / max(available.height, 1)
        )
        if let scaleRange {
            scale = min(scaleRange.upperBound, max(scaleRange.lowerBound, scale))
        }
        guard scale.isFinite, scale > 0 else { return nil }

        let position = spriteKitCameraPosition(
            focusing: center,
            at: CGPoint(x: visible.midX, y: visible.midY),
            viewportSize: viewportSize,
            cameraScale: scale,
            cameraRotation: cameraRotation
        )
        return MapCameraFit(position: position, scale: scale)
    }

    /// The north indicator rotates with map content so its tip continues to
    /// point toward geographic north on screen. Camera APIs often expose the
    /// inverse bearing, which is not the angle the indicator itself needs.
    static func northIndicatorRotation(mapRotation: CGFloat) -> CGFloat {
        normalizedRotation(mapRotation)
    }

    /// Picks the compass button's next stop. A freely rotated map returns to
    /// north first; a north-up map advances directly to the venue grid.
    static func compassTargetRotation(
        currentRotation: CGFloat,
        gridAlignedRotation: CGFloat
    ) -> CGFloat {
        isRotation(currentRotation, alignedWith: 0)
            ? normalizedRotation(gridAlignedRotation)
            : 0
    }

    static func isRotation(
        _ rotation: CGFloat,
        alignedWith target: CGFloat,
        tolerance: CGFloat = compassAlignmentTolerance
    ) -> Bool {
        abs(normalizedRotation(rotation - target)) <= tolerance
    }

    /// A rectangular venue grid has the same screen alignment after any
    /// quarter turn. Return the equivalent rotation closest to north-up.
    static func nearestQuarterTurnEquivalent(_ rotation: CGFloat) -> CGFloat {
        let quarterTurn = CGFloat.pi / 2
        let normalized = normalizedRotation(rotation)
        return normalizedRotation(
            normalized - (normalized / quarterTurn).rounded() * quarterTurn
        )
    }

    /// Rotates a device heading into screen space after the user rotates the map.
    static func headingIndicatorRotation(
        headingDegrees: Double,
        mapRotation: CGFloat
    ) -> CGFloat {
        normalizedRotation(
            CGFloat(headingDegrees * .pi / 180) + mapRotation
        )
    }

    static func normalizedRotation(_ radians: CGFloat) -> CGFloat {
        guard radians.isFinite else { return 0 }
        let fullTurn = CGFloat.pi * 2
        var result = radians.truncatingRemainder(dividingBy: fullTurn)
        if result >= .pi { result -= fullTurn }
        if result < -.pi { result += fullTurn }
        return result
    }
}
