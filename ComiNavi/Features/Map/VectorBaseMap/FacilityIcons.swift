import MapLibre
import UIKit

/// The icons of the base map's facilities (`venue-facility`): the app's
/// marker glyphs in the raster map's marker colours on a light plate, one
/// image per facility kind, named `facility-<kind>`. The table of kinds,
/// glyphs and colours is the venue style's `cominavi:facilityIcons`, which
/// `Tools/MapPreview/make_styles.py` writes, so the web preview draws the
/// same icons. A kind without an icon gets `facility-other`, a dot.
enum FacilityIcons {
    static let prefix = "facility-"
    static let otherName = "facility-other"

    struct Icon: Equatable {
        let image: String
        let color: UIColor
    }

    struct Table {
        /// The plate's side in points.
        var size: CGFloat = 22
        var kinds: [String: Icon] = [:]
        /// How near facilities of one group draw one icon, and which kinds
        /// group with another kind (`accessibleToilet` with `toilet`).
        var groupMeters: Double = 0
        var groups: [String: String] = [:]
        /// The group's leader has the lowest.
        var priority: [String: Int] = [:]
        var priorityOther = 0

        func group(of kind: String) -> String { groups[kind] ?? kind }
        func priority(of kind: String) -> Int { priority[kind] ?? priorityOther }
    }

    /// The bundled light style's table (both styles carry the same one).
    static let table: Table = {
        guard let style = try? VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main),
            let icons = (style["metadata"] as? [String: Any])?["cominavi:facilityIcons"] as? [String: Any]
        else { return Table() }
        return table(from: icons)
    }()

    static func table(from icons: [String: Any]) -> Table {
        var table = Table()
        for (kind, value) in (icons["kinds"] as? [String: [String: String]]) ?? [:] {
            guard let image = value["image"], let color = value["color"].flatMap(color(hex:)) else { continue }
            table.kinds[kind] = Icon(image: image, color: color)
        }
        table.size = CGFloat((icons["size"] as? Double) ?? 22)
        table.groupMeters = (icons["groupMeters"] as? Double) ?? 0
        table.groups = (icons["groups"] as? [String: String]) ?? [:]
        table.priority = (icons["priority"] as? [String: Int]) ?? [:]
        table.priorityOther = (icons["priorityOther"] as? Int) ?? 0
        return table
    }

    static let metresPerDegree = 111_320.0
    static let venueLatitude = 35.63

    /// The venue styles' filter clause that leaves the group members out.
    static var memberClause: [Any] { ["!=", ["get", "facilityGroup"], "member"] }

    /// The facility layers' filter with the members of a hidden leader
    /// drawn again: a closed area can close a toilet block's leader and not
    /// all of its members (`VectorVenueStyle.filters`).
    static func filter(_ filter: [Any], showingMembersOf hiddenLeaders: [String]) -> [Any] {
        let clause = String(decoding: try! JSONSerialization.data(withJSONObject: memberClause), as: UTF8.self)
        func rewrite(_ value: Any) -> Any {
            guard let array = value as? [Any] else { return value }
            if let data = try? JSONSerialization.data(withJSONObject: array),
                String(decoding: data, as: UTF8.self) == clause
            {
                return ["any", memberClause, ["in", ["get", "groupLeader"], ["literal", hiddenLeaders]]] as [Any]
            }
            return array.map(rewrite)
        }
        return filter.map(rewrite)
    }

    /// A copy of the base map in which the facilities of each group draw
    /// one icon and one label: a toilet block's men's, women's and
    /// accessible toilets. Facilities of one group (`Table.groups`, else the
    /// kind) on the same levels within `groupMeters` of another of them are
    /// one group. Its leader, the lowest `priority`, then the lowest id, gets
    /// `groupLabel`, the group's labels one per line; the others get
    /// `facilityGroup: "member"`, which the venue styles do not draw, and
    /// `groupLeader`, the leader's id. The web
    /// preview (`Tools/MapPreview/web/app.js`) groups the same way. Run it
    /// after `VenueBaseMap.withLabels`.
    static func withGroups(_ collection: [String: Any], table: Table = table) -> [String: Any] {
        guard table.groupMeters > 0, var features = collection["features"] as? [[String: Any]] else { return collection }
        struct Point {
            let index: Int
            let id: String
            let kind: String
            let levels: [Int]
            let x: Double
            let y: Double
        }
        var points: [Point] = []
        for (index, feature) in features.enumerated() {
            guard let properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "facility",
                let id = properties["id"] as? String,
                let kind = properties["kind"] as? String, kind != "station", kind != "stationExit",
                let geometry = feature["geometry"] as? [String: Any], geometry["type"] as? String == "Point",
                let coordinates = geometry["coordinates"] as? [Double], coordinates.count >= 2
            else { continue }
            // Metres on a local plane at the venue's latitude: the venue is a
            // few hundred metres wide.
            points.append(Point(
                index: index, id: id, kind: kind, levels: (properties["levels"] as? [Int]) ?? [],
                x: coordinates[0] * metresPerDegree * cos(venueLatitude * .pi / 180),
                y: coordinates[1] * metresPerDegree))
        }
        var parent = Array(points.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { i = parent[i] }
            return i
        }
        for i in points.indices {
            for j in 0..<i {
                let (a, b) = (points[i], points[j])
                guard table.group(of: a.kind) == table.group(of: b.kind), a.levels == b.levels,
                    hypot(a.x - b.x, a.y - b.y) <= table.groupMeters
                else { continue }
                parent[root(i)] = root(j)
            }
        }
        var groups: [Int: [Point]] = [:]
        for i in points.indices { groups[root(i), default: []].append(points[i]) }
        for group in groups.values where group.count > 1 {
            let ordered = group.sorted {
                (table.priority(of: $0.kind), $0.id) < (table.priority(of: $1.kind), $1.id)
            }
            var labels: [String] = []
            for point in ordered {
                if let label = (features[point.index]["properties"] as? [String: Any])?["label"] as? String,
                    !labels.contains(label)
                {
                    labels.append(label)
                }
            }
            for (position, point) in ordered.enumerated() {
                var properties = (features[point.index]["properties"] as? [String: Any]) ?? [:]
                if position == 0 {
                    if !labels.isEmpty { properties["groupLabel"] = labels.joined(separator: "\n") }
                } else {
                    properties["facilityGroup"] = "member"
                    properties["groupLeader"] = ordered[0].id
                }
                features[point.index]["properties"] = properties
            }
        }
        var result = collection
        result["features"] = features
        return result
    }

    /// The image of a style image name, or nil when it is not a facility icon.
    static func image(named name: String) -> UIImage? {
        guard name.hasPrefix(prefix) else { return nil }
        if name == otherName { return plate(glyph: nil, color: otherColor, size: table.size) }
        guard let icon = table.kinds[String(name.dropFirst(prefix.count))] else { return nil }
        return plate(glyph: UIImage(named: icon.image), color: icon.color, size: table.size)
    }

    static var names: [String] { table.kinds.keys.sorted().map { prefix + $0 } + [otherName] }

    @MainActor
    static func install(in style: MLNStyle) {
        for name in names where style.image(forName: name) == nil {
            if let image = image(named: name) { style.setImage(image, forName: name) }
        }
    }

    /// The raster map's ink, for a kind without a glyph.
    private static let otherColor = UIColor(red: 0.13, green: 0.09, blue: 0.08, alpha: 1)

    /// A glyph in `color` on a light, rounded plate with a thin edge, as the
    /// raster map's facility markers; a dot when there is no glyph.
    static func plate(glyph: UIImage?, color: UIColor, size side: CGFloat) -> UIImage {
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let plate = UIBezierPath(
                roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: side * 0.2)
            UIColor.white.setFill()
            plate.fill()
            UIColor(white: 0, alpha: 0.18).setStroke()
            plate.lineWidth = 1
            plate.stroke()
            let inset = side * 0.16
            let box = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            if let glyph {
                glyph.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: box)
            } else {
                color.setFill()
                UIBezierPath(ovalIn: box.insetBy(dx: side * 0.18, dy: side * 0.18)).fill()
            }
        }
    }

    /// `#RRGGBB`.
    static func color(hex: String) -> UIColor? {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
    }
}
