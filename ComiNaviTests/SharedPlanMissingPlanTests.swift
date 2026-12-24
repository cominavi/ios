#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// A request from outside the Shared Plans tab (a tapped push or Inbox row)
/// for a plan that is not in the plan list (design §4.2). The tab asks the
/// service once and tells the person when the plan cannot open; it used to
/// wait for good and show nothing.
@MainActor
final class SharedPlanMissingPlanTests: XCTestCase {
    private let planB = ScenarioSeed.planB.id

    func testAPlanTheServiceDoesNotListIsGone() async {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .team, restLatency: .zero))
        await store.refresh()
        XCTAssertFalse(store.plans.isEmpty)

        let result = await SharedPlanMissingPlan.lookUp(
            planID: "00000000-0000-4000-8000-00000000dead",
            in: store
        )

        XCTAssertEqual(result, .gone)
        XCTAssertEqual(
            result.message,
            String(localized: "You can no longer open this plan", table: "SharedPlans")
        )
    }

    /// The owner removed you: the Inbox still has the plan's rows, and the
    /// plan list does not have the plan.
    func testAPlanYouWereRemovedFromIsGoneWhileItsInboxRowsStay() async throws {
        let store = makeStore(ScenarioSharedPlanServer(
            scenario: .team,
            restLatency: .zero,
            leftPlanIDs: [planB]
        ))
        await store.refresh()
        try await store.refreshNotifications(limit: 50)
        XCTAssertTrue(store.notifications.contains { $0.planID == self.planB })
        XCTAssertFalse(store.plans.contains { $0.id == self.planB })

        let result = await SharedPlanMissingPlan.lookUp(planID: planB, in: store)

        XCTAssertEqual(result, .gone)
    }

    /// The list on the device is older than the request.
    func testAPlanTheDeviceHasNotFetchedYetIsFound() async {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .team, restLatency: .zero))
        await store.load()
        XCTAssertFalse(store.plans.contains { $0.id == self.planB })

        let result = await SharedPlanMissingPlan.lookUp(planID: planB, in: store)

        XCTAssertEqual(result, .found)
        XCTAssertNil(result.message)
        XCTAssertTrue(store.plans.contains { $0.id == self.planB })
    }

    func testWithoutTheServiceNothingIsKnownAboutThePlan() async {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .team, restLatency: .zero, isOffline: true))
        await store.load()

        let result = await SharedPlanMissingPlan.lookUp(planID: planB, in: store)

        XCTAssertEqual(result, .unknown)
        XCTAssertEqual(
            result.message,
            String(localized: "Couldn't load your plans", table: "SharedPlans")
        )
    }

    /// The tab syncs its selected plan. An Inbox row selects another one,
    /// and the first plan can still be on its way to this device then.
    func testLeavingAPlanDuringItsFirstDownloadShowsNoError() async throws {
        let persistence = InMemorySharedPlanPersistence()
        await makeStore(
            ScenarioSharedPlanServer(scenario: .team, restLatency: .zero),
            persistence: persistence
        ).refresh()
        let (requests, started) = AsyncStream<String>.makeStream()
        // Slower than any test, so the download ends only by the cancel.
        let slow = ScenarioSharedPlanServer(
            scenario: .team,
            restLatency: .seconds(3_600),
            requestStarted: { started.yield($0) }
        )
        let store = makeStore(slow, persistence: persistence)
        await store.load()
        XCTAssertTrue(store.plans.contains { $0.id == self.planB })

        let hold = Task { await store.holdSync(planID: planB) }
        for await request in requests where request.hasPrefix("fetchSyncBootstrap") { break }
        hold.cancel()
        await hold.value

        XCTAssertNil(store.issueMessage)
    }

    /// The test host runs in English, so the other languages are read from
    /// the app's compiled catalogs.
    func testBothToastsAreTranslated() throws {
        for language in ["ja", "ko", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path), language)
            for key in ["You can no longer open this plan", "Couldn't load your plans"] {
                let missing = "\u{1}"
                let value = bundle.localizedString(forKey: key, value: missing, table: "SharedPlans")
                XCTAssertNotEqual(value, missing, "\(language) has no text for: \(key)")
                XCTAssertNotEqual(value, key, "\(language) shows the English for: \(key)")
            }
        }
    }

    private func makeStore(
        _ server: ScenarioSharedPlanServer,
        persistence: InMemorySharedPlanPersistence = InMemorySharedPlanPersistence()
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: persistence,
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
    }
}
#endif
