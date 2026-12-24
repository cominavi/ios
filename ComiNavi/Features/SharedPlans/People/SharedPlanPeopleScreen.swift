import SwiftUI
import UniformTypeIdentifiers

/// People and Settings (design §5.12): the plan, its people with the way to
/// Invite People (§5.14), plan tools, and archiving.
struct SharedPlanPeopleScreen: View {
    let model: SharedPlanPlanModel
    var features: SharedPlanPresentationFeatures = .production
    /// Present when Circle.ms is linked: opens the Circle.ms favorites list.
    var importCirclemsFavorites: (() -> Void)?
    /// The plan was archived; the tab returns to its root.
    var onArchived: () -> Void = {}

    @State private var management: SharedPlanManagementModel
    @State private var confirmation: Confirmation?
    @Environment(\.appHapticFeedback) private var hapticFeedback

    init(
        model: SharedPlanPlanModel,
        features: SharedPlanPresentationFeatures = .production,
        importCirclemsFavorites: (() -> Void)? = nil,
        onArchived: @escaping () -> Void = {}
    ) {
        self.model = model
        self.features = features
        self.importCirclemsFavorites = importCirclemsFavorites
        self.onArchived = onArchived
        _management = State(initialValue: SharedPlanManagementModel(planID: model.planID, features: features))
    }

    enum Confirmation: Identifiable {
        case archive
        case remove(SharedPlanMember)

        var id: String {
            switch self {
            case .archive: "archive"
            case let .remove(member): "remove-\(member.userID)"
            }
        }
    }

    private var store: SharedPlanStore { model.store }
    private var planID: String { model.planID }
    private var plan: SharedPlan? { model.plan }
    private var isOwner: Bool { plan?.role == .owner }
    private var isActive: Bool { plan?.lifecycle == .active }

    var body: some View {
        List {
            planSection
            peopleSection
            unsentSection
            toolsSection
            archiveSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("People and Settings", tableName: "SharedPlans", comment: "Title menu item and screen title"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("shared-plan-people-screen")
        .task(id: planID) {
            await management.load(using: store)
        }
        .refreshable { await management.refresh(using: store) }
        .onChange(of: management.actionIssue) { _, message in
            guard let message else { return }
            AppToast.showError(
                String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                subtitle: message
            )
            management.dismissActionIssue()
        }
        // An alert, not a confirmation dialog: on iOS 26 a dialog is a
        // popover, and these actions come from swipes and list rows it
        // cannot point at.
        .alert(
            confirmationTitle,
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { item in
            confirmationActions(item)
        } message: { item in
            Text(verbatim: confirmationMessage(item))
        }
    }

    // MARK: Plan

    private var planSection: some View {
        Section {
            LabeledContent {
                Text(verbatim: plan?.name ?? "")
            } label: {
                Text("Name", tableName: "SharedPlans", comment: "People and Settings: the plan's name")
            }
            LabeledContent {
                Text(verbatim: SharedPlanPeopleText.comiket(plan: plan, directory: model.directory))
            } label: {
                Text("Comiket", tableName: "SharedPlans", comment: "People and Settings: which Comiket the plan is for")
            }
        }
    }

    // MARK: People

    private var activeMembers: [SharedPlanMember] {
        management.members
            .filter { $0.membershipStatus == .active }
            .sorted { lhs, rhs in
                if (lhs.role == .owner) != (rhs.role == .owner) { return lhs.role == .owner }
                return (lhs.joinedAt, lhs.userID) < (rhs.joinedAt, rhs.userID)
            }
    }

    private var removedMembers: [SharedPlanMember] {
        management.members.filter { $0.membershipStatus == .removed }
    }

    private var faces: [String: SharedPlanBoard.Member] {
        SharedPlanBoard.Member.identities(of: management.members)
    }

    private var peopleSection: some View {
        Section {
            if management.members.isEmpty, management.isRefreshing {
                HStack {
                    ProgressView()
                    Text("Loading people…", tableName: "SharedPlans", comment: "People and Settings while the member list loads")
                        .foregroundStyle(.secondary)
                }
            } else if management.members.isEmpty, let issue = management.memberIssue {
                Text(verbatim: issue)
                    .foregroundStyle(.secondary)
            }
            ForEach(activeMembers) { member in
                NavigationLink(value: SharedPlansRoute.person(planID: planID, userID: member.userID)) {
                    SharedPlanMemberLine(
                        face: faces[member.userID],
                        name: member.displayName,
                        detail: SharedPlanPeopleText.memberDetail(member),
                        isMe: member.userID == model.me
                    )
                }
                .swipeActions(edge: .trailing) {
                    if management.permitsMembershipAdministration, member.userID != model.me, member.role != .owner {
                        Button(role: .destructive) {
                            confirmation = .remove(member)
                        } label: {
                            Label {
                                Text("Remove…", tableName: "SharedPlans", comment: "Swipe action on a member row")
                            } icon: {
                                Image(systemName: "person.badge.minus")
                            }
                        }
                    }
                }
            }
            if isOwner, !removedMembers.isEmpty {
                NavigationLink(value: SharedPlansRoute.removedPeople(planID)) {
                    Text("Removed · \(removedMembers.count)", tableName: "SharedPlans", comment: "People and Settings row: people the owner removed; the argument is how many")
                }
            }
            // The link, its expiry and stopping links are on their own page
            // (§5.14): here they pushed the people down (owner feedback
            // 2026-12-18).
            if isActive {
                NavigationLink(value: SharedPlansRoute.invite(planID)) {
                    Label {
                        Text("Invite People…", tableName: "SharedPlans", comment: "People and Settings: the last row of the people, which opens Invite People")
                    } icon: {
                        Image(systemName: "person.badge.plus")
                    }
                    .foregroundStyle(Color.sharedPlanAccentText)
                }
                .accessibilityIdentifier("shared-plan-invite-people")
            }
        } header: {
            Text("People · \(activeMembers.count)", tableName: "SharedPlans", comment: "People and Settings section header; the argument is how many people")
        }
    }

    // MARK: Unsent

    private var unsentChanges: [SharedPlanRESTWrite] { store.quarantinedChanges(planID: planID) }

    @ViewBuilder
    private var unsentSection: some View {
        if !unsentChanges.isEmpty {
            Section {
                ForEach(unsentChanges) { write in
                    Text(verbatim: SharedPlanPeopleText.unsent(write))
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { try? await store.discardQuarantinedWrite(id: write.id) }
                            } label: {
                                Text("Discard", tableName: "SharedPlans", comment: "Button: throw away an unsent change")
                            }
                        }
                }
                if unsentChanges.allSatisfy({ $0.quarantineReason == .revisionConflict }) {
                    Button {
                        Task { try? await store.retryQuarantinedMetadataChanges(planID: planID) }
                    } label: {
                        Text("Try Again", tableName: "SharedPlans", comment: "Button")
                    }
                }
                Button(role: .destructive) {
                    Task { try? await store.discardQuarantinedMetadataChanges(planID: planID) }
                } label: {
                    Text("Discard All", tableName: "SharedPlans", comment: "Button: throw away every unsent change")
                }
            } header: {
                Text("Some changes didn't reach your friends", tableName: "SharedPlans", comment: "Sync text")
            } footer: {
                if unsentChanges.allSatisfy({ $0.quarantineReason == .revisionConflict }) {
                    Text("Someone changed the plan at the same time.", tableName: "SharedPlans", comment: "Why a plan change was not sent")
                }
            }
        }
    }

    // MARK: Plan Tools

    private var toolsSection: some View {
        Section {
            NavigationLink(value: SharedPlansRoute.activity(planID)) {
                Label {
                    Text("Activity", tableName: "SharedPlans", comment: "Screen and row title: what people changed in the plan")
                } icon: {
                    Image(systemName: "clock")
                }
            }
            NavigationLink(value: SharedPlansRoute.owes(planID)) {
                LabeledContent {
                    if let board = model.board,
                       let total = SharedPlanOwesScreen.total(for: board.me, in: SharedPlanSettlement.make(board: board))
                    {
                        Text(verbatim: total)
                    }
                } label: {
                    Label {
                        Text("Who Owes Whom", tableName: "SharedPlans", comment: "Screen and menu title: what members owe each other")
                    } icon: {
                        Image(systemName: "yensign.circle")
                    }
                }
            }
            if let board = model.board, let plan {
                ShareLink(
                    item: SharedPlanSpreadsheetFile(
                        name: SharedPlanSpreadsheet.fileName(planName: plan.name),
                        data: SharedPlanSpreadsheet.csv(SharedPlanSpreadsheet.rows(
                            board: board,
                            language: .app,
                            place: spreadsheetPlace
                        ))
                    ),
                    preview: SharePreview(SharedPlanSpreadsheet.fileName(planName: plan.name))
                ) {
                    Label {
                        Text("Export as Spreadsheet", tableName: "SharedPlans", comment: "People and Settings: share the plan as a CSV file")
                    } icon: {
                        Image(systemName: "tablecells")
                    }
                }
            }
            if let importCirclemsFavorites, isActive {
                Button(action: importCirclemsFavorites) {
                    Label {
                        Text("Import Circle.ms Favorites", tableName: "SharedPlans", comment: "People and Settings: add circles from Circle.ms favorites")
                    } icon: {
                        Image(systemName: "star")
                    }
                }
            }
        } header: {
            Text("Plan Tools", tableName: "SharedPlans", comment: "People and Settings section header")
        } footer: {
            syncFooter
        }
    }

    private func spreadsheetPlace(_ wcID: Int) -> SharedPlanSpreadsheet.Place {
        let catalog = model.catalog(wcID)
        return SharedPlanSpreadsheet.Place(
            day: catalog?.day,
            hall: catalog?.hall?.title,
            space: catalog?.space,
            name: model.circleName(wcID)
        )
    }

    // MARK: Archive

    @ViewBuilder
    private var archiveSection: some View {
        if isOwner, isActive, features.writesEnabled {
            Section {
                Button(role: .destructive) {
                    confirmation = .archive
                } label: {
                    Text("Archive Plan…", tableName: "SharedPlans", comment: "People and Settings: archive the plan")
                }
                .disabled(!unsentChanges.isEmpty)
            }
        }
    }

    /// Says nothing while the plan is in sync: only a plan that fell behind
    /// needs a word about it (design §5.12, Decision 94).
    private var syncFooter: some View {
        Group {
            if case .synchronized = store.syncStatuses[planID] {
                EmptyView()
            } else if let date = store.lastSynchronizedAt[planID] {
                Text("Shows the plan as of \(date.formatted(date: .omitted, time: .shortened))", tableName: "SharedPlans", comment: "Footer: when the plan was last up to date; the argument is a time")
            } else if model.isOffline {
                Text(verbatim: model.subtitle)
            }
        }
    }

    // MARK: Confirmations

    private var confirmationTitle: String {
        guard let confirmation else { return "" }
        let name = plan?.name ?? ""
        switch confirmation {
        case .archive:
            return String(localized: "Archive \(name)?", table: "SharedPlans", comment: "Confirmation title; the argument is the plan name")
        case let .remove(member):
            return String(localized: "Remove \(member.displayName) from \(name)?", table: "SharedPlans", comment: "Confirmation title; the arguments are a person or a circle, and the plan name")
        }
    }

    private func confirmationMessage(_ item: Confirmation) -> String {
        switch item {
        case .archive:
            String(localized: "Nobody can edit it, and invite links stop working. You can reopen it later.", table: "SharedPlans", comment: "Confirmation message for Archive Plan")
        case let .remove(member):
            SharedPlanPeopleText.removalMessage(member: member, board: model.board)
        }
    }

    @ViewBuilder
    private func confirmationActions(_ item: Confirmation) -> some View {
        switch item {
        case .archive:
            Button(role: .destructive) {
                Task {
                    do {
                        try await store.archivePlan(id: planID)
                        hapticFeedback?.play(.completion)
                        onArchived()
                    } catch {
                        AppToast.showError(
                            String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                            subtitle: error.localizedDescription
                        )
                    }
                }
            } label: {
                Text("Archive Plan", tableName: "SharedPlans", comment: "Confirmation button")
            }
        case let .remove(member):
            Button(role: .destructive) {
                Task {
                    await management.performConfirmed(
                        .revokeMember(userID: member.userID, displayName: member.displayName),
                        using: store
                    )
                }
            } label: {
                Text("Remove from Plan", tableName: "SharedPlans", comment: "Confirmation button")
            }
        }
        Button(role: .cancel) {} label: {
            Text("Cancel", tableName: "SharedPlans", comment: "Button")
        }
    }
}

/// One person: a 32 pt face, the name, and "Owner" or "Joined Aug 2".
struct SharedPlanMemberLine: View {
    let face: SharedPlanBoard.Member?
    let name: String
    let detail: String
    var isMe = false

    var body: some View {
        HStack(spacing: 12) {
            SharedPlanFace(member: face, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.body)
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isMe {
                Text("You", tableName: "SharedPlans", comment: "The person holding the phone, starting a sentence or on a chip")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The CSV of §5.12.1, written to a file named after the plan when shared.
struct SharedPlanSpreadsheetFile: Transferable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(file.name)
            try file.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// Text on People and Settings and the Person page.
@MainActor
enum SharedPlanPeopleText {
    /// "C104 · Aug 11–12" / 「C104・8月11日～12日」.
    static func comiket(plan: SharedPlan?, directory: SharedPlanCatalogDirectory) -> String {
        guard let plan else { return "" }
        let days = directory.covers(comiketNo: plan.comiketNo)
            ? directory.days.sorted { $0.key < $1.key }.map(\.value)
            : []
        return comiket(number: plan.comiketNo, days: days)
    }

    /// "C104 · Aug 11–12" from the catalog's days in order, or "C104".
    static func comiket(number: Int, days: [DateComponents]) -> String {
        let event = "C\(number)"
        guard let first = days.first, let last = days.last else { return event }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        guard let start = calendar.date(from: DateComponents(year: first.year, month: first.month, day: first.day, hour: 12)),
              let end = calendar.date(from: DateComponents(year: last.year, month: last.month, day: last.day, hour: 12))
        else { return event }
        let formatter = DateIntervalFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.dateTemplate = "MMMd"
        return event + SharedPlanText.separator + formatter.string(from: start, to: end)
    }

    /// "Owner", or "Joined Aug 2".
    static func memberDetail(_ member: SharedPlanMember) -> String {
        if member.role == .owner {
            return String(localized: "Owner", table: "SharedPlans", comment: "The plan's owner")
        }
        let date = member.joinedAt.formatted(.dateTime.month(.abbreviated).day())
        return String(localized: "Joined \(date)", table: "SharedPlans", comment: "When a person joined the plan; the argument is a date")
    }

    static func duration(_ choice: SharedPlanInviteLinkDuration) -> String {
        switch choice {
        case .oneDay: String(localized: "1 Day", table: "SharedPlans", comment: "Invite link expiry choice")
        case .oneWeek: String(localized: "1 Week", table: "SharedPlans", comment: "Invite link expiry choice")
        case .untilEventEnds: String(localized: "Until the Event Ends", table: "SharedPlans", comment: "Invite link expiry choice")
        case .thirtyDays: String(localized: "30 Days", table: "SharedPlans", comment: "Invite link expiry choice")
        case .ninetyDays: String(localized: "90 Days", table: "SharedPlans", comment: "Invite link expiry choice")
        }
    }

    /// What removing a person does, naming the errands that will need a
    /// buyer (§5.13).
    static func removalMessage(member: SharedPlanMember, board: SharedPlanBoard?) -> String {
        let name = member.displayName
        let errands = board?.circles.reduce(0) { total, circle in
            total + circle.items.count { item in
                item.wants.contains { ($0.buyer(member.userID)?.unbought ?? 0) > 0 }
            }
        } ?? 0
        let wants = String(localized: "\(name)'s wants stay in the list.", table: "SharedPlans", comment: "Removal confirmation; the argument is a person")
        let buying = errands > 0
            ? "\n" + String(localized: "\(name) was buying \(errands) items; they'll need a buyer.", table: "SharedPlans", comment: "Removal confirmation; the arguments are a person and a number of items")
            : ""
        let access = String(localized: "\(name) can't open the plan anymore.", table: "SharedPlans", comment: "Removal confirmation; the argument is a person")
        return wants + buying + "\n" + access
    }

    static func unsent(_ write: SharedPlanRESTWrite) -> String {
        switch write.kind {
        case .rename:
            String(localized: "Rename to “\(write.name ?? "")”", table: "SharedPlans", comment: "An unsent plan change")
        case .archive:
            String(localized: "Archive the plan", table: "SharedPlans", comment: "An unsent plan change")
        case .reopen:
            String(localized: "Reopen the plan", table: "SharedPlans", comment: "An unsent plan change")
        case .revokeMember, .reinstateMember, .transferOwnership:
            String(localized: "Change who is in the plan", table: "SharedPlans", comment: "An unsent plan change")
        case .create:
            String(localized: "Create the plan", table: "SharedPlans", comment: "An unsent plan change")
        case .acceptInvitation:
            String(localized: "Join the plan", table: "SharedPlans", comment: "An unsent plan change")
        case .createInvitation, .revokeInvitation:
            String(localized: "Change an invite link", table: "SharedPlans", comment: "An unsent plan change")
        }
    }
}
