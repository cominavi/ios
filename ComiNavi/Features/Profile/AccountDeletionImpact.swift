import Foundation

/// The plans that end for other people when their owner deletes the
/// account. The service deletes every plan its owner owns, so an active
/// plan is named when it has other active members or when its members could
/// not be loaded: a list that failed to load never reads as "nobody else".
enum AccountDeletionImpact {
    struct OwnedPlan: Identifiable, Equatable {
        let id: String
        let name: String
        /// The other active members; nil when they couldn't be loaded.
        let otherMemberCount: Int?
    }

    /// What Delete Account knows about the plans that end for others.
    enum PlanCheck: Equatable {
        /// The plan list and the owned plans' members are loading. Nothing
        /// can be deleted yet, so nobody decides before a plan that ends for
        /// five friends could be named.
        case checking
        /// The check ended; empty when no plan ends for anyone else.
        case checked([OwnedPlan])
        /// The plans couldn't be read at all, as for a session whose
        /// identity isn't verified. The sheet says what happens to owned
        /// plans in general instead of claiming that none end.
        case unavailable

        var allowsDeletion: Bool { self != .checking }
    }

    static func ownedPlans(
        plans: [SharedPlan],
        membersByPlanID: [String: [SharedPlanMember]],
        userID: String
    ) -> [OwnedPlan] {
        plans.compactMap { plan in
            guard plan.isOwnedActive else { return nil }
            guard let members = membersByPlanID[plan.id] else {
                return OwnedPlan(id: plan.id, name: plan.name, otherMemberCount: nil)
            }
            let others = members.filter {
                $0.userID != userID && $0.removedAt == nil && $0.membershipStatus == .active
            }
            guard !others.isEmpty else { return nil }
            return OwnedPlan(id: plan.id, name: plan.name, otherMemberCount: others.count)
        }
    }
}
