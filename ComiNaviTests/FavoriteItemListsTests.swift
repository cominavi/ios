@testable import ComiNavi
import GRDB
import XCTest

@MainActor
final class FavoriteItemListsTests: XCTestCase {
    func testNewPlanCirclesRunDuringCooldownWithoutPostponingFavorites() throws {
        var schedule = FavoriteItemLists.Schedule()
        let start = Date(timeIntervalSince1970: 1000)
        let first = try XCTUnwrap(schedule.next(planCircleIDs: [1], now: start))
        XCTAssertTrue(first.includesFavorites)
        schedule.completed(first, at: start)

        let edit = start.addingTimeInterval(60)
        XCTAssertNil(schedule.next(planCircleIDs: [1], now: edit))
        let added = try XCTUnwrap(schedule.next(planCircleIDs: [1, 2], now: edit))
        XCTAssertEqual(added.planCircleIDs, [2])
        XCTAssertFalse(added.includesFavorites)
        // A failed or offline attempt leaves the new circle eligible.
        XCTAssertEqual(schedule.next(planCircleIDs: [1, 2], now: edit), added)
        schedule.completed(added, at: edit)
        XCTAssertNil(schedule.next(planCircleIDs: [1, 2], now: edit))
        let due = start.addingTimeInterval(FavoriteItemLists.runInterval)
        let next = try XCTUnwrap(schedule.next(planCircleIDs: [1, 2], now: due))
        XCTAssertTrue(next.includesFavorites)
        XCTAssertEqual(next.planCircleIDs, [1, 2])
    }

    func testFavoritesAndActivePlansIncludeCombinedBoothsButNotOtherNeighbors() async throws {
        let url = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        var configuration = Configuration()
        configuration.readonly = true
        let database = try DatabaseQueue(path: url.path, configuration: configuration)
        let catalog = SQLiteMapCatalog(mainDatabase: database, imageDatabase: database)
        let persistence = InMemorySharedPlanPersistence()
        let store = SharedPlanStore(persistence: persistence, actorUserID: { "me" })

        func save(_ id: String, _ ids: [Int], event: Int = 104, archived: Bool = false) async throws {
            let plan = SharedPlan(
                id: id, name: id, comiketNo: event, ownership: id == "mine" ? .owned : .joined,
                role: id == "mine" ? .owner : .editor, lifecycle: archived ? .archived : .active,
                revision: 1, circleKeys: ids.compactMap { SharedPlanCircleKey(comiketNo: event, wcID: $0) },
                createdAt: Date(), updatedAt: Date()
            )
            try await persistence.savePlan(plan, write: nil)
        }
        try await save("mine", [ScenarioSeed.smycke])
        try await save("theirs", [ScenarioSeed.smycke, ScenarioSeed.kakiNoTaneSpaceB])
        try await save("old", [ScenarioSeed.kensouOgawa], archived: true)
        try await save("other", [ScenarioSeed.studioA], event: 108)
        await store.load()

        func bookmark(_ id: Int, _ color: BookmarkColor) -> MapBookmark {
            MapBookmark(
                eventNumber: 104, publicCircleID: id, catalogCircleID: 1, updateID: nil, day: 1, mapID: 1,
                tableID: .init(blockID: 1, spaceNumber: 1), subspace: 0, color: color,
                memo: "", modifiedAt: Date(), syncState: .synced
            )
        }
        let planIDs = FavoriteItemLists.planCircleIDs(eventNumber: 104, planStore: store)
        let ids = await FavoriteItemLists.publicCircleIDs(
            eventNumber: 104,
            bookmarks: [bookmark(ScenarioSeed.noukouchi, .red), bookmark(ScenarioSeed.gloomySunday, .memoOnly)],
            planCircleIDs: planIDs, catalog: catalog
        )
        XCTAssertEqual(ids, [
            ScenarioSeed.noukouchi, ScenarioSeed.smycke, ScenarioSeed.kakiNoTane, ScenarioSeed.kakiNoTaneSpaceB,
        ])
        let planOnly = await FavoriteItemLists.publicCircleIDs(
            eventNumber: 104, bookmarks: [], planCircleIDs: planIDs, catalog: catalog
        )
        XCTAssertEqual(planOnly, ids.subtracting([ScenarioSeed.noukouchi]))
    }
}
