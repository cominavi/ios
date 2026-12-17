import MapLibre
import UIKit

/// The icons of the base map's facilities (`venue-facility`): the app's
/// marker glyphs (`BigSightMapIcon`) in their accent colours on a light plate, one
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
        /// A second glyph beside the first, on a wider plate: the
        /// wheelchair of a toilet block with an accessible toilet.
        var secondImage: String? = nil
        var secondColor: UIColor? = nil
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
        /// The `venue-facility` layer's `icon-size` stops (zoom, scale), in
        /// zoom order; empty means a scale of 1 at every zoom.
        var iconSizeStops: [(zoom: Double, scale: CGFloat)] = []

        func group(of kind: String) -> String { groups[kind] ?? kind }
        func priority(of kind: String) -> Int { priority[kind] ?? priorityOther }

        /// The size of the plate drawn for `icon`, a `kinds` key (the
        /// feature's `facilityIcon`, else its `kind`), at a scale of 1: a
        /// kind with a second glyph has a wider plate.
        func plateSize(forIcon icon: String?) -> CGSize {
            let glyphs = icon.flatMap { kinds[$0]?.secondImage } == nil ? 1 : 2
            return FacilityIcons.plateSize(glyphs: glyphs, side: size)
        }

        /// The layer's `icon-size` at `zoom`, linear between the stops.
        func iconScale(atZoom zoom: Double) -> CGFloat {
            guard let first = iconSizeStops.first, let last = iconSizeStops.last else { return 1 }
            if zoom <= first.zoom { return first.scale }
            if zoom >= last.zoom { return last.scale }
            for (low, high) in zip(iconSizeStops, iconSizeStops.dropFirst()) where zoom <= high.zoom {
                return low.scale + (high.scale - low.scale) * CGFloat((zoom - low.zoom) / (high.zoom - low.zoom))
            }
            return last.scale
        }

        /// Whether `point` is on the plate of `icon` drawn centred on
        /// `center` at `zoom`: on the icon itself, not on the padding that
        /// MapLibre adds around it.
        func plateContains(_ point: CGPoint, center: CGPoint, icon: String?, zoom: Double) -> Bool {
            let plate = plateSize(forIcon: icon)
            let scale = iconScale(atZoom: zoom)
            return abs(point.x - center.x) <= plate.width * scale / 2
                && abs(point.y - center.y) <= plate.height * scale / 2
        }
    }

    /// The bundled light style's table (both styles carry the same one).
    static let table: Table = {
        guard let style = try? VectorVenueStyle.cachedVenueStyle(named: "VenueLight"),
            let icons = (style["metadata"] as? [String: Any])?["cominavi:facilityIcons"] as? [String: Any]
        else { return Table() }
        var loaded = Self.table(from: icons)
        let layer = (style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == VectorVenueStyle.facilityIconLayerID }
        loaded.iconSizeStops = iconSizeStops((layer?["layout"] as? [String: Any])?["icon-size"])
        return loaded
    }()

    /// The stops of an `icon-size` value: a number, or
    /// `["interpolate", ["linear"], ["zoom"], zoom, scale, ...]`.
    static func iconSizeStops(_ value: Any?) -> [(zoom: Double, scale: CGFloat)] {
        if let number = value as? Double { return [(0, CGFloat(number))] }
        guard let expression = value as? [Any], expression.count >= 5,
            expression.first as? String == "interpolate",
            (expression[1] as? [Any])?.first as? String == "linear",
            (expression[2] as? [Any])?.first as? String == "zoom"
        else { return [] }
        let numbers = expression.dropFirst(3).compactMap { $0 as? Double }
        guard numbers.count == expression.count - 3, numbers.count.isMultiple(of: 2) else { return [] }
        return stride(from: 0, to: numbers.count, by: 2).map { (numbers[$0], CGFloat(numbers[$0 + 1])) }
    }

    static func table(from icons: [String: Any]) -> Table {
        var table = Table()
        for (kind, value) in (icons["kinds"] as? [String: [String: String]]) ?? [:] {
            guard let image = value["image"], let color = value["color"].flatMap(color(hex:)) else { continue }
            table.kinds[kind] = Icon(
                image: image, color: color, secondImage: value["secondImage"],
                secondColor: value["secondColor"].flatMap(color(hex:)))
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
    ///
    /// Every toilet also gets `facilityIcon`, the icon of its rooms
    /// (`toiletIcon`), and a leader the icon of its whole group, which the
    /// icon layer reads before the kind.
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
        func properties(_ point: Point) -> [String: Any] { (features[point.index]["properties"] as? [String: Any]) ?? [:] }
        for group in groups.values {
            let ordered = group.sorted {
                (table.priority(of: $0.kind), $0.id) < (table.priority(of: $1.kind), $1.id)
            }
            for (position, point) in ordered.enumerated() {
                guard let icon = toiletIcon(position == 0 ? ordered.map(properties) : [properties(point)]) else { continue }
                var changed = properties(point)
                changed["facilityIcon"] = icon
                features[point.index]["properties"] = changed
            }
            guard group.count > 1 else { continue }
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

    /// The icon (`Table.kinds` key) of toilets that draw as one: the men's
    /// or the women's figure, both figures when the toilets have both rooms
    /// or one does not say (`toilet`), and `-accessible` when one is an
    /// accessible toilet; `accessibleToilet` for accessible toilets alone.
    /// Nil when none is a toilet. `Tools/MapPreview/web/app.js` does the same.
    static func toiletIcon(_ toilets: [[String: Any]]) -> String? {
        var men = false, women = false, unknown = false, accessible = false
        for properties in toilets {
            switch properties["kind"] as? String {
            case "toilet":
                switch properties["toilet"] as? String {
                case "men": men = true
                case "women": women = true
                case "both": (men, women) = (true, true)
                default: unknown = true
                }
            case "accessibleToilet": accessible = true
            default: continue
            }
        }
        guard men || women || unknown else { return accessible ? "accessibleToilet" : nil }
        let rooms = unknown || (men && women) ? "" : men ? "-men" : "-women"
        return "toilet" + rooms + (accessible ? "-accessible" : "")
    }

    /// The image of a style image name, or nil when it is not a facility
    /// icon or a stairs, escalator or elevator pictogram (`VerticalIcons`).
    static func image(named name: String) -> UIImage? {
        if let image = VerticalIcons.image(named: name) ?? DoorwayIcon.image(named: name) { return image }
        guard name.hasPrefix(prefix) else { return nil }
        if name == otherName { return plate(glyph: nil, color: otherColor, size: table.size) }
        guard let icon = table.kinds[String(name.dropFirst(prefix.count))] else { return nil }
        if let second = icon.secondImage {
            return plate(
                glyphs: [
                    (UIImage(named: icon.image), icon.color),
                    (UIImage(named: second), icon.secondColor ?? icon.color),
                ], size: table.size)
        }
        return plate(glyph: UIImage(named: icon.image), color: icon.color, size: table.size)
    }

    static var names: [String] { table.kinds.keys.sorted().map { prefix + $0 } + [otherName] }

    @MainActor
    static func install(in style: MLNStyle) {
        for name in names + VerticalIcons.names + DoorwayIcon.names where style.image(forName: name) == nil {
            if let image = image(named: name) { style.setImage(image, forName: name) }
        }
    }

    /// The ink of the app's map icons, for a kind without a glyph.
    private static let otherColor = UIColor(red: 0.13, green: 0.09, blue: 0.08, alpha: 1)

    /// Glyphs side by side, each in its colour, on a light, rounded plate
    /// as high as `plate(glyph:color:size:)` and as much wider as each
    /// further glyph needs.
    static func plate(glyphs: [(image: UIImage?, color: UIColor)], size side: CGFloat) -> UIImage {
        let inset = side * 0.16
        let box = side - 2 * inset
        let gap = side * 0.04
        let size = plateSize(glyphs: glyphs.count, side: side)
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
            for (index, glyph) in glyphs.enumerated() {
                let x = inset + CGFloat(index) * (box + gap)
                glyph.image?.withTintColor(glyph.color, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: x, y: inset, width: box, height: box))
            }
        }
    }

    /// The size of a plate with `glyphs` glyphs side by side
    /// (`plate(glyphs:size:)`); one glyph gives a square.
    static func plateSize(glyphs: Int, side: CGFloat) -> CGSize {
        let inset = side * 0.16
        let box = side - 2 * inset
        let gap = side * 0.04
        let count = max(1, glyphs)
        return CGSize(width: 2 * inset + CGFloat(count) * box + CGFloat(count - 1) * gap, height: side)
    }

    /// A glyph in `color` on a light, rounded plate with a thin edge; a dot
    /// when there is no glyph.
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

/// The pictograms of the stairs, escalators and elevators (`venue-vertical`):
/// the app's marker glyph, a rounded square with the pictogram cut out, in
/// the theme's `vertical` colour on a plate of the theme's halo colour, which
/// shows through the cut-out. Each venue style names its own images
/// (`vertical-light-stairs`, `vertical-dark-stairs`) and carries their table
/// as `cominavi:verticalIcons`, which `Tools/MapPreview/make_styles.py`
/// writes. A route marker that means "change level here" can use the same
/// images (`VerticalIcons.name(kind:dark:)`).
enum VerticalIcons {
    struct Table: Equatable {
        var size: CGFloat
        var prefix: String
        var color: UIColor
        var plate: UIColor
        /// Kind (`stairs`) to asset name (`BigSightStairs`).
        var kinds: [String: String]
    }

    /// The tables of both bundled venue styles.
    static let tables: [Table] = ["VenueLight", "VenueDark"].compactMap { name in
        guard let style = try? VectorVenueStyle.cachedVenueStyle(named: name),
            let icons = (style["metadata"] as? [String: Any])?["cominavi:verticalIcons"] as? [String: Any]
        else { return nil }
        return table(from: icons)
    }

    static func table(from icons: [String: Any]) -> Table? {
        guard let prefix = icons["prefix"] as? String,
            let color = (icons["color"] as? String).flatMap(FacilityIcons.color(hex:)),
            let plate = (icons["plate"] as? String).flatMap(FacilityIcons.color(hex:)),
            let kinds = icons["kinds"] as? [String: String]
        else { return nil }
        return Table(size: CGFloat((icons["size"] as? Double) ?? 18), prefix: prefix, color: color, plate: plate, kinds: kinds)
    }

    /// The image name of `kind` in the light or the dark venue style.
    static func name(kind: String, dark: Bool) -> String {
        "vertical-\(dark ? "dark" : "light")-\(kind)"
    }

    static var names: [String] {
        tables.flatMap { table in table.kinds.keys.sorted().map { table.prefix + $0 } }
    }

    static func image(named name: String) -> UIImage? {
        for table in tables where name.hasPrefix(table.prefix) {
            guard let asset = table.kinds[String(name.dropFirst(table.prefix.count))] else { return nil }
            return badge(glyph: UIImage(named: asset), table: table)
        }
        return nil
    }

    /// The glyph's square fills the badge but for a 1-point edge of the
    /// plate colour, which keeps the badge apart from a fill of its own
    /// colour. The Material Symbols square spans 18 of the glyph's 24 units.
    static func badge(glyph: UIImage?, table: Table) -> UIImage {
        let side = table.size
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            table.plate.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: side * 0.22).fill()
            let square = side - 2
            let glyphSide = square * 24 / 18
            let box = CGRect(x: (side - glyphSide) / 2, y: (side - glyphSide) / 2, width: glyphSide, height: glyphSide)
            glyph?.withTintColor(table.color, renderingMode: .alwaysOriginal).draw(in: box)
        }
    }
}

/// The doorway image (`venue-doorway`): a gap in a wall line with a jamb
/// mark at each end, which the style turns along the wall (`wallBearing`).
/// The gap's fill is the walkway colour and covers the wall line under it;
/// the jambs have the wall colour. Each venue style names its own image
/// (`doorway-light`, `doorway-dark`) and carries its measures as
/// `cominavi:doorwayIcon`, which `Tools/MapPreview/make_styles.py` writes.
enum DoorwayIcon {
    struct Table: Equatable {
        var name: String
        var size: CGSize
        var gap: CGFloat
        var jamb: CGFloat
        var gapColor: UIColor
        var wallColor: UIColor
    }

    static let tables: [Table] = ["VenueLight", "VenueDark"].compactMap { name in
        guard let style = try? VectorVenueStyle.cachedVenueStyle(named: name),
            let icon = (style["metadata"] as? [String: Any])?["cominavi:doorwayIcon"] as? [String: Any]
        else { return nil }
        return table(from: icon)
    }

    static func table(from icon: [String: Any]) -> Table? {
        guard let name = icon["name"] as? String,
            let width = icon["width"] as? Double, let height = icon["height"] as? Double,
            let gap = icon["gap"] as? Double, let jamb = icon["jamb"] as? Double,
            let gapColor = (icon["gapColor"] as? String).flatMap(FacilityIcons.color(hex:)),
            let wallColor = (icon["wallColor"] as? String).flatMap(FacilityIcons.color(hex:))
        else { return nil }
        return Table(
            name: name, size: CGSize(width: width, height: height), gap: gap, jamb: jamb,
            gapColor: gapColor, wallColor: wallColor)
    }

    static var names: [String] { tables.map(\.name) }

    static func image(named name: String) -> UIImage? {
        guard let table = tables.first(where: { $0.name == name }) else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: table.size, format: format).image { _ in
            let size = table.size
            table.gapColor.setFill()
            UIRectFill(CGRect(x: 0, y: (size.height - table.gap) / 2, width: size.width, height: table.gap))
            table.wallColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: table.jamb, height: size.height), cornerRadius: table.jamb / 2).fill()
            UIBezierPath(
                roundedRect: CGRect(x: size.width - table.jamb, y: 0, width: table.jamb, height: size.height),
                cornerRadius: table.jamb / 2
            ).fill()
        }
    }
}
