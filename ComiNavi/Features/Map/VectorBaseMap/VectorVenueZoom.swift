import Foundation

/// Zoom rules of the vector venue that the SpriteKit scene follows
/// (`docs/design/map-vector.md`, "Zoom rules"). The style itself holds the
/// rest as layer `minzoom`s.
enum VectorVenueZoom {
    /// Hall names appear from this MapLibre zoom.
    static let hallLabels = 15.0
    /// The hall badges fade out over this span below `hallLabels`, so a hall
    /// never shows its badge title and its vector name at once.
    static let hallBadgeFade = 0.5

    /// The opacity of the scene's hall badges at a MapLibre zoom when the
    /// vector map draws the hall names: 1 at the overview, 0 from `hallLabels`.
    static func hallBadgeOpacity(mapZoom: Double) -> Double {
        min(max((hallLabels - mapZoom) / hallBadgeFade, 0), 1)
    }
}
