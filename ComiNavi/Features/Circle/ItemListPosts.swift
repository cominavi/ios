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

extension CirclemsDataSource {
    /// Read the same local enrichment as Circle Detail. The prefetch lookup
    /// waits for the feed download, which would delay the offline rows here.
    func itemListPostIDs(for key: SharedPlanCircleKey) async -> [String] {
        guard readiness == .ready, loadedComiketNumber == key.comiketNo else { return [] }
        let pair = await mapCatalog.combinedBooths(publicCircleIDs: [key.wcID])
        var ids = pair.map(\.id)
        if ids.isEmpty, let circle = await getCircle(publicCircleID: key.wcID) {
            ids = [circle.id]
        }
        var posts: [CatalogShinagakiPost] = []
        for id in ids {
            let details = await getCircleDetails(circleID: id)
            posts += details.enrichment?.posts ?? []
        }
        var seen = Set<String>()
        return posts.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            .compactMap { seen.insert($0.id).inserted ? $0.id : nil }
    }
}
