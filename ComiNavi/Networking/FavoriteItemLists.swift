import Foundation
import Network

/// Stores the item lists of the open Comiket's favorites and active
/// Shared Plans ahead of the visit, so they show at a venue without a network.
///
/// Runs when a catalog opens and on a return to the app, at most once in
/// `runInterval`, and only on a network that is neither expensive (mobile
/// data) nor in Low Data Mode. A run asks for at most `runLimit` posts, one
/// after the other. A run without posts, or with a failure, does not count.
@MainActor
final class FavoriteItemLists {
    static let shared = FavoriteItemLists()

    static let runInterval: TimeInterval = 1_800
    static let runLimit = 100

    private var lastRuns: [Int: Date] = [:]
    private var run: Task<Void, Never>?

    func storeIfDue(dataSource: CirclemsDataSource, planStore: SharedPlanStore, now: Date = Date()) {
        #if DEBUG
        // A scenario sends no request (`AppScenario`).
        if AppScenario.current != nil { return }
        #endif
        let eventNumber = dataSource.comiket.number
        guard Self.isDue(lastRun: lastRuns[eventNumber], now: now) else { return }
        run?.cancel()
        run = Task(priority: .utility) {
            guard await Self.isOnUnmeteredNetwork(), !Task.isCancelled else { return }
            let bookmarks = (try? await dataSource.userPlanStore.allBookmarks(eventNumber: eventNumber)) ?? []
            let ids = await Self.publicCircleIDs(
                eventNumber: eventNumber, bookmarks: bookmarks, planStore: planStore, catalog: dataSource.mapCatalog
            )
            guard !ids.isEmpty, !Task.isCancelled else { return }
            let postIDs = await dataSource.itemListPostIDs(publicCircleIDs: Array(ids))
            guard !postIDs.isEmpty, !Task.isCancelled else { return }
            let isDone = await ShinagakiAnalysisStore.shared.storeAhead(
                eventNumber: eventNumber,
                // In no fixed order: more than `runLimit` posts without a
                // label would otherwise keep every run from the later ones.
                postIDs: Set(postIDs).shuffled(),
                limit: Self.runLimit
            )
            if isDone { lastRuns[eventNumber] = now }
        }
    }

    static func publicCircleIDs(
        eventNumber: Int, bookmarks: [MapBookmark], planStore: SharedPlanStore, catalog: any MapCatalog
    ) async -> Set<Int> {
        var ids = Set(bookmarks.filter { $0.eventNumber == eventNumber && $0.isFavorite }.map(\.publicCircleID))
        for plan in planStore.activePlans(comiketNo: eventNumber) {
            for key in plan.circleKeys where key.comiketNo == eventNumber {
                ids.insert(key.wcID)
            }
        }
        let paired = await catalog.combinedBooths(publicCircleIDs: ids)
        ids.formUnion(paired.compactMap(\.publicCircleID))
        return ids
    }

    /// A clock that was set back does not stop the runs.
    static func isDue(lastRun: Date?, now: Date) -> Bool {
        guard let lastRun else { return true }
        return !(0 ..< runInterval).contains(now.timeIntervalSince(lastRun))
    }

    /// The first path that the system reports.
    private static func isOnUnmeteredNetwork() async -> Bool {
        let paths = AsyncStream<Bool> { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.status == .satisfied && !path.isExpensive && !path.isConstrained)
                continuation.finish()
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "net.cominavi.item-lists.reachability"))
        }
        for await isUnmetered in paths { return isUnmetered }
        return false
    }
}
