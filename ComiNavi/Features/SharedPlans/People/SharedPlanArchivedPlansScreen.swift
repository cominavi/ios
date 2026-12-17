import SwiftUI

/// Archived plans, opened read-only (design §5.11), and copies of changes
/// that could not be sent before a plan went away (§5.19).
struct SharedPlanArchivedPlansScreen: View {
    let store: SharedPlanStore

    private var archived: [SharedPlan] {
        store.plans
            .filter { $0.lifecycle == .archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        List {
            if archived.isEmpty, store.recoveryDocuments.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No archived plans", tableName: "SharedPlans", comment: "Archived Plans with nothing in it")
                    } icon: {
                        Image(systemName: "archivebox")
                    }
                }
                .listRowBackground(Color.clear)
            }
            if !archived.isEmpty {
                Section {
                    ForEach(archived) { plan in
                        NavigationLink(value: SharedPlansRoute.plan(plan.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: plan.name)
                                Text(verbatim: "C\(plan.comiketNo)" + SharedPlanText.separator
                                    + String(localized: "Archived \(plan.updatedAt.formatted(.dateTime.month(.abbreviated).day()))", table: "SharedPlans", comment: "When a plan was archived; the argument is a date"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !store.recoveryDocuments.isEmpty {
                Section {
                    ForEach(store.recoveryDocuments) { recovery in
                        let name = store.plans.first { $0.id == recovery.planID }?.name
                        ShareLink(item: recovery.exportText) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Save a Copy", tableName: "SharedPlans", comment: "Button: save unsent changes as text")
                                    Text(verbatim: name ?? String(localized: "A plan you can no longer open", table: "SharedPlans", comment: "An unsent copy whose plan is gone"))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                } header: {
                    Text("Changes Not Shared", tableName: "SharedPlans", comment: "Archived Plans section: copies of changes that were not sent")
                } footer: {
                    Text("These changes couldn't be sent. Save a copy to keep them.", tableName: "SharedPlans", comment: "Footer of unsent changes in Archived Plans")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Archived Plans", tableName: "SharedPlans", comment: "Title menu item and screen title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
