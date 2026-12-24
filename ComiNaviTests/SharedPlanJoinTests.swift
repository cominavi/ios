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
            XCTAssertEqual(store.unreportedJoinRefusals, [], "The sheet that waited reports the refusal")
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
        XCTAssertEqual(store.unreportedJoinRefusals, [])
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
        XCTAssertEqual(store.unreportedJoinRefusals, [.planFull])
        XCTAssertEqual(store.takeUnreportedJoinRefusals(), [.planFull])
        XCTAssertEqual(store.unreportedJoinRefusals, [], "A refusal is reported once")
    }

    /// Two requests waited and no sheet is open. Each refusal is kept.
    func testEveryRefusalThatNoSheetWaitedForIsKept() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero, joinAnswer: .offline)
        let store = makeStore(server)
        await store.refresh()
        for _ in 1...2 {
            let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)
            XCTAssertEqual(outcome, .waiting)
        }
        XCTAssertEqual(store.pendingRESTWrites.count, 2)

        await server.setJoinAnswer(.removed)
        await store.networkBecameReachable()

        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
        XCTAssertEqual(store.unreportedJoinRefusals, [.removed, .removed])
    }

    /// The person taps the link again while an earlier request still waits.
    /// Both are refused in one go, and the sheet says why: the tab does not
    /// say it a second time.
    func testARefusalIsNotReportedTwiceWhileASheetWaits() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero, joinAnswer: .offline)
        let store = makeStore(server)
        await store.refresh()
        let first = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(first, .waiting)

        await server.setJoinAnswer(.full)
        let second = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(second, .refused(.planFull))
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
        XCTAssertEqual(store.unreportedJoinRefusals, [])
    }

    func testSigningOutForgetsTheRefusalsOfTheAccount() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero, joinAnswer: .offline)
        let store = makeStore(server)
        await store.refresh()
        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(outcome, .waiting)
        await server.setJoinAnswer(.full)
        await store.networkBecameReachable()
        XCTAssertEqual(store.unreportedJoinRefusals, [.planFull])

        await store.clearUserData()

        XCTAssertEqual(store.unreportedJoinRefusals, [])
    }

    /// The owner removed the person and added them back. This device still
    /// has its copy of the plan, and the plan is not in its list. Join has
    /// to bring the plan back into the list, not only answer "joined".
    func testJoinBringsBackAPlanThisDeviceStillHasACopyOf() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        let first = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(first, .joined(planID: planD))

        await server.setLeftPlanIDs([planD])
        await store.refresh()
        XCTAssertFalse(store.plans.contains { $0.id == self.planD })

        await server.setLeftPlanIDs([])
        let second = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(second, .joined(planID: planD))
        try await waitUntil("the plan to come back to the list") {
            store.plans.contains { $0.id == self.planD }
        }
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
    }

    /// The same, for a Join that waited for the network: no sheet is there
    /// to ask for the plan list when the service says yes.
    func testAJoinThatWaitedBringsBackAPlanThisDeviceStillHasACopyOf() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = makeStore(server)
        await store.refresh()
        let first = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(first, .joined(planID: planD))
        await server.setLeftPlanIDs([planD])
        await store.refresh()
        XCTAssertFalse(store.plans.contains { $0.id == self.planD })

        await server.setLeftPlanIDs([])
        await server.setJoinAnswer(.offline)
        let second = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        XCTAssertEqual(second, .waiting)
        await server.setJoinAnswer(.accepts)
        await store.networkBecameReachable()

        try await waitUntil("the plan to come back to the list") {
            store.plans.contains { $0.id == self.planD }
        }
        XCTAssertTrue(store.pendingRESTWrites.isEmpty)
        XCTAssertEqual(store.unreportedJoinRefusals, [])
    }

    /// The service says yes and the connection drops before the plan list
    /// arrives. Nothing is left in the outbox to ask again.
    func testAPlanListThatFailsAfterJoinIsFetchedAgain() async throws {
        let server = ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero)
        let store = makeStore(server, planListRetryDelay: .milliseconds(1))
        await store.refresh()
        _ = try await store.joinPlan(token: ScenarioSeed.inviteToken)
        await server.setLeftPlanIDs([planD])
        await store.refresh()
        XCTAssertFalse(store.plans.contains { $0.id == self.planD })

        await server.setLeftPlanIDs([])
        await server.failNextPlanListFetches(3)
        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(outcome, .joined(planID: planD))
        try await waitUntil("the plan to come back to the list") {
            store.plans.contains { $0.id == self.planD }
        }
    }

    /// Two links: the first waited for the network and is refused in the
    /// drain that a sheet waits for with the second. The sheet says nothing
    /// about the first, so its refusal is kept for the tab.
    func testARefusalOfAnotherLinkIsKeptWhileASheetWaits() async throws {
        let store = makeStore(
            ScenarioSharedPlanServer(scenario: .invite, restLatency: .zero),
            automaticallySchedulesOutboxDrain: false
        )
        await store.refresh()
        try await store.acceptInvitation(token: "scnStopped1A")
        XCTAssertEqual(store.pendingRESTWrites.count, 1)

        let outcome = try await store.joinPlan(token: ScenarioSeed.inviteToken)

        XCTAssertEqual(outcome, .joined(planID: planD))
        XCTAssertEqual(store.takeUnreportedJoinRefusals(), [.linkUnavailable])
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
        persistence: any SharedPlanPersisting = InMemorySharedPlanPersistence(),
        planListRetryDelay: Duration = .seconds(2),
        automaticallySchedulesOutboxDrain: Bool = true
    ) -> SharedPlanStore {
        SharedPlanStore(
            persistence: persistence,
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            automaticallySchedulesOutboxDrain: automaticallySchedulesOutboxDrain,
            planListRetryDelay: planListRetryDelay,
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
