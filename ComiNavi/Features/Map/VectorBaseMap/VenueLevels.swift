import Foundation

/// The levels of the vector map (`docs/design/map-vector.md`, "Levels"): their
/// names, which level shows a table, and the "to 4F" text of the stairs,
/// escalators and elevators.
enum VenueLevels {
    /// The levels in the order the switcher stacks them, top first.
    static let switcherOrder = VenueStyleFilter.levels.sorted(by: >)

    /// The short name on the map and the switcher: "1F", "2F", "4F". The
    /// official floor plans use it in every language.
    static func name(_ level: Int) -> String {
        "\(level)F"
    }

    /// The VoiceOver name of a level.
    static func accessibilityName(_ level: Int) -> String {
        String(localized: "Floor \(level)", comment: "VoiceOver name of a map level, e.g. Floor 4")
    }

    /// The level to show for something on `levels`: the current level when it
    /// is one of them, otherwise the lowest. No levels keeps the current one.
    static func level(showing levels: [Int], current: Int) -> Int {
        guard !levels.isEmpty, !levels.contains(current) else { return current }
        return levels.min() ?? current
    }

    /// The text beside a stair, escalator or elevator on `level`: the other
    /// levels it reaches ("to 4F", "to 2F/4F"), or nil when it reaches none.
    static func destinationText(on level: Int, levels: [Int]) -> String? {
        guard levels.contains(level) else { return nil }
        let others = levels.filter { $0 != level }.sorted()
        guard !others.isEmpty else { return nil }
        let names = others.map(name).joined(separator: "/")
        return String(
            localized: "to \(names)",
            comment: "Beside stairs, an escalator or an elevator on the map: the floors it leads to, e.g. to 4F"
        )
    }

    /// The property of a `vertical` feature that holds its text on `level`.
    static func destinationProperty(level: Int) -> String {
        "toLevel\(level)"
    }

    /// A copy of the base map in which every `vertical` feature carries its
    /// "to 4F" text for each level it is on (`destinationProperty`), so one
    /// symbol layer draws it and a level change only swaps the property.
    static func withVerticalDestinations(_ collection: [String: Any]) -> [String: Any] {
        var result = collection
        let features = (collection["features"] as? [Any]) ?? []
        result["features"] = features.map { item -> Any in
            guard var feature = item as? [String: Any],
                var properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "vertical",
                let levels = properties["levels"] as? [Int]
            else { return item }
            for level in levels {
                if let text = destinationText(on: level, levels: levels) {
                    properties[destinationProperty(level: level)] = text
                }
            }
            feature["properties"] = properties
            return feature
        }
        return result
    }

    /// The levels of each base map hall (`hall.w3` → `[4]`).
    static func hallLevels(in collection: [String: Any]) -> [String: [Int]] {
        var levels: [String: [Int]] = [:]
        for item in (collection["features"] as? [Any]) ?? [] {
            guard let properties = (item as? [String: Any])?["properties"] as? [String: Any],
                properties["class"] as? String == "hall",
                let id = properties["id"] as? String,
                let hallLevels = properties["levels"] as? [Int]
            else { continue }
            levels[id] = hallLevels
        }
        return levels
    }

    /// The bundled base map's hall levels, read once.
    static let bundledHallLevels: [String: [Int]] = (try? VenueBaseMap.load()).map(hallLevels(in:)) ?? [:]
}

/// Which level shows a catalog table on the vector map: the levels of the
/// base map hall that the Comiket's registration places it in.
struct VenueLevelResolver: Sendable {
    let registration: TableRegistration?
    let hallLevels: [String: [Int]]

    /// The resolver for the map as `VectorBaseMapSwitch` sets it for this
    /// Comiket, or nil on the raster map, which has no levels.
    static func current(eventNumber: Int) -> VenueLevelResolver? {
        guard VectorBaseMapSwitch.isEnabled(forComiket: eventNumber) else { return nil }
        return VenueLevelResolver(
            registration: .bundled(comiketNo: eventNumber),
            hallLevels: VenueLevels.bundledHallLevels
        )
    }

    /// The levels of the table's hall, or nil when the registration does not
    /// place the table or the base map has no levels for its hall.
    func levels(of table: CatalogMapTable, mapID: Int) -> [Int]? {
        guard let hall = registration?.hall(for: table, mapID: mapID) else { return nil }
        return hallLevels[hall.baseMapHallID]
    }

    /// The level that shows the table, starting from `current`.
    func level(showing table: CatalogMapTable, mapID: Int, current: Int) -> Int {
        guard let levels = levels(of: table, mapID: mapID) else { return current }
        return VenueLevels.level(showing: levels, current: current)
    }
}
