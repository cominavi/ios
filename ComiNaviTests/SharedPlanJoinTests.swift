#if DEBUG
@testable import ComiNavi
import Foundation
import XCTest

/// Join (design §5.15): the tap on Join ends with the plan, with the reason
/// the plan refused you, or with a request that waits for the network. It
/// never ends with nothing.
@MainActor
final class SharedPlanJoinTests: XCTestCase {
    private let planD = ScenarioSeed.planD.id

    func testJoinAnswersWithThePlan() async throws {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero))
        await store.refresh()

        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(outcome, .joined(planID: planD))
        XCTAssertTrue(store.plans.contains { $0.id == planD })
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
    }

    func testJoinAnswersWithTheReasonAPlanRefusedIt() async throws {
        let expected: [(ScenarioJoinAnswer, SharedPlanJoinRefusal)] = [
            (.full, .planFull),
            (.removed, .removed),
            (.stopped, .linkUnavailable),
        ]
        for (answer, refusal) in expected {
            let store = makeStore(ScenarioSharedPlanServer(
                scenario: .invite,
                restLatency: .zero,
                joinAnswer: answer
            ))
            await store.refresh()

            let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)

            XCTAssertEqual(outcome, .refused(refusal), answer.rawValue)
            XCTAssertFalse(store.plans.contains { $0.id == planD }, answer.rawValue)
            XCTAssertTrue(store.pendingRESTWrites.isEmpty, "A refused request is not sent again")
            XCTAssertNil(store.unreportedJoinRefusal, "The sheet that waited reports the refusal")
        }
    }

    func testJoinWithNoConnectionWaitsAndJoinsWhenTheConnectionReturns() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero, joinAnswer: .offline)
        let store = makeStore(server)
        await store.refresh()

        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(outcome, .waiting)
        XCTAssertEqual(store.pendingRESTWrites.map(\.kind), [.acceptInvitation])

        await server.setJoinAnswer(.accepts)
        await store.networkBecameReachable()

        XCTAssertTrue(store.plans.contains { $0.id == self.planD })
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
        XCTAssertNil(store.unreportedJoinRefusal)
    }

    /// The sheet closed with "You join the plan when you're back online".
    /// A refusal that arrives later has to reach a screen some other way.
    func testARefusalAfterTheSheetStoppedWaitingIsKeptForTheTab() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero, joinAnswer: .offline)
        let store = makeStore(server)
        await store.refresh()
        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(outcome, .waiting)

        await server.setJoinAnswer(.full)
        await store.networkBecameReachable()

        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
        XCTAssertEqual(store.unreportedJoinRefusal, .planFull)
        XCTAssertEqual(store.takeUnreportedJoinRefusal(), .planFull)
        XCTAssertNil(store.unreportedJoinRefusal, "A refusal is reported once")
    }

    /// On a connection that does not answer, the sheet stops waiting and the
    /// request goes on: the plan arrives without another tap.
    func testJoinStopsWaitingForASlowConnectionButTheRequestGoesOn() async throws {
        let store = makeStore(ScenarioSharedPlanServer(scenario: .invite, restLatency: .seconds(1)))

        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken, patience: .zero)

        XCTAssertEqual(outcome, .waiting)
        try await waitUntil("the plan to arrive") {
            store.plans.contains { $0.id == self.planD }
        }
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
    }

    /// A link opened on a cold start meets a store that has not read its
    /// plans from the device yet. Its empty list is not an answer.
    func testMembershipIsReadFromTheDeviceBeforeItIsAnswered() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let persistence = InMemorySharedPlanPersistence()
        let first = makeStore(server, persistence: persistence)
        await first.refresh()
        let outcome = try await first.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(outcome, .joined(planID: planD))

        let relaunched = makeStore(server, persistence: persistence)
        XCTAssertFalse(relaunched.isLoaded)
        XCTAssertTrue(relaunched.plans.isEmpty)

        let isMember = await relaunched.isMember(ofPlan: planD)
        XCTAssertTrue(isMember)
        let isMemberOfAnother = await relaunched.isMember(ofPlan: UUID().uuidString.lowercased())
        XCTAssertFalse(isMemberOfAnother)
    }

    // MARK: The service's refusals

    func testServiceRefusalsHaveAReasonInThePersonsLanguage() {
        func server(_ code: String, _ status: Int) -> CominaviServiceError {
            .server(code: code, message: "English from the service", status: status)
        }
        XCTAssertEqual(SharedPlanJoinRefusal(server("member_limit", 409)), .planFull)
        XCTAssertEqual(SharedPlanJoinRefusal(server("plan_membership_revoked", 403)), .removed)
        XCTAssertEqual(SharedPlanJoinRefusal(server("invitation_unavailable", 404)), .linkUnavailable)
        XCTAssertEqual(SharedPlanJoinRefusal(server("gone", 410)), .linkUnavailable)
        XCTAssertEqual(SharedPlanJoinRefusal(SharedPlanError.invalidInvite), .linkUnavailable)
        XCTAssertEqual(SharedPlanJoinRefusal(SharedPlanError.removedMember), .removed)
        for refusal in [SharedPlanJoinRefusal.planFull, .removed, .linkUnavailable] {
            XCTAssertFalse(refusal.message.isEmpty)
            XCTAssertFalse(refusal.message.contains("English from the service"))
        }
        XCTAssertTrue(SharedPlanJoinRefusal.planFull.message.contains("\(SharedPlanInviteLink.memberLimit)"))
    }

    // MARK: Leaving the sheet

    func testNotNowAlwaysDropsTheLink() {
        for stage in [SharedPlanJoinDismissal.Stage.paste, .checking, .couldNotCheck, .ready, .unavailable] {
            for isSignedIn in [true, false] {
                XCTAssertTrue(
                    SharedPlanJoinDismissal.dropsInvitation(stage: stage, isSignedIn: isSignedIn, declined: true),
                    "\(stage) signedIn=\(isSignedIn)"
                )
            }
        }
    }

    /// The link is what offers Google sign-in to someone without Circle.ms,
    /// so a swipe to look at the sign-in screen must leave it in place.
    func testASwipeDownKeepsALinkThatCouldNotBeAnsweredYet() {
        func swipeDrops(_ stage: SharedPlanJoinDismissal.Stage, signedIn: Bool) -> Bool {
            SharedPlanJoinDismissal.dropsInvitation(stage: stage, isSignedIn: signedIn, declined: false)
        }
        XCTAssertFalse(swipeDrops(.ready, signedIn: false), "Signed out: Join was not on offer")
        for signedIn in [true, false] {
            XCTAssertFalse(swipeDrops(.checking, signedIn: signedIn))
            XCTAssertFalse(swipeDrops(.couldNotCheck, signedIn: signedIn))
            XCTAssertTrue(swipeDrops(.unavailable, signedIn: signedIn), "A dead link is not kept")
            XCTAssertTrue(swipeDrops(.paste, signedIn: signedIn))
        }
        XCTAssertTrue(swipeDrops(.ready, signedIn: true), "Signed in, the swipe is Not Now")
    }

    // MARK: Support

    private func makeStore(
        _ server: ScenarioSharedPlanServer,
        persistence: any SharedPlanPersisting = InMemorySharedPlanPersistence()
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: persistence,
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(30),
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out waiting for \(description)")
        throw CancellationError()
    }
}
#endif
