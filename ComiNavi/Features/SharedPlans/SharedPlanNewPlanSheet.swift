import SwiftUI

/// New Plan (design §5.16): a name for a plan of the open catalog's
/// Comiket. The plan opens once the server has made it.
struct SharedPlanNewPlanSheet: View {
    /// What follows creating the plan, which the footer names.
    enum NextStep {
        case invite
        /// Add to Plan on a circle page with no plan for its Comiket (§5.10).
        case addItem
    }

    let store: SharedPlanStore
    let comiketNo: Int
    let catalogDataSource: CirclemsDataSource?
    var nextStep: NextStep = .invite
    let onCreated: (String) -> Void

    @State private var name = ""
    @State private var isCreating = false
    @State private var issue: String?
    @State private var isOnline = true
    @FocusState private var isNameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAtLimit: Bool {
        !store.createAvailability(comiketNo: comiketNo).canCreate
    }

    private var canCreate: Bool {
        !trimmedName.isEmpty && !isCreating && isOnline && !isAtLimit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // A label beside the field, so the example name does
                    // not read as a name already filled in.
                    LabeledContent {
                        TextField(
                            String(localized: "Plan name", table: "SharedPlans", comment: "New Plan: the name field's label"),
                            text: $name,
                            prompt: Text("Summer run", tableName: "SharedPlans", comment: "New Plan: an example plan name")
                        )
                        .multilineTextAlignment(.trailing)
                        .focused($isNameFocused)
                        .submitLabel(.done)
                        .onSubmit { if canCreate { create() } }
                        .accessibilityIdentifier("shared-plan-new-plan-name")
                    } label: {
                        Text("Plan name", tableName: "SharedPlans", comment: "New Plan: the name field's label")
                    }
                    LabeledContent {
                        Text(verbatim: comiketLine)
                    } label: {
                        Text("Comiket", tableName: "SharedPlans", comment: "New Plan: the event the plan is for")
                    }
                } footer: {
                    footer
                }
            }
            .navigationTitle(Text("New Plan", tableName: "SharedPlans", comment: "Sheet title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26, *) {
                        Button(role: .close) { dismiss() }
                    } else {
                        Button(role: .cancel) {
                            dismiss()
                        } label: {
                            Text("Cancel", tableName: "SharedPlans", comment: "Button")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    createButton
                        .disabled(!canCreate)
                        .accessibilityIdentifier("shared-plan-new-plan-create")
                }
            }
            .interactiveDismissDisabled(isCreating)
        }
        .presentationDetents([.large])
        .onAppear { isNameFocused = true }
        .task {
            for await isReachable in SharedPlanNetworkReachability.updates() {
                isOnline = isReachable
            }
        }
    }

    private var createButton: some View {
        Button(action: create) {
            Text("Create", tableName: "SharedPlans", comment: "New Plan: the button that makes the plan")
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let issue {
            Text(verbatim: issue)
                .foregroundStyle(.red)
        } else if isAtLimit {
            Text("You have \(SharedPlanCreateAvailability.maximumOwnedActivePlans) active plans for C\(comiketNo). Archive one to make another.", tableName: "SharedPlans", comment: "New Plan footer at the plan limit; the arguments are the limit and the Comiket number")
        } else if !isOnline {
            Text("Creating a plan needs a connection.", tableName: "SharedPlans", comment: "New Plan footer when offline")
        } else if nextStep == .addItem {
            Text("Next, add what you want at this circle.", tableName: "SharedPlans", comment: "New Plan footer when it was opened from a circle page")
        } else {
            Text("You can invite friends next.", tableName: "SharedPlans", comment: "New Plan footer")
        }
    }

    /// "C104 · Aug 11–12" when the catalog is open for this Comiket.
    private var comiketLine: String {
        guard let dataSource = catalogDataSource,
              dataSource.readiness == .ready,
              let catalog = dataSource.comiket as Comiket?,
              catalog.number == comiketNo
        else { return "C\(comiketNo)" }
        let days = catalog.days.sorted { $0.dayIndex < $1.dayIndex }.map(\.date)
        return SharedPlanPeopleText.comiket(number: comiketNo, days: days)
    }

    private func create() {
        guard canCreate else { return }
        isCreating = true
        issue = nil
        let name = trimmedName
        Task {
            defer { isCreating = false }
            do {
                let plan = try await store.createPlan(name: name, comiketNo: comiketNo)
                hapticFeedback?.play(.completion)
                dismiss()
                onCreated(plan.id)
            } catch {
                guard !SharedPlanErrorHandling.isCancellation(error) else { return }
                if store.pendingRESTWrites.contains(where: {
                    $0.kind == .create && $0.name == name && $0.comiketNo == comiketNo
                }) {
                    // The request is saved and is sent when the connection
                    // returns; the plan appears then.
                    hapticFeedback?.play(.completion)
                    AppToast.showSuccess(
                        String(localized: "The plan is made when you're back online", table: "SharedPlans", comment: "Toast after New Plan when the request waits for the network"),
                        subtitle: nil
                    )
                    dismiss()
                } else {
                    issue = error.localizedDescription
                    hapticFeedback?.play(.error)
                }
            }
        }
    }
}
