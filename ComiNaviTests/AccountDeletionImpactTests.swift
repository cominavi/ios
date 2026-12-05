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
