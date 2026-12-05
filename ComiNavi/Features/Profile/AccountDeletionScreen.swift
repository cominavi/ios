import SwiftUI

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

/// Delete Account: one sheet that says what goes and what stays, and one
/// alert to confirm. The deletion request and the local cleanup follow
/// AGENTS: the request is durable before it is sent, and caches are cleared
/// only after the service accepted it.
struct AccountDeletionScreen: View {
    let profileStore: CominaviProfileStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @State private var isConfirming = false
    @State private var isDeleting = false
    @State private var issue: String?
    @State private var ownedPlans: [AccountDeletionImpact.OwnedPlan] = []
    /// Until the plans are checked, the section that may warn about them
    /// holds its place and Delete Account waits, so nobody confirms before
    /// the warning could appear.
    @State private var isCheckingPlans = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Your ComiNavi account and profile", tableName: "Profile")
                    Text("Your favorites saved to ComiNavi", tableName: "Profile")
                    Text("Plans you own, archived ones included", tableName: "Profile")
                    Text("Your place in plans you joined", tableName: "Profile")
                    Text("Your Find Circles from X results", tableName: "Profile")
                } header: {
                    Text("What's deleted", tableName: "Profile")
                }

                if isCheckingPlans {
                    Section {
                        HStack(spacing: Spacing.small) {
                            ProgressView()
                            Text("Checking your plans…", tableName: "Profile")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } header: {
                        Text("Plans you own", tableName: "Profile")
                    }
                } else if !ownedPlans.isEmpty {
                    Section {
                        ForEach(ownedPlans) { plan in
                            if let count = plan.otherMemberCount {
                                Text("\(plan.name) · \(count) other people", tableName: "Profile")
                            } else {
                                Text("\(plan.name) · Members couldn't be loaded", tableName: "Profile")
                            }
                        }
                    } header: {
                        Text("Plans you own", tableName: "Profile")
                    } footer: {
                        Text(
                            "These plans are deleted for everyone. To keep one going, make someone else the owner first.",
                            tableName: "Profile"
                        )
                    }
                }

                Section {
                    Text("Your Circle.ms account and its favorites", tableName: "Profile")
                } header: {
                    Text("Not affected", tableName: "Profile")
                }

                Section {
                    Button(role: .destructive) {
                        isConfirming = true
                    } label: {
                        HStack(spacing: Spacing.small) {
                            if isDeleting {
                                ProgressView()
                                Text("Deleting…", tableName: "Profile")
                            } else {
                                Text("Delete Account", tableName: "Profile")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isDeleting || isCheckingPlans)
                    .accessibilityIdentifier("profile-delete-account-confirm")
                } footer: {
                    if let issue {
                        HStack(spacing: Spacing.xSmall) {
                            Text(issue)
                                .foregroundStyle(.red)
                            Button {
                                delete()
                            } label: {
                                Text("Try Again", tableName: "Profile")
                                    .fontWeight(.semibold)
                            }
                            .buttonStyle(.borderless)
                            .font(.footnote)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .readableFormWidth(ReadableWidth.form)
            .navigationTitle(Text("Delete Account", tableName: "Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Cancel", tableName: "Profile")
                    }
                    .disabled(isDeleting)
                }
            }
            .alert(
                Text("Delete your ComiNavi account?", tableName: "Profile"),
                isPresented: $isConfirming
            ) {
                Button(role: .destructive) {
                    delete()
                } label: {
                    Text("Delete", tableName: "Profile")
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", tableName: "Profile")
                }
            } message: {
                Text("This can't be undone.", tableName: "Profile")
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isDeleting)
        .task { await loadOwnedPlans() }
    }

    private func loadOwnedPlans() async {
        defer { isCheckingPlans = false }
        guard let userID = profileStore.profile?.id, profileStore.isIdentityVerified else { return }
        let store = AppData.sharedPlanStore(for: userID)
        // The cached list stays when the refresh fails; plans whose members
        // can't be loaded are still named. The member lists load side by
        // side, so the wait is one request, not one per plan.
        await store.refresh()
        let ownedPlanIDs = store.plans.filter(\.isOwnedActive).map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for planID in ownedPlanIDs {
                group.addTask { await Self.refreshMembers(of: planID, in: store) }
            }
        }
        ownedPlans = AccountDeletionImpact.ownedPlans(
            plans: store.plans,
            membersByPlanID: store.membersByPlanID,
            userID: userID
        )
    }

    /// A plan whose members fail to load keeps its cached list, or none,
    /// and `AccountDeletionImpact` names it either way.
    @MainActor
    private static func refreshMembers(of planID: String, in store: SharedPlanStore) async {
        try? await store.refreshMembers(planID: planID)
    }

    private func delete() {
        guard !isDeleting else { return }
        isDeleting = true
        issue = nil
        Task {
            do {
                try await ProfileSessionActions.deleteAccount()
                isDeleting = false
                dismiss()
            } catch {
                issue = ProfileFailure.message(for: error, after: .deleteAccount)
                isDeleting = false
                hapticFeedback?.play(.error)
            }
        }
    }
}
