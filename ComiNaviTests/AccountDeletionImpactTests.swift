@testable import ComiNavi
import XCTest

final class AccountDeletionImpactTests: XCTestCase {
    private let me = "user-me"

    func testOnlyActivePlansIOwnWithOtherActiveMembersEnd() {
        let shared = plan("shared", ownership: .owned)
        let alone = plan("alone", ownership: .owned)
        let joined = plan("joined", ownership: .joined)
        let archived = plan("archived", ownership: .owned, lifecycle: .archived)
        let members = [
            "shared": [member(me), member("friend-1"), member("friend-2"), member("gone", removed: true)],
            "alone": [member(me), member("gone", removed: true)],
            "joined": [member(me), member("owner")],
            "archived": [member(me), member("friend-1")],
        ]

        let owned = AccountDeletionImpact.ownedPlans(
            plans: [shared, alone, joined, archived],
            membersByPlanID: members,
            userID: me
        )

        XCTAssertEqual(owned, [.init(id: "shared", name: "Plan shared", otherMemberCount: 2)])
    }

    func testAnOwnedPlanWhoseMembersCouldNotBeLoadedIsStillNamed() {
        let owned = AccountDeletionImpact.ownedPlans(
            plans: [plan("unknown", ownership: .owned), plan("joined", ownership: .joined)],
            membersByPlanID: [:],
            userID: me
        )
        XCTAssertEqual(owned, [.init(id: "unknown", name: "Plan unknown", otherMemberCount: nil)])
    }

    /// Nothing can be deleted while a plan that ends for friends could still
    /// be named; once the check has ended, or can't run, deleting is open.
    func testDeletionWaitsUntilThePlansAreChecked() {
        XCTAssertFalse(AccountDeletionImpact.PlanCheck.checking.allowsDeletion)
        XCTAssertTrue(AccountDeletionImpact.PlanCheck.checked([]).allowsDeletion)
        XCTAssertTrue(AccountDeletionImpact.PlanCheck.checked([
            .init(id: "shared", name: "Plan shared", otherMemberCount: 2),
        ]).allowsDeletion)
        XCTAssertTrue(AccountDeletionImpact.PlanCheck.unavailable.allowsDeletion)
    }

    /// A plan list that never arrived is unknown, not empty: with nothing
    /// cached, the sheet must not say that no plan ends for anyone else.
    @MainActor
    func testAPlanListThatCouldNotBeFetchedIsUnavailable() async {
        let offline = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            actorUserID: { "user-me" }
        )
        let check = await AccountDeletionImpact.check(store: offline, userID: "user-me")
        XCTAssertEqual(check, .unavailable)
        XCTAssertTrue(offline.plans.isEmpty)
    }

    #if DEBUG
    @MainActor
    func testTheCheckNamesTheOwnedPlanThatEndsForFriends() async {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = makeScenarioStore(server)

        let check = await AccountDeletionImpact.check(store: store, userID: ScenarioCast.mika.userID)

        XCTAssertEqual(check, .checked([.init(
            id: ScenarioSeed.planA.id,
            name: ScenarioSeed.planA.name,
            otherMemberCount: ScenarioSeed.planA.members.count - 1
        )]))
    }

    /// `-cominavi-scenario-plans offline`: the plan list never arrives, so
    /// the sheet can't name or rule out the plan that ends for five friends.
    @MainActor
    func testAnOfflineScenarioCannotCheckThePlans() async {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero, isOffline: true)
        let store = makeScenarioStore(server)

        let check = await AccountDeletionImpact.check(store: store, userID: ScenarioCast.mika.userID)

        XCTAssertEqual(check, .unavailable)
    }

    /// A refresh another screen started is waited for, and the check then
    /// fetches the list itself, rather than reading the still-empty cache.
    @MainActor
    func testTheCheckWaitsForARefreshAlreadyUnderWay() async {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .milliseconds(300))
        let store = makeScenarioStore(server)
        await store.load()
        let other = Task { @MainActor in await store.refresh() }
        while !store.isRefreshing { await Task.yield() }
        XCTAssertTrue(store.plans.isEmpty)

        let check = await AccountDeletionImpact.check(store: store, userID: ScenarioCast.mika.userID)

        guard case .checked(let plans) = check else {
            return XCTFail("Expected the checked plans, got \(check)")
        }
        XCTAssertEqual(plans.map(\.id), [ScenarioSeed.planA.id])
        await other.value
    }

    @MainActor
    private func makeScenarioStore(_ server: ScenarioSharedPlanServer) -> SharedPlanStore {
        SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
    }
    #endif

    private func plan(
        _ id: String,
        ownership: SharedPlanOwnership,
        lifecycle: SharedPlanLifecycle = .active
    ) -> SharedPlan {
        SharedPlan(
            id: id,
            name: "Plan \(id)",
            comiketNo: 108,
            ownership: ownership,
            role: ownership == .owned ? .owner : .editor,
            lifecycle: lifecycle,
            revision: 1,
            circleKeys: [],
            createdAt: Date(timeIntervalSince1970: 1_786_276_800),
            updatedAt: Date(timeIntervalSince1970: 1_786_276_800)
        )
    }

    private func member(_ userID: String, removed: Bool = false) -> SharedPlanMember {
        SharedPlanMember(
            userID: userID,
            displayName: userID,
            avatarURL: nil,
            role: .editor,
            membershipStatus: removed ? .removed : .active,
            joinedAt: Date(timeIntervalSince1970: 1_786_276_800),
            removedAt: removed ? Date(timeIntervalSince1970: 1_786_363_200) : nil
        )
    }
}
