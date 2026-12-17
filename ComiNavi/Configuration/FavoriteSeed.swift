#if DEBUG || COMINAVI_STAGING
import Foundation
import os

/// Adds many favourites to the demo catalog, so a Debug or Staging build can
/// show and measure a map full of them:
/// `-cominavi-demo-data -cominavi.seed.favorites 300` puts 300 favourites on
/// each day, spread evenly over the halls and over the nine colours. The demo
/// catalog never syncs bookmarks, so nothing reaches an account.
enum FavoriteSeed {
    static let countKey = "cominavi.seed.favorites"
    private static let log = Logger(subsystem: "llc.mikunet.cominavi", category: "FavoriteSeed")

    /// The number of favourites per day that the launch arguments ask for.
    static func requestedCount(_ defaults: UserDefaults = .standard) -> Int {
        ScenarioLaunch.usesDemoData ? max(0, defaults.integer(forKey: countKey)) : 0
    }

    @MainActor
    static func installIfRequested() {
        let count = requestedCount()
        guard count > 0 else { return }
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(300)
            while AppData.catalogLibrary.dataSource == nil, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let dataSource = AppData.catalogLibrary.dataSource else { return }
            do {
                try await dataSource.waitUntilReady()
                let updateIDs = pick(count, from: await dataSource.getCircles())
                let locations = try await dataSource.mapCatalog.bookmarkLocations(updateIDs: updateIDs)
                let colors = BookmarkColor.selectableColors
                let bookmarks = locations.enumerated().map { index, location in
                    MapBookmark(
                        eventNumber: dataSource.comiket.number,
                        publicCircleID: location.publicCircleID,
                        catalogCircleID: location.catalogCircleID,
                        updateID: location.updateID,
                        day: location.day,
                        mapID: location.mapID,
                        tableID: location.tableID,
                        subspace: location.subspace,
                        color: colors[index % colors.count],
                        memo: "",
                        modifiedAt: .distantPast,
                        syncState: .synced
                    )
                }
                try await dataSource.userPlanStore.upsert(bookmarks)
                log.info("Seeded \(bookmarks.count) favorites")
            } catch {
                log.error("Seeding favorites failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Every n-th circle of each day in space order, `count` per day.
    static func pick(_ count: Int, from circles: [CirclemsDataSchema.ComiketCircleWC]) -> [Int] {
        Dictionary(grouping: circles.filter { $0.updateId != nil }, by: { $0.day ?? 0 })
            .sorted { $0.key < $1.key }
            .flatMap { _, circles -> [Int] in
                let ordered = circles.sorted {
                    ($0.blockId ?? 0, $0.spaceNo ?? 0, $0.spaceNoSub ?? 0)
                        < ($1.blockId ?? 0, $1.spaceNo ?? 0, $1.spaceNoSub ?? 0)
                }
                let stride = max(1, ordered.count / max(count, 1))
                return Swift.stride(from: 0, to: ordered.count, by: stride).prefix(count).compactMap { ordered[$0].updateId }
            }
    }
}
#endif
