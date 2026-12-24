#if DEBUG
@testable import ComiNavi
import Observation
import XCTest

/// A plan's model lives as long as the app; the catalog does not. Shared
/// Plans can be the first tab on screen, before any catalog exists, and the
/// Comiket can change while the board is open. The board follows the catalog
/// the app has now.
@MainActor
final class SharedPlanLiveCatalogTests: XCTestCase {
    private let planD = ScenarioSeed.planD.id
    private let circle = ScenarioSeed.yamadaIchizoku

    func testAPlanOpenedBeforeTheCatalogGetsItsCirclesWhenTheCatalogOpens() async throws {
        let app = CatalogHolder()
        let model = try await openPlan(app)

        XCTAssertEqual(model.otherComiket, ScenarioSeed.comiketNo, "No catalog is open yet")
        XCTAssertFalse(model.isCatalogOpen)
        let searchBefore = await model.circleSearch()
        XCTAssertNil(searchBefore)

        let catalog = try await demoCatalog()
        app.dataSource = catalog

        XCTAssertTrue(model.isCatalogOpen)
        try await waitUntil("the plan's circles") { model.catalog(self.circle) != nil }
        let expected = await catalog.getCircle(publicCircleID: circle)?.circleName
        XCTAssertEqual(model.circleName(circle), SharedPlanItemKey.displayName(try XCTUnwrap(expected)))
        XCTAssertNil(model.otherComiket, "The notice that asks for the catalog goes")
        XCTAssertTrue(model.hasCirclePage(circle))
        let search = await model.circleSearch()
        XCTAssertFalse(try XCTUnwrap(search).results(for: model.circleName(circle)).isEmpty, "Add Circles finds circles")
    }

    func testAPlanFollowsASwitchToAnotherComiketAndBack() async throws {
        let app = CatalogHolder()
        app.dataSource = try await demoCatalog()
        let model = try await openPlan(app)
        try await waitUntil("the plan's circles") { model.hasCirclePage(self.circle) }

        // The person opens another Comiket. Its circles must not reach a
        // plan for this one: Add Circles would store them under this number.
        let other = try await demoCatalog()
        other.comiket.number = ScenarioSeed.comiketNo + 1
        app.dataSource = other

        XCTAssertFalse(model.isCatalogOpen)
        XCTAssertFalse(model.hasCirclePage(circle))
        let searchInOther = await model.circleSearch()
        XCTAssertNil(searchInOther)
        let favoritesInOther = await model.favoriteWCIDs()
        XCTAssertEqual(favoritesInOther, [])
        XCTAssertFalse(model.circleName(circle).isEmpty)

        // Back to the plan's Comiket, which is a new catalog instance.
        let again = try await demoCatalog()
        app.dataSource = again

        try await waitUntil("the circles from the new catalog") {
            await model.circlePage(self.circle)?.dataSource === again
        }
        XCTAssertNil(model.otherComiket)
        let search = await model.circleSearch()
        XCTAssertNotNil(search)
    }

    // MARK: Support

    /// The model the tab uses, from the cache the tab uses.
    private func openPlan(_ app: CatalogHolder) async throws -> SharedPlanPlanModel {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        await store.refresh()
        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        await store.drainRESTOutbox()
        let cache = SharedPlanModelCache(catalogSource: { app.dataSource })
        let model = cache.model(planID: planD, store: store, me: ScenarioCast.mika.userID)
        await model.load()
        XCTAssertFalse(try XCTUnwrap(store.boardSources[planD]).circles.isEmpty)
        XCTAssertTrue(cache.model(planID: planD, store: store, me: ScenarioCast.mika.userID) === model)
        return model
    }

    private func demoCatalog() async throws -> CirclemsDataSource {
        let mainURL = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        let configuration = try await DemoCatalogSource(
            resourceDirectory: mainURL.deletingLastPathComponent()
        ).configuration(for: DemoCatalogSource.c104)
        let dataSource = CirclemsDataSource(configuration: configuration)
        try await dataSource.waitUntilReady()
        return dataSource
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(30),
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(description)")
        throw CancellationError()
    }
}

/// Stands in for the app's catalog library.
@MainActor
@Observable
private final class CatalogHolder {
    var dataSource: CirclemsDataSource?
}
#endif
