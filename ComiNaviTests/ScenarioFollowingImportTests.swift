#if DEBUG
@testable import ComiNavi
import GRDB
import XCTest

final class ScenarioFollowingImportTests: XCTestCase {
    /// The team scenario opens Find Circles from X on a stored result. It
    /// must be the result a search of the demo catalog stores, or the page
    /// shows what no search could produce, such as one space of a circle
    /// that has two.
    func testStoredResultIsWhatASearchOfTheDemoCatalogStores() async throws {
        let mainURL = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        var configuration = Configuration()
        configuration.readonly = true
        let database = try DatabaseQueue(path: mainURL.path, configuration: configuration)
        let (circles, extensions) = try await database.read { database in
            (
                try CirclemsDataSchema.ComiketCircleWC.fetchAll(database),
                try CirclemsDataSchema.ComiketCircleExtend.fetchAll(database)
            )
        }

        let searched = FollowingCircleMatcher.match(
            accounts: ScenarioFollowingImportService.accounts,
            circles: circles,
            extensions: extensions
        )
        let stored = ScenarioFollowingImportService.storedResult(
            eventNumber: 104,
            importedAt: Date(timeIntervalSince1970: 1_796_000_000)
        )

        XCTAssertEqual(
            Set(stored.sources.map { "\($0.publicCircleID):\($0.twitterUserID)" }),
            Set(searched.map { "\($0.publicCircleID):\($0.account.id)" })
        )
        let resolved = FollowingCircleMatcher.resolveImportedCircles(
            sources: stored.sources,
            circles: circles,
            extensions: extensions
        )
        let twoSpaces = try XCTUnwrap(resolved.first {
            $0.publicCircleIDsByCatalogID.values.contains(ScenarioSeed.kakiNoTane)
        })
        XCTAssertTrue(twoSpaces.isCombinedAB)
        XCTAssertEqual(
            Set(twoSpaces.publicCircleIDsByCatalogID.values),
            [ScenarioSeed.kakiNoTane, ScenarioSeed.kakiNoTaneSpaceB]
        )
    }
}
#endif
