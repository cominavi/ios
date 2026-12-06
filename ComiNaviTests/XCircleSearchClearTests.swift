#if DEBUG
@testable import ComiNavi
import XCTest

/// Clear Results takes effect at once and offers Undo until the page
/// closes, instead of asking first.
@MainActor
final class XCircleSearchClearTests: XCTestCase {
    private var dataSource: CirclemsDataSource!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        let mainURL = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        let configuration = try await DemoCatalogSource(
            resourceDirectory: mainURL.deletingLastPathComponent()
        ).configuration(for: DemoCatalogSource.c104)
        dataSource = CirclemsDataSource(configuration: configuration)
        try await dataSource.waitUntilReady()
        let seed = ScenarioFollowingImportService.storedResult(
            eventNumber: dataSource.comiket.number,
            importedAt: Date().addingTimeInterval(-26 * 60 * 60)
        )
        try await dataSource.userPlanStore.mergeFollowingImport(state: seed.state, sources: seed.sources)
        suiteName = "XCircleSearchClearTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        dataSource = nil
    }

    func testUndoBringsTheClearedResultsBack() async throws {
        let search = XCircleSearch(dataSource: dataSource, defaults: defaults)
        await search.load()
        XCTAssertEqual(search.phase, .review)
        let matchIDs = search.matches.map(\.id)
        XCTAssertFalse(matchIDs.isEmpty)

        await search.clearResults()
        XCTAssertEqual(search.phase, .start)
        XCTAssertTrue(search.matches.isEmpty)
        XCTAssertEqual(search.clearedUserName, ScenarioSeed.xUserName)

        await search.undoClear()
        XCTAssertNil(search.clearedUserName)
        XCTAssertEqual(search.phase, .review)
        XCTAssertEqual(search.matches.map(\.id), matchIDs)
        XCTAssertEqual(search.userName, ScenarioSeed.xUserName)

        // The results are stored again, not only shown.
        let reopened = XCircleSearch(dataSource: dataSource, defaults: defaults)
        await reopened.load()
        XCTAssertEqual(reopened.matches.map(\.id), matchIDs)
    }

    func testUndoLastsUntilThePageCloses() async throws {
        let search = XCircleSearch(dataSource: dataSource, defaults: defaults)
        await search.load()
        await search.clearResults()
        XCTAssertNotNil(search.clearedUserName)

        search.leavePage()
        XCTAssertNil(search.clearedUserName)
        await search.undoClear()
        XCTAssertEqual(search.phase, .start)
        let stored = try await dataSource.userPlanStore.followingImportState(eventNumber: search.eventNumber)
        XCTAssertNil(stored)
    }
}
#endif
