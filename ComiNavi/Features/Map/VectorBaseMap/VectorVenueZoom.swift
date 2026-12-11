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
/// hall names: 1 where `VectorVenueZoom.showsHallBadges`, else 0. A change
/// runs over `duration` rather than over a span of zoom, so no camera leaves
/// the badges half transparent (the iPhone overview sat inside the old
/// span, cominavi/cominavi#87).
struct HallBadgeFade {
    static let duration: TimeInterval = 0.2

    private(set) var opacity = 1.0
    private var target: Double?
    private var start: (opacity: Double, time: TimeInterval)?

    var isRunning: Bool { start != nil }

    /// The opacity at `time` for the camera at `mapZoom`. The first call
    /// takes its value at once, and so does every call with `animated` off
    /// (Reduce Motion).
    mutating func update(mapZoom: Double, time: TimeInterval, animated: Bool) -> Double {
        let newTarget = VectorVenueZoom.showsHallBadges(mapZoom: mapZoom) ? 1.0 : 0.0
        if newTarget != target {
            let isFirst = target == nil
            target = newTarget
            start = animated && !isFirst ? (opacity, time) : nil
            if start == nil { opacity = newTarget }
        }
        if let start {
            // Within a microsecond of the end counts as the end: the time is
            // a sum of floating-point seconds.
            let elapsed = time - start.time
            if elapsed >= Self.duration - 1e-6 {
                opacity = newTarget
                self.start = nil
            } else {
                opacity = start.opacity + (newTarget - start.opacity) * max(elapsed, 0) / Self.duration
            }
        }
        return opacity
    }
}
