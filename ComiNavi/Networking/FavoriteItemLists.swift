import Foundation
import Network

/// Stores the item lists of the open Comiket's favorites and active
/// Shared Plans ahead of the visit, so they show at a venue without a network.
///
/// A full pass runs at most once in `runInterval`. New plan circles can run
/// separately in between. Both require a network that is neither expensive
/// (mobile data) nor in Low Data Mode and ask for at most `runLimit` posts, one
/// after the other. A run without posts, or with a failure, does not count.
@MainActor
final class FavoriteItemLists {
    static let shared = FavoriteItemLists()

    static let runInterval: TimeInterval = 1_800
    static let runLimit = 100

    struct Batch: Equatable {
        let planCircleIDs: Set<Int>
        let includesFavorites: Bool
    }

    /// A successful incremental pass must not postpone the next full one.
    @MainActor
    struct Schedule {
        private var lastFullRun: Date?
        private var covered: Set<Int> = []

        func next(planCircleIDs: Set<Int>, now: Date) -> Batch? {
            if FavoriteItemLists.isDue(lastRun: lastFullRun, now: now) {
                return Batch(planCircleIDs: planCircleIDs, includesFavorites: true)
            }
            let added = planCircleIDs.subtracting(covered)
            return added.isEmpty ? nil : Batch(planCircleIDs: added, includesFavorites: false)
        }

        mutating func completed(_ batch: Batch, at date: Date) {
            if batch.includesFavorites {
                lastFullRun = date
                covered = batch.planCircleIDs
            } else {
                covered.formUnion(batch.planCircleIDs)
            }
        }
    }

    private var schedules: [Int: Schedule] = [:]
    private var run: Task<Void, Never>?

    func storeIfDue(dataSource: CirclemsDataSource, planCircleIDs: Set<Int>, now: Date = Date()) {
        #if DEBUG
        // A scenario sends no request (`AppScenario`).
        if AppScenario.current != nil { return }
        #endif
        let eventNumber = dataSource.comiket.number
        guard let batch = schedules[eventNumber, default: Schedule()].next(planCircleIDs: planCircleIDs, now: now) else { return }
        run?.cancel()
        run = Task(priority: .utility) {
            guard await Self.isOnUnmeteredNetwork(), !Task.isCancelled else { return }
            var bookmarks: [MapBookmark] = []
            if batch.includesFavorites {
                bookmarks = (try? await dataSource.userPlanStore.allBookmarks(eventNumber: eventNumber)) ?? []
            }
            let ids = await Self.publicCircleIDs(
                eventNumber: eventNumber, bookmarks: bookmarks, planCircleIDs: batch.planCircleIDs, catalog: dataSource.mapCatalog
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
            if isDone, !Task.isCancelled {
                schedules[eventNumber, default: Schedule()].completed(batch, at: now)
            }
        }
    }

    static func planCircleIDs(eventNumber: Int, planStore: SharedPlanStore) -> Set<Int> {
        var ids: Set<Int> = []
        for plan in planStore.activePlans(comiketNo: eventNumber) {
            for key in plan.circleKeys where key.comiketNo == eventNumber {
                ids.insert(key.wcID)
            }
        }
        return ids
    }

    static func publicCircleIDs(
        eventNumber: Int, bookmarks: [MapBookmark], planCircleIDs: Set<Int>, catalog: any MapCatalog
    ) async -> Set<Int> {
        var ids = planCircleIDs
        ids.formUnion(bookmarks.filter { $0.eventNumber == eventNumber && $0.isFavorite }.map(\.publicCircleID))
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
