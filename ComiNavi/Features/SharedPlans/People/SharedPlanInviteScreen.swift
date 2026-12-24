import SwiftUI

/// Invite People (design §5.14): your invite link, how long it works, and
/// stopping links. People and Settings lists only the people and pushes
/// this page from its last row (owner feedback 2026-12-18).
struct SharedPlanInviteScreen: View {
    let model: SharedPlanPlanModel

    @State private var management: SharedPlanManagementModel
    @State private var duration: SharedPlanInviteLinkDuration = .untilEventEnds
    @State private var hasRestoredDuration = false
    /// The menu value `restoreDuration` set, whose change must not make a
    /// new link.
    @State private var durationSetByRestore: SharedPlanInviteLinkDuration?
    @State private var isMakingLink = false
    @State private var linkIssue: String?
    @State private var confirmation: Confirmation?

    init(model: SharedPlanPlanModel, features: SharedPlanPresentationFeatures = .production) {
        self.model = model
        _management = State(initialValue: SharedPlanManagementModel(planID: model.planID, features: features))
    }

    enum Confirmation: String, Identifiable {
        case stopLink
        case stopAllLinks

        var id: String { rawValue }
    }

    private var store: SharedPlanStore { model.store }
    private var planID: String { model.planID }
    private var plan: SharedPlan? { model.plan }
    private var isOwner: Bool { plan?.role == .owner }
    private var isActive: Bool { plan?.lifecycle == .active }
    private var isFull: Bool {
        management.members.filter { $0.membershipStatus == .active }.count >= SharedPlanInviteLink.memberLimit
    }

    var body: some View {
        List {
            linkSection
            stopAllSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Invite People", tableName: "SharedPlans", comment: "Screen title: share the plan's invite link"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("shared-plan-invite-screen")
        .task(id: planID) {
            await management.load(using: store)
            restoreDuration()
            await prepareLink()
        }
        .refreshable { await management.refresh(using: store) }
        .onChange(of: duration) { old, new in
            if let restored = durationSetByRestore {
                durationSetByRestore = nil
                if new == restored { return }
            }
            guard hasRestoredDuration, old != new else { return }
            Task { await replaceLink() }
        }
        .onChange(of: management.actionIssue) { _, message in
            guard let message else { return }
            AppToast.showError(
                String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                subtitle: message
            )
            management.dismissActionIssue()
        }
        // An alert, not a confirmation dialog: on iOS 26 a dialog is a
        // popover, and these actions come from list rows it cannot point at.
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

    // MARK: Sections

    @ViewBuilder
    private var linkSection: some View {
        if isActive {
            Section {
                shareRow
                if management.permitsInvitationCreation, !isFull {
                    Picker(selection: $duration) {
                        ForEach(SharedPlanInviteLinkDuration.choices(lastEventDay: lastEventDay, now: .now)) { choice in
                            Text(verbatim: SharedPlanPeopleText.duration(choice)).tag(choice)
                        }
                    } label: {
                        Text("Link Works Until", tableName: "SharedPlans", comment: "People and Settings: how long a new invite link works")
                    }
                    .pickerStyle(.menu)
                    .tint(.secondary)
                    .disabled(myLink == nil || isMakingLink)
                    Button {
                        confirmation = .stopLink
                    } label: {
                        Text("Stop Link and Make New", tableName: "SharedPlans", comment: "People and Settings: revoke your invite link and make another")
                            .foregroundStyle(myLink == nil || isMakingLink ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.sharedPlanAccentText))
                    }
                    .disabled(myLink == nil || isMakingLink)
                }
            } footer: {
                if isFull {
                    Text("This plan is full (\(SharedPlanInviteLink.memberLimit) people).", tableName: "SharedPlans", comment: "Footer when a plan has the most people it can hold")
                } else {
                    Text("Anyone with the link can join and edit this plan.", tableName: "SharedPlans", comment: "Footer of the people section")
                }
            }
        }
    }

    @ViewBuilder
    private var stopAllSection: some View {
        if isOwner, isActive, management.permitsMembershipAdministration {
            Section {
                Button {
                    confirmation = .stopAllLinks
                } label: {
                    Label {
                        Text("Stop All Invite Links…", tableName: "SharedPlans", comment: "People and Settings: revoke every invite link of the plan")
                    } icon: {
                        Image(systemName: "nosign")
                    }
                }
            }
        }
    }

    // MARK: Link

    private var myLink: SharedPlanCreatedInvitation? {
        SharedPlanInviteLink.reusable(
            store.createdInvitations.values,
            planID: planID,
            invitations: management.invitations,
            now: .now
        )
    }

    private var linkIsWaiting: Bool {
        store.pendingRESTWrites.contains { $0.planID == planID && $0.kind == .createInvitation }
    }

    @ViewBuilder
    private var shareRow: some View {
        if let link = myLink, !isFull, !isMakingLink {
            let planName = plan?.name ?? ""
            // One text item with the link in it: Copy and every app get the
            // whole invitation. The preview names the plan.
            ShareLink(
                item: SharedPlanInviteLink.shareText(planName: planName, url: link.canonicalURL),
                preview: SharePreview(SharedPlanInviteLink.message(planName: planName), icon: Image("Logo"))
            ) {
                HStack {
                    Text("Share Invite Link", tableName: "SharedPlans", comment: "People and Settings: share your invite link")
                    Spacer()
                    Image(systemName: "square.and.arrow.up")
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.sharedPlanAccentText)
            }
            .accessibilityIdentifier("shared-plan-share-invite")
        } else {
            HStack {
                Group {
                    if isFull {
                        Text("Share Invite Link", tableName: "SharedPlans", comment: "People and Settings: share your invite link")
                    } else if linkIsWaiting, !isMakingLink, !store.isDrainingOutbox {
                        Text("The link will be ready when you're online", tableName: "SharedPlans", comment: "Invite row while offline")
                    } else if let linkIssue, !isMakingLink {
                        Text(verbatim: linkIssue)
                    } else {
                        Text("Share Invite Link", tableName: "SharedPlans", comment: "People and Settings: share your invite link")
                    }
                }
                .foregroundStyle(.secondary)
                Spacer()
                if isMakingLink || (linkIsWaiting && store.isDrainingOutbox) {
                    ProgressView()
                } else if linkIssue != nil, !linkIsWaiting, management.permitsInvitationCreation {
                    Button {
                        Task { await prepareLink() }
                    } label: {
                        Text("Try Again", tableName: "SharedPlans", comment: "Button")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .accessibilityIdentifier("shared-plan-share-invite")
        }
    }

    /// The menu shows how long your current link works.
    private func restoreDuration() {
        let before = duration
        defer {
            // Showing the current link's choice is not a change of choice.
            if duration != before { durationSetByRestore = duration }
            hasRestoredDuration = true
        }
        let choices = SharedPlanInviteLinkDuration.choices(lastEventDay: lastEventDay, now: .now)
        if !choices.contains(duration) {
            duration = SharedPlanInviteLinkDuration.defaultChoice(lastEventDay: lastEventDay, now: .now)
        }
        guard let link = myLink,
              let made = management.invitations.first(where: { $0.invitationID == link.invitationID })?.createdAt
        else { return }
        duration = SharedPlanInviteLinkDuration.closest(
            toLinkMadeAt: made,
            expiringAt: link.expiresAt,
            lastEventDay: lastEventDay,
            among: choices
        )
    }

    private var lastEventDay: DateComponents? {
        guard let plan, model.directory.covers(comiketNo: plan.comiketNo) else { return nil }
        return model.directory.days.max { $0.key < $1.key }?.value
    }

    /// Makes your link when you have none to share (§5.14).
    private func prepareLink() async {
        guard myLink == nil, !linkIsWaiting, !isMakingLink, isActive, !isFull,
              management.permitsInvitationCreation
        else { return }
        await makeLink()
    }

    private func makeLink() async {
        isMakingLink = true
        defer { isMakingLink = false }
        await management.waitForRunningAction()
        let expiry = duration.expiry(from: .now, lastEventDay: lastEventDay)
        let outcome = await management.createInvitation(expiresAt: expiry, using: store)
        if outcome == nil {
            linkIssue = String(localized: "Couldn't make a link", table: "SharedPlans", comment: "Invite row when making the link failed")
            management.dismissActionIssue()
        } else {
            linkIssue = nil
        }
        await management.refresh(using: store)
    }

    /// A new link with the chosen expiry replaces yours, which stops.
    private func replaceLink() async {
        let previous = SharedPlanInviteLink.superseded(store.createdInvitations.values, planID: planID, keeping: nil)
        await makeLink()
        guard let current = myLink else { return }
        await stop(previous.filter { $0.invitationID != current.invitationID })
    }

    private func stopAndMakeNew() async {
        let previous = SharedPlanInviteLink.superseded(store.createdInvitations.values, planID: planID, keeping: nil)
        await stop(previous)
        await makeLink()
    }

    private func stop(_ links: [SharedPlanCreatedInvitation]) async {
        for link in links {
            if management.invitations.contains(where: { $0.invitationID == link.invitationID && $0.revokedAt == nil }),
               management.permitsInvitationRevocation(invitationID: link.invitationID)
            {
                await management.performConfirmed(.revokeInvitation(invitationID: link.invitationID), using: store)
            }
            try? await store.discardCreatedInvitation(requestID: link.requestID)
        }
    }

    private func stopAllLinks() async {
        // The link this screen makes by itself can still be on its way. It
        // has to be in the list to be stopped too.
        await management.waitForRunningAction()
        for invitation in management.invitations where invitation.revokedAt == nil && invitation.expiresAt > .now {
            guard management.permitsInvitationRevocation(invitationID: invitation.invitationID) else { continue }
            await management.performConfirmed(.revokeInvitation(invitationID: invitation.invitationID), using: store)
        }
        for link in store.createdInvitations.values where link.planID == planID {
            try? await store.discardCreatedInvitation(requestID: link.requestID)
        }
        await management.refresh(using: store)
        await makeLink()
    }

    // MARK: Confirmations

    private var confirmationTitle: String {
        switch confirmation {
        case .stopLink?:
            String(localized: "Stop your invite link?", table: "SharedPlans", comment: "Confirmation title")
        case .stopAllLinks?:
            String(localized: "Stop every invite link?", table: "SharedPlans", comment: "Confirmation title")
        case nil:
            ""
        }
    }

    private func confirmationMessage(_ item: Confirmation) -> String {
        switch item {
        case .stopLink:
            String(localized: "The link you shared stops working, and a new one replaces it.", table: "SharedPlans", comment: "Confirmation message for Stop Link and Make New")
        case .stopAllLinks:
            String(localized: "Every link shared for this plan stops working. People already in the plan stay.", table: "SharedPlans", comment: "Confirmation message for Stop All Invite Links")
        }
    }

    @ViewBuilder
    private func confirmationActions(_ item: Confirmation) -> some View {
        switch item {
        case .stopLink:
            Button(role: .destructive) {
                Task { await stopAndMakeNew() }
            } label: {
                Text("Stop Link and Make New", tableName: "SharedPlans", comment: "People and Settings: revoke your invite link and make another")
            }
        case .stopAllLinks:
            Button(role: .destructive) {
                Task { await stopAllLinks() }
            } label: {
                Text("Stop All Links", tableName: "SharedPlans", comment: "Confirmation button")
            }
        }
        Button(role: .cancel) {} label: {
            Text("Cancel", tableName: "SharedPlans", comment: "Button")
        }
    }
}
