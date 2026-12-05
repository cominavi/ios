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
        /// The plan list couldn't be read from the server: a session whose
        /// identity isn't verified, or a fetch that failed. A cached list
        /// may be empty or out of date, so the sheet says what happens to
        /// owned plans in general instead of claiming that none end.
        case unavailable

        var allowsDeletion: Bool { self != .checking }
    }

    /// Checks the plans for Delete Account: the plan list from the server,
    /// then the owned plans' members side by side, so the wait is about one
    /// request. Only member lists fetched now count; a plan whose members
    /// failed to load is named rather than judged from a cached list that
    /// may predate the friends who joined.
    @MainActor
    static func check(store: SharedPlanStore, userID: String) async -> PlanCheck {
        guard await store.refreshPlansForDecision() else { return .unavailable }
        let ownedPlanIDs = store.plans.filter(\.isOwnedActive).map(\.id)
        var loadedPlanIDs: Set<String> = []
        await withTaskGroup(of: String?.self) { group in
            for planID in ownedPlanIDs {
                group.addTask { await refreshMembers(of: planID, in: store) }
            }
            for await planID in group {
                if let planID { loadedPlanIDs.insert(planID) }
            }
        }
        return .checked(ownedPlans(
            plans: store.plans,
            membersByPlanID: store.membersByPlanID.filter { loadedPlanIDs.contains($0.key) },
            userID: userID
        ))
    }

    /// The plan's ID when its members arrived, nil when they failed to load.
    @MainActor
    private static func refreshMembers(of planID: String, in store: SharedPlanStore) async -> String? {
        do {
            try await store.refreshMembers(planID: planID)
            return planID
        } catch {
            return nil
        }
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
