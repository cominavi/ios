import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Unsent Changes (design §5.19): changes this iPhone made that the plan
/// refused or could not take yet. Try Again rebuilds the copy from the plan
/// and replays them; Discard drops them; Export a Copy keeps them as a file.
struct SharedPlanUnsentScreen: View {
    let model: SharedPlanPlanModel

    private enum Work {
        case tryingAgain
        case discarding
    }

    @State private var work: Work?
    @State private var isConfirmingDiscard = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var store: SharedPlanStore { model.store }
    private var snapshot: SharedPlanDocumentSnapshot? { store.documentSnapshots[model.planID] }
    private var issue: SharedPlanSyncIssue? { snapshot?.syncIssue }
    private var limit: SharedPlanLocalEditLimit? { store.localEditLimit(planID: model.planID) }
    private var pendingCount: Int { snapshot?.pendingOperationIDs.count ?? 0 }
    private var isSettled: Bool { issue == nil && limit == nil }

    var body: some View {
        List {
            Section {
                explanation
            }
            Section {
                if canRebuild {
                    Button(action: tryAgain) {
                        HStack {
                            Label {
                                Text("Try Again", tableName: "SharedPlans", comment: "Unsent Changes: send the changes again")
                            } icon: {
                                Image(systemName: "arrow.clockwise")
                            }
                            Spacer()
                            if work == .tryingAgain { ProgressView() }
                        }
                    }
                    .disabled(work != nil)
                }
                if let copy {
                    ShareLink(item: copy, preview: SharePreview(copy.title)) {
                        Label {
                            Text("Export a Copy", tableName: "SharedPlans", comment: "Unsent Changes: save the unsent changes as a file")
                        } icon: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    .disabled(work != nil)
                }
            } footer: {
                if let failure {
                    Text(verbatim: failure)
                }
            }
            if canRebuild {
                Section {
                    Button(role: .destructive) {
                        isConfirmingDiscard = true
                    } label: {
                        HStack {
                            Text("Discard My Changes…", tableName: "SharedPlans", comment: "Unsent Changes: drop the changes this iPhone could not send")
                            Spacer()
                            if work == .discarding { ProgressView() }
                        }
                    }
                    .disabled(work != nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Changes Not Shared", tableName: "SharedPlans", comment: "Screen title: changes this iPhone could not send"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            Text("Discard your changes?", tableName: "SharedPlans", comment: "Unsent Changes: confirmation title"),
            isPresented: $isConfirmingDiscard,
            titleVisibility: .visible
        ) {
            Button(role: .destructive, action: discard) {
                Text("Discard Changes", tableName: "SharedPlans", comment: "Unsent Changes: confirm dropping the unsent changes")
            }
        } message: {
            if Self.isPad {
                Text("The plan on this iPad goes back to what everyone else sees. Export a copy first if you might need them.", tableName: "SharedPlans", comment: "Unsent Changes: what discarding does")
            } else {
                Text("The plan on this iPhone goes back to what everyone else sees. Export a copy first if you might need them.", tableName: "SharedPlans", comment: "Unsent Changes: what discarding does")
            }
        }
        .onChange(of: isSettled) { _, settled in
            if settled { dismiss() }
        }
        .accessibilityIdentifier("shared-plan-unsent")
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: Self.explanation(issue: issue, limit: limit))
                .font(.body)
            if pendingCount > 0, !isSettled {
                Text("\(pendingCount) changes not shared", tableName: "SharedPlans", comment: "Unsent Changes: how many changes this iPhone holds")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if case let .rejectedLocalChanges(code?) = issue {
                Text("Support code: \(code)", tableName: "SharedPlans", comment: "Unsent Changes: a code to quote when asking for help")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
    }

    /// What happened, in one or two sentences. With nothing unsent, for
    /// example when the screen is reached just after Try Again worked, it
    /// says so instead of warning about changes that are gone.
    static func explanation(issue: SharedPlanSyncIssue?, limit: SharedPlanLocalEditLimit?) -> String {
        if issue == nil, limit == nil {
            return String(localized: "Your friends can now see all your changes.", table: "SharedPlans", comment: "Unsent Changes: nothing is waiting any more")
        }
        switch issue {
        case .rejectedLocalChanges:
            return String(localized: "The server couldn’t verify a change. Try again to apply your saved edits to the latest plan, or discard them to use the shared version.", table: "SharedPlans", comment: "Recovery options for a rejected change")
        case .membershipRevoked, .roleChanged:
            return String(localized: "You can no longer edit this plan, so these changes can't be shared. Export a copy to keep them.", table: "SharedPlans", comment: "Unsent Changes: the person lost edit access")
        case .conflict:
            return isPad
                ? String(localized: "This iPad's copy of the plan can't be matched with everyone else's. Export a copy to keep your changes.", table: "SharedPlans", comment: "Unsent Changes: the copy cannot be repaired")
                : String(localized: "This iPhone's copy of the plan can't be matched with everyone else's. Export a copy to keep your changes.", table: "SharedPlans", comment: "Unsent Changes: the copy cannot be repaired")
        default:
            break
        }
        if case let .syncBacklog(_, pending) = limit {
            return isPad
                ? String(localized: "This iPad has \(pending.formatted()) changes your friends can't see yet. Go online to share them before you make more.", table: "SharedPlans", comment: "Unsent Changes: too many changes are waiting to be sent")
                : String(localized: "This iPhone has \(pending.formatted()) changes your friends can't see yet. Go online to share them before you make more.", table: "SharedPlans", comment: "Unsent Changes: too many changes are waiting to be sent")
        }
        return isPad
            ? String(localized: "These changes didn't reach your friends. This iPad still has them.", table: "SharedPlans", comment: "Unsent Changes: what happened")
            : String(localized: "These changes didn't reach your friends. This iPhone still has them.", table: "SharedPlans", comment: "Unsent Changes: what happened")
    }

    /// The device the copy is on, named as the person knows it.
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Try Again and Discard rebuild this iPhone's copy from the plan; they
    /// are offered when the store can do that.
    private var canRebuild: Bool {
        if limit != nil { return true }
        switch issue {
        case .compactionRequired, .serverCompactionRequired, .backlogLimit, .unavailable, .rejectedLocalChanges:
            return true
        case .membershipRevoked, .roleChanged, .conflict, nil:
            return false
        }
    }

    private var copy: SharedPlanUnsentCopy? {
        guard let document = store.syncRecoveryDocument(planID: model.planID) else { return nil }
        let name = model.plan?.name ?? ""
        return SharedPlanUnsentCopy(
            text: document.exportText,
            title: String(localized: "\(name) – my changes", table: "SharedPlans", comment: "Unsent Changes: the exported file's name; the argument is the plan's name")
        )
    }

    private func tryAgain() {
        run(.tryingAgain) { try await store.rebaseUnsyncedContent(planID: model.planID) }
    }

    private func discard() {
        run(.discarding) { try await store.discardUnsyncedContentAndRebootstrap(planID: model.planID) }
    }

    private func run(_ kind: Work, _ action: @escaping () async throws -> Void) {
        guard work == nil else { return }
        work = kind
        failure = nil
        Task {
            defer { work = nil }
            do {
                try await action()
            } catch {
                guard !SharedPlanErrorHandling.isCancellation(error) else { return }
                failure = error.localizedDescription
            }
        }
    }
}

/// The unsent changes as a JSON file for the share sheet.
struct SharedPlanUnsentCopy: Transferable {
    let text: String
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { copy in
            Data(copy.text.utf8)
        }
        .suggestedFileName { $0.title }
    }
}
