import Foundation

/// Zoom rules of the vector venue that the SpriteKit scene follows
/// (`docs/design/map-vector.md`, "Zoom rules"). The style itself holds the
/// rest as layer `minzoom`s.
enum VectorVenueZoom {
    /// Hall names appear from this MapLibre zoom.
    static let hallLabels = 15.0

    /// Whether the scene shows its hall badges when the vector map draws the
    /// hall names: below `hallLabels`, so a hall never shows its badge title
    /// and its vector name at once.
    static func showsHallBadges(mapZoom: Double) -> Bool {
        mapZoom < hallLabels
    }
}

/// The opacity of the scene's hall badges when the vector map draws the
/// hall names: 1 where `VectorVenueZoom.showsHallBadges`, else 0, with no
/// value in between at rest (the iPhone overview sat inside the old zoom
/// span of the fade and showed them half transparent, cominavi/cominavi#87).
///
/// - The badges hide at once at `hallLabels`, where MapLibre draws the hall
///   names, so a hall never shows its badge and its name in one frame.
/// - While the camera moves, hidden badges show again only below
///   `hallLabels - hysteresis`, so a slow pinch that hovers around
///   `hallLabels` does not make them blink. At rest the plain rule applies:
///   the vector names also hide below `hallLabels`, so a camera that stops
///   between the two would leave the halls with no name.
/// - They return over `duration`, with no fade under Reduce Motion.
struct HallBadgeFade {
    static let duration: TimeInterval = 0.2
    static let hysteresis = 0.1

    private(set) var opacity = 1.0
    private var target: Double?
    private var start: (opacity: Double, time: TimeInterval)?

    var isRunning: Bool { start != nil }

    /// Makes the next `update` take its value at once, for the first camera
    /// of a scene.
    mutating func reset() {
        target = nil
        start = nil
    }

    /// The opacity at `time` for the camera at `mapZoom`. The first call
    /// after `reset` takes its value at once, and so does every call with
    /// `animated` off. `cameraIsMoving`: a gesture or a camera animation is
    /// under way.
    mutating func update(mapZoom: Double, time: TimeInterval, animated: Bool, cameraIsMoving: Bool) -> Double {
        let shows =
            target == 0 && cameraIsMoving
            ? mapZoom < VectorVenueZoom.hallLabels - Self.hysteresis
            : VectorVenueZoom.showsHallBadges(mapZoom: mapZoom)
        let newTarget = shows ? 1.0 : 0.0
        if newTarget != target {
            let fadesIn = animated && target != nil && newTarget > opacity
            target = newTarget
            start = fadesIn ? (opacity, time) : nil
        }
        guard animated, let start else {
            start = nil
            opacity = newTarget
            return opacity
        }
        // Within a microsecond of the end counts as the end: the time is a
        // sum of floating-point seconds.
        let elapsed = time - start.time
        if elapsed >= Self.duration - 1e-6 {
            opacity = newTarget
            self.start = nil
        } else {
            opacity = start.opacity + (newTarget - start.opacity) * max(elapsed, 0) / Self.duration
        }
        return opacity
    }
}
