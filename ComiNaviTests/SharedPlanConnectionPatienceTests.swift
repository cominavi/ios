#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// A first attempt on a connection that does not answer can take as long as
/// the request timeout. The board of a plan that has never connected does
/// not wait that long (design §5.2.7).
@MainActor
final class SharedPlanConnectionPatienceTests: XCTestCase {
    func testTheBoardStopsWaitingForAFirstAttemptThatDoesNotAnswer() async throws {
        let planD = ScenarioSeed.planD.id
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let connector = HeldFailingConnector()
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: connector,
            actorUserID: { ScenarioCast.mika.userID }
        )
        await store.refresh()
        _ = try await store.acceptInvitation(token: ScenarioSeed.inviteToken)
        await store.drainRESTOutbox()
        await store.startSync(planID: planD)

        func model(patience: Duration) -> SharedPlanPlanModel {
            SharedPlanPlanModel(
                store: store,
                planID: planD,
                me: ScenarioCast.mika.userID,
                directory: SharedPlanCatalogDirectory(),
                catalogSource: { nil },
                connectionPatience: patience
            )
        }
        let patient = model(patience: .seconds(3_600))
        let impatient = model(patience: .milliseconds(10))
        await patient.load()

        let deadline = ContinuousClock.now + .seconds(30)
        while impatient.board == nil || !impatient.isOffline, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        while await connector.attempts == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let attempts = await connector.attempts
        XCTAssertEqual(attempts, 1, "The first attempt is still under way")
        XCTAssertNotNil(impatient.board, "The board shows once the wait is over")
        XCTAssertTrue(impatient.isOffline)
        XCTAssertNil(patient.board, "A model that still waits shows no board")
        XCTAssertFalse(patient.isOffline)

        await store.stopSync(planID: planD)
        await connector.failAttempt()
    }
}
#endif
