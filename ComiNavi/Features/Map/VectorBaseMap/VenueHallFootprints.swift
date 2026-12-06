import CoreGraphics
import Foundation

/// The halls of the base map as campus polygons with their levels: which hall
/// a GPS fix lies in (cominavi/cominavi#84).
///
/// West 3 and 4 lie above West 1 and 2, and South 3 and 4 above South 1 and
/// 2, so a fix there lies in a hall on 1F and one on 4F. A phone at Big Sight
/// reports no floor, so `halls(containing:shownLevel:)` puts the shown
/// level first.
struct VenueHallFootprints: Sendable {
    struct Hall: Equatable, Sendable {
        /// The base map `id`, for example `hall.w3`.
        let id: String
        let levels: [Int]
        /// The outer ring in campus coordinates (`BigSightCampusLayout.project`).
        let ring: [CGPoint]

        func contains(_ point: CGPoint) -> Bool {
            guard ring.count >= 3 else { return false }
            var inside = false
            var previous = ring[ring.count - 1]
            for current in ring {
                if (current.y > point.y) != (previous.y > point.y) {
                    let x = (previous.x - current.x) * (point.y - current.y) / (previous.y - current.y) + current.x
                    if point.x < x { inside.toggle() }
                }
                previous = current
            }
            return inside
        }
    }

    let halls: [Hall]

    init(halls: [Hall]) {
        self.halls = halls
    }

    /// The `hall` polygons of a base map collection.
    init(collection: [String: Any]) {
        var halls: [Hall] = []
        for item in (collection["features"] as? [Any]) ?? [] {
            guard let feature = item as? [String: Any],
                let properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "hall",
                let id = properties["id"] as? String,
                let levels = properties["levels"] as? [Int],
                let geometry = feature["geometry"] as? [String: Any],
                geometry["type"] as? String == "Polygon",
                let rings = geometry["coordinates"] as? [[[Double]]],
                let outer = rings.first
            else { continue }
            let ring = outer.compactMap { position -> CGPoint? in
                guard position.count >= 2 else { return nil }
                return BigSightCampusLayout.project(GeographicCoordinate(latitude: position[1], longitude: position[0]))
            }
            halls.append(Hall(id: id, levels: levels, ring: ring))
        }
        self.halls = halls
    }

    /// The bundled base map's halls, read once.
    static let bundled = VenueHallFootprints(collection: (try? VenueBaseMap.load()) ?? [:])

    /// The halls whose polygon holds the point, on every level.
    func halls(containing point: CGPoint) -> [Hall] {
        halls.filter { $0.contains(point) }
    }

    /// The halls at a point, in the order a fix there should try them: the
    /// halls on the shown level first, then the rest from the lowest level up.
    /// Where a hall on 4F lies above one on 1F, the attendee tells the map
    /// which floor they are on by the level it shows; the default 1F wins
    /// otherwise.
    func halls(containing point: CGPoint, shownLevel: Int?) -> [Hall] {
        halls(containing: point).sorted { lhs, rhs in
            let lhsShown = shownLevel.map(lhs.levels.contains) ?? false
            let rhsShown = shownLevel.map(rhs.levels.contains) ?? false
            if lhsShown != rhsShown { return lhsShown }
            return (lhs.levels.min() ?? 0, lhs.id) < (rhs.levels.min() ?? 0, rhs.id)
        }
    }
}
