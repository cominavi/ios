import SwiftUI
import UIKit

enum SharedPlanManagementSheet: Identifiable {
    case createInvitation
    case createdInvitation(SharedPlanCreatedInvitation)

    var id: String {
        switch self {
        case .createInvitation: "create-invitation"
        case .createdInvitation(let invitation):
            "created-invitation:\(invitation.requestID.uuidString.lowercased())"
        }
    }
}

struct SharedPlanNotificationInboxScreen: View {
    let store: SharedPlanStore
    let features: SharedPlanPresentationFeatures
    let currentUserID: String?
    let catalogDataSource: CirclemsDataSource?
    let onOpenCirclePlan: (String, Int?) -> Void
    @State private var model = SharedPlanNotificationInboxModel()

    init(
        store: SharedPlanStore,
        currentUserID: String? = nil,
        catalogDataSource: CirclemsDataSource? = nil,
        features: SharedPlanPresentationFeatures = .production,
        onOpenCirclePlan: @escaping (String, Int?) -> Void
    ) {
        self.store = store
        self.currentUserID = currentUserID
        self.catalogDataSource = catalogDataSource
        self.features = features
        self.onOpenCirclePlan = onOpenCirclePlan
    }

    var body: some View {
        List {
            if let issue = model.issueMessage, !model.notifications.isEmpty {
                SharedPlanInlineIssue(message: issue) {
                    Task { await model.refresh(using: store) }
                }
            }

            ForEach(model.displayItems) { displayItem in
                SharedPlanNotificationRow(
                    displayItem: displayItem,
                    planName: model.planNames[displayItem.primary.planID],
                    planComiketNumber: model.planComiketNumbers[displayItem.primary.planID],
                    isPendingRead: displayItem.notifications.contains {
                        model.pendingReadIDs.contains($0.id)
                    },
                    readIssue: displayItem.notifications.compactMap {
                        model.readIssues[$0.id]
                    }.first,
                    catalogDataSource: catalogDataSource
                ) {
                    onOpenCirclePlan(
                        displayItem.primary.planID,
                        displayItem.presentation(planName: model.planNames[displayItem.primary.planID])?
                            .publicCircleID
                    )
                } onSeen: {
                    Task { await model.markSeen(displayItem, using: store) }
                } onRetryRead: {
                    Task { await model.retryRead(displayItem, using: store) }
                }
            }

            if model.canLoadMore {
                SharedPlanLoadMoreRow(
                    label: "Load more notifications",
                    isLoading: model.isLoadingMore
                ) {
                    Task { await model.loadMore(using: store) }
                }
            }
        }
        .overlay {
            if model.notifications.isEmpty, !model.isRefreshing {
                if let issueMessage = model.issueMessage {
                    EmptyStateView("Notifications unavailable", icon: "triangle-alert") {
                        Text(issueMessage)
                            .font(.rowSubtitle)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .wrapsFully()
                        Button {
                            Task { await model.refresh(using: store) }
                        } label: {
                            LucideLabel("Try Again", icon: "arrow.clockwise")
                        }
                        .buttonStyle(.primaryAction)
                    }
                } else {
                    EmptyStateView(
                        "No notifications",
                        icon: "radio-tower",
                        message: "Circle, purchase, and conflict updates will appear here."
                    )
                    .allowsHitTesting(false)
                }
            }
        }
        .navigationTitle("Notifications")
        .refreshable { await model.refresh(using: store) }
        .task { await model.load(using: store) }
    }
}

struct SharedPlanReadOnlyNotice: View {
    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    Text("Shared Plans are read-only")
                        .font(.rowTitle)
                    Text("You can view plans, members, invitations, notifications, and saved recovery copies. Editing will be available in a later update.")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SharedPlanMemberRow: View {
    let member: SharedPlanMember
    let canManage: Bool
    let onAction: (SharedPlanAdministrativeAction) -> Void

    var body: some View {
        HStack(spacing: Spacing.iconToText) {
            AuthenticatedProfileAvatar(url: member.avatarURL, size: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(member.displayName)
                    .font(.body.weight(.medium))
                HStack(spacing: Spacing.small) {
                    Text(member.role.localizedTitle)
                    if member.membershipStatus == .removed {
                        Text("Removed")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.meta)
                .foregroundStyle(.secondary)
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)

            if canManage, let actions = availableActions, !actions.isEmpty {
                Menu {
                    ForEach(actions) { action in
                        Button(role: action.isDestructive ? .destructive : nil) {
                            onAction(action)
                        } label: {
                            Label(action.menuTitle, systemImage: action.systemImage)
                        }
                    }
                } label: {
                    Label("Member actions", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                        .minimumHitArea()
                }
                .accessibilityLabel(Text("Actions for \(member.displayName)"))
            }
        }
    }

    private var availableActions: [SharedPlanAdministrativeAction]? {
        guard member.role != .owner else { return nil }
        switch member.membershipStatus {
        case .active:
            return [
                .transferOwnership(userID: member.userID, displayName: member.displayName),
                .revokeMember(userID: member.userID, displayName: member.displayName),
            ]
        case .removed:
            return [.reinstateMember(userID: member.userID, displayName: member.displayName)]
        }
    }
}

struct SharedPlanInvitationRow: View {
    let invitation: SharedPlanInvitation
    let canManage: Bool
    let onRevoke: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.iconToText) {
            Image(systemName: status.systemImage)
                .foregroundStyle(status.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(status.title)
                    .font(.body.weight(.medium))
                // Date and time are each one unit; the line breaks only between them.
                Text(verbatim: "\(NonBreaking.spaces(invitation.expiresAt.formatted(.dateTime.year().month(.abbreviated).day()))) \(NonBreaking.spaces(invitation.expiresAt.formatted(.dateTime.hour().minute())))")
                    .font(.meta)
                    .foregroundStyle(.secondary)
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            if canManage, invitation.currentUserCanRevoke, status == .active {
                Button(role: .destructive, action: onRevoke) {
                    Label("Revoke invitation", systemImage: "xmark.circle")
                        .labelStyle(.iconOnly)
                        .minimumHitArea()
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Revoke invitation...")
            }
        }
    }

    private var status: Status {
        if invitation.revokedAt != nil { return .revoked }
        if invitation.expiresAt <= Date() { return .expired }
        return .active
    }

    private enum Status: Equatable {
        case active
        case expired
        case revoked

        var title: LocalizedStringResource {
            switch self {
            case .active: "Active invitation"
            case .expired: "Expired invitation"
            case .revoked: "Revoked invitation"
            }
        }

        var systemImage: String {
            switch self {
            case .active: "link"
            case .expired: "clock.badge.xmark"
            case .revoked: "xmark.circle"
            }
        }

        var color: Color {
            switch self {
            case .active: .accentColor
            case .expired, .revoked: .secondary
            }
        }
    }
}

struct SharedPlanInlineIssue: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.rowSubtitle)
                .foregroundStyle(.orange)
                .accessibilityElement(children: .combine)
            Button("Try Again", action: retry)
                .buttonStyle(.borderless)
        }
    }
}

struct SharedPlanLoadingRow: View {
    let label: LocalizedStringResource

    var body: some View {
        HStack {
            ProgressView()
            Text(label)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SharedPlanLoadMoreRow: View {
    let label: LocalizedStringResource
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(label)
                Spacer()
                if isLoading { ProgressView() }
            }
        }
        .disabled(isLoading)
    }
}

struct SharedPlanCreateInvitationSheet: View {
    let model: SharedPlanManagementModel
    let store: SharedPlanStore
    @Binding var presentedSheet: SharedPlanManagementSheet?
    @State private var expiresAt = Date().addingTimeInterval(7 * 24 * 60 * 60)
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Expiration") {
                    DatePicker(
                        "Invitation expires",
                        selection: $expiresAt,
                        in: minimumExpiration ... maximumExpiration,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
                Section {
                    Text("The invite link is reusable until it expires, is revoked, or the plan is archived.")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Create invitation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { presentedSheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task {
                            let outcome = await model.createInvitation(
                                expiresAt: expiresAt,
                                using: store
                            )
                            isSubmitting = false
                            switch outcome {
                            case .created(let invitation):
                                presentedSheet = .createdInvitation(invitation)
                            case .queued:
                                presentedSheet = nil
                            case nil:
                                break
                            }
                        }
                    }
                    .disabled(isSubmitting)
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
        .presentationDetents([.medium])
    }

    private var minimumExpiration: Date {
        Date().addingTimeInterval(60)
    }

    private var maximumExpiration: Date {
        Date().addingTimeInterval(90 * 24 * 60 * 60)
    }
}

struct SharedPlanCreatedInvitationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let invitation: SharedPlanCreatedInvitation
    let model: SharedPlanManagementModel
    @State private var copied = false
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(availability: model.protectedInvitationAvailability(
                    for: invitation,
                    now: context.date
                ))
            }
        }
    }

    private func content(
        availability: SharedPlanProtectedInvitationAvailability
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    SectionHeader("Share this link")

                    VStack(spacing: 0) {
                        expiryRow
                            .padding(Spacing.cardPadding)

                        Divider()
                            .padding(.leading, Spacing.cardPadding)

                        LabeledContent("Invitation status") {
                            Label {
                                Text(availability.title)
                            } icon: {
                                LucideIcon(availability.lucideIcon, size: IconSize.inline)
                            }
                            .foregroundStyle(availability.color)
                        }
                        .padding(Spacing.cardPadding)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surface(.card, padding: 0)

                    Text(availability.canShare
                        ? String(localized: "Share this link with the person you want to add.")
                        : String(localized: "This invitation link is no longer available."))
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .wrapsFully()
                        .padding(.horizontal, Spacing.cardPadding)
                }

                VStack(spacing: 0) {
                    ShareLink(item: invitation.canonicalURL) {
                        LucideLabel("Share invitation link", icon: "share")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Spacing.cardPadding)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!availability.canShare)

                    Divider()
                        .padding(.leading, Spacing.cardPadding)

                    Button {
                        UIPasteboard.general.url = invitation.canonicalURL
                        copied = true
                        hapticFeedback?.play(.copyConfirmation)
                    } label: {
                        LucideLabel(
                            copied ? "Invitation link copied" : "Copy invitation link",
                            icon: copied ? "check" : "copy"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.cardPadding)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!availability.canShare)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .surface(.card, padding: 0)
            }
            .readableWidth(ReadableWidth.form)
            .padding(.horizontal, Spacing.screenGutter)
            .padding(.vertical, Spacing.xLarge)
        }
        .scrollIndicators(.hidden)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Invitation link")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    /// The expiry date and time. Each part is one unit, so the line breaks
    /// only between the date and the time. At accessibility sizes the value
    /// moves under its label.
    @ViewBuilder
    private var expiryRow: some View {
        let date = NonBreaking.spaces(invitation.expiresAt.formatted(.dateTime.year().month(.abbreviated).day()))
        let time = NonBreaking.spaces(invitation.expiresAt.formatted(.dateTime.hour().minute()))
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("Expires")
                Text(verbatim: "\(date) \(time)")
                    .foregroundStyle(.secondary)
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LabeledContent("Expires") {
                Text(verbatim: "\(date) \(time)")
            }
        }
    }
}

private extension SharedPlanProtectedInvitationAvailability {
    var title: LocalizedStringResource {
        switch self {
        case .active: "Active invitation"
        case .expired: "Expired invitation"
        case .revoked: "Revoked invitation"
        case .unavailable: "Invitation status unavailable"
        }
    }

    var lucideIcon: String {
        switch self {
        case .active: "circle-check-big"
        case .expired: "clock"
        case .revoked: "x"
        case .unavailable: "circle-alert"
        }
    }

    var color: Color {
        switch self {
        case .active: .accentColor
        case .expired, .revoked, .unavailable: .secondary
        }
    }
}

private struct SharedPlanNotificationRow: View {
    let displayItem: SharedPlanNotificationDisplayItem
    let planName: String?
    let planComiketNumber: Int?
    let isPendingRead: Bool
    let readIssue: String?
    let catalogDataSource: CirclemsDataSource?
    let onOpen: () -> Void
    let onSeen: () -> Void
    let onRetryRead: () -> Void
    @State private var circleSummary: CatalogNotificationCircle?
    /// The SF Symbol column. The notification glyphs have no Lucide asset, so
    /// the column scales with the text instead of a fixed 18 pt.
    @ScaledMetric(relativeTo: .subheadline) private var iconColumnWidth = 20.0

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: Spacing.small) {
                    if let presentation {
                        Image(systemName: presentation.systemImage)
                            .foregroundStyle(presentation.isConflict ? .orange : .accent)
                            .font(.rowSubtitle)
                            .frame(width: iconColumnWidth)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xSmall) {
                            Text(presentation.title)
                                .font(.rowSubtitle.weight(displayItem.isUnread ? .semibold : .regular))
                            circleSummaryLine
                            Text(presentation.detail)
                                .font(.meta)
                                .foregroundStyle(.secondary)
                            notificationTimestamp
                        }
                        .multilineTextAlignment(.leading)
                        .wrapsFully()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                    } else {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                            .font(.rowSubtitle)
                            .frame(width: iconColumnWidth)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xSmall) {
                            Text("Plan activity")
                                .font(.rowSubtitle.weight(.medium))
                            Text("Open the plan to see what changed.")
                                .font(.meta)
                                .foregroundStyle(.secondary)
                            notificationTimestamp
                        }
                        .wrapsFully()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                    }
                    VStack(alignment: .trailing, spacing: Spacing.small) {
                        unreadIndicator
                        LucideIcon("chevron-right", size: IconSize.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isPendingRead {
                LucideLabel("Marking as read", icon: "clock")
                    .font(.meta)
                    .foregroundStyle(.secondary)
            }
            if let readIssue {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                    Text(readIssue)
                        .font(.meta)
                        .foregroundStyle(.orange)
                        .wrapsFully()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                    Button("Retry", action: onRetryRead)
                        .font(.control)
                        .buttonStyle(.borderless)
                        .singleLineToken()
                }
            }
        }
        .onAppear(perform: onSeen)
        .task(id: circleSummaryTaskID) {
            circleSummary = nil
            guard let publicCircleID = presentation?.publicCircleID,
                  let catalogDataSource,
                  catalogDataSource.readiness == .ready,
                  let catalogComiket = catalogDataSource.comiket,
                  planComiketNumber == catalogComiket.number
            else { return }
            circleSummary = await catalogDataSource.notificationCircle(
                publicCircleID: publicCircleID
            )
        }
    }

    private var presentation: SharedPlanNotificationPresentation? {
        SharedPlanNotificationPresentation.make(
            displayItem: displayItem,
            planName: planName
        )
    }

    private var notification: SharedPlanNotificationItem { displayItem.primary }

    private var circleSummaryTaskID: String {
        let isReady = catalogDataSource?.readiness == .ready
        return "\(catalogDataSource?.eventID ?? 0):\(presentation?.publicCircleID ?? 0):\(isReady)"
    }

    @ViewBuilder
    private var circleSummaryLine: some View {
        if let circleSummary {
            HStack(spacing: Spacing.small) {
                if let imageData = circleSummary.coverImageData,
                   let image = UIImage(data: imageData)
                {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 28, height: 28)
                        .clipped()
                        .clipShape(.rect(cornerRadius: Radius.xSmall, style: .continuous))
                        .accessibilityHidden(true)
                }
                Text(circleSummary.name)
                    .font(.meta.weight(.medium))
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// One text, so the relative and absolute dates wrap as one line. Each
    /// unit is non-breaking; the line can break only at the separators.
    private var notificationTimestamp: some View {
        let createdAt = notification.createdAt
        let relative = NonBreaking.spaces(createdAt.formatted(.relative(presentation: .named)))
        let date = NonBreaking.spaces(createdAt.formatted(.dateTime.month(.abbreviated).day()))
        let time = NonBreaking.spaces(createdAt.formatted(.dateTime.hour().minute()))
        return Text(verbatim: "\(relative) · \(date) \(time)")
            .font(.meta)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var unreadIndicator: some View {
        if displayItem.isUnread, !isPendingRead {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 8, height: 8)
                .accessibilityLabel("Unread")
        } else {
            Color.clear
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        }
    }
}

private extension SharedPlanNotificationDisplayItem {
    func presentation(planName: String?) -> SharedPlanNotificationPresentation? {
        SharedPlanNotificationPresentation.make(displayItem: self, planName: planName)
    }
}

extension SharedPlanAdministrativeAction {
    var menuTitle: LocalizedStringResource {
        switch self {
        case .revokeMember: "Remove member..."
        case .reinstateMember: "Reinstate member..."
        case .transferOwnership: "Transfer ownership..."
        case .revokeInvitation: "Revoke invitation..."
        }
    }

    var confirmationButtonTitle: LocalizedStringResource {
        switch self {
        case .revokeMember: "Remove member"
        case .reinstateMember: "Reinstate member"
        case .transferOwnership: "Transfer ownership"
        case .revokeInvitation: "Revoke invitation"
        }
    }

    var confirmationMessage: String {
        switch self {
        case .revokeMember(_, let name):
            String.localizedStringWithFormat(
                String(localized: "%@ will immediately lose access. Changes they have not sent will not be shared."),
                name
            )
        case .reinstateMember(_, let name):
            String.localizedStringWithFormat(
                String(localized: "%@ will regain access."),
                name
            )
        case .transferOwnership(_, let name):
            String.localizedStringWithFormat(
                String(localized: "%@ will become the owner. You will become an editor."),
                name
            )
        case .revokeInvitation:
            String(localized: "Anyone using this invitation link will no longer be able to join.")
        }
    }

    var systemImage: String {
        switch self {
        case .revokeMember: "person.badge.minus"
        case .reinstateMember: "person.badge.plus"
        case .transferOwnership: "person.crop.circle.badge.checkmark"
        case .revokeInvitation: "xmark.circle"
        }
    }

    var isDestructive: Bool {
        switch self {
        case .revokeMember, .transferOwnership, .revokeInvitation: true
        case .reinstateMember: false
        }
    }
}

private extension SharedPlanRole {
    var localizedTitle: LocalizedStringResource {
        switch self {
        case .owner: "Owner"
        case .editor: "Editor"
        case .viewer: "Viewer"
        }
    }
}
