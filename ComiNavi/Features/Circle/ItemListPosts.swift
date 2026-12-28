import Foundation

extension MapCatalog {
    /// An item list can be attached to either half of a combined booth.
    /// A shared table alone doesn't make the other circle's posts ours.
    func combinedBooths(publicCircleIDs: Set<Int>) async -> [CatalogMapCircle] {
        guard !publicCircleIDs.isEmpty,
              let locations = try? await bookmarkLocations(publicCircleIDs: Array(publicCircleIDs))
        else { return [] }
        let tables = Set(locations.map { CatalogMapDayTable(day: $0.day, tableID: $0.tableID) })
        guard let circles = try? await circles(forTables: tables) else { return [] }
        return circles.values.filter { CatalogCirclePairing.isCombinedAB($0) }.flatMap { $0 }
    }
}
