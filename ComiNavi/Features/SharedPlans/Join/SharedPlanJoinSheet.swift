import SwiftUI

/// Joining a plan (design §5.15): from a link someone shared, or from a link
/// pasted into Join with an Invite Link. The sheet shows the plan and who you join
/// as. Join sends the request and waits for the answer: the plan opens, the
/// sheet says why the plan refused you, or, with no connection, a toast says
/// you join when you're back online.
struct SharedPlanJoinSheet: View {
    enum Source {
        /// A link opened the app; the token is already in the inbox.
        case link
        /// Join with an Invite Link: paste first.
        case paste
    }

    let source: Source
    /// Presents sign-in. The invitation stays in the inbox, so the sheet
    /// opens again once you are signed in.
    let onSignIn: () -> Void
    var invitationInbox: SharedPlanInvitationInbox = AppData.sharedPlanInvitationInbox
    var profileStore: CominaviProfileStore = AppData.profileStore
    var router: SharedPlanRouter = AppData.sharedPlanRouter

    @State private var phase: Phase
    @State private var previewAttempt = 0
    @State private var contentHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0
    @State private var pastedText = ""
    @State private var pasteIssue = false
    @State private var isJoining = false
    @State private var joinIssue: String?
    /// Set when leaving must not drop the invitation: signing in, or joined.
    @State private var keepsInvitation = false
    /// Not Now, Cancel or OK: the person said no to this link. A swipe down
    /// says so only where Join was on offer (`SharedPlanJoinDismissal`).
    @State private var declined = false
    /// The paste sheet put the link in the inbox and owns it.
    @State private var ownsInvitation: Bool
    @FocusState private var isFieldFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback

    enum Phase: Equatable {
        case paste
        case loading
        case ready(SharedPlanInvitationPreview)
        /// Expired, stopped or unknown; they look the same.
        case unavailable
        case couldNotCheck
    }

    private struct PreviewKey: Equatable {
        let token: String?
        let attempt: Int
    }

    init(
        source: Source,
        onSignIn: @escaping () -> Void,
        invitationInbox: SharedPlanInvitationInbox = AppData.sharedPlanInvitationInbox,
        profileStore: CominaviProfileStore = AppData.profileStore,
        router: SharedPlanRouter = AppData.sharedPlanRouter
    ) {
        self.source = source
        self.onSignIn = onSignIn
        self.invitationInbox = invitationInbox
        self.profileStore = profileStore
        self.router = router
        _phase = State(initialValue: source == .paste ? .paste : .loading)
        _ownsInvitation = State(initialValue: source == .link)
    }

    private var token: String? { invitationInbox.pending?.token }

    private var fittedDetents: Set<PresentationDetent> {
        guard contentHeight > 0, buttonsHeight > 0 else { return [.medium] }
        return [.height(contentHeight + buttonsHeight)]
    }

    private var signedInProfile: CominaviUserProfile? {
        profileStore.isIdentityVerified ? profileStore.profile : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch phase {
                case .paste:
                    pasteContent
                case .loading:
                    planContent(.placeholder)
                        .redacted(reason: .placeholder)
                        .accessibilityLabel(Text("Checking the link…", tableName: "SharedPlans", comment: "Join sheet while the link is checked"))
                case let .ready(preview):
                    planContent(preview)
                case .unavailable:
                    message(
                        title: String(localized: "This link doesn't work anymore", table: "SharedPlans", comment: "Join sheet title for an expired or stopped link"),
                        detail: String(localized: "Ask someone in the plan for a new link.", table: "SharedPlans", comment: "Join sheet text for an expired or stopped link")
                    )
                case .couldNotCheck:
                    message(
                        title: String(localized: "Couldn't check the link", table: "SharedPlans", comment: "Join sheet title when the link could not be checked"),
                        detail: String(localized: "Check your connection and try again.", table: "SharedPlans", comment: "Join sheet text when the link could not be checked")
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            buttons
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        // As tall as what it shows, like the system's own small sheets;
        // longer text at large type sizes scrolls.
        .sharedPlanSheetDetents(fittedDetents)
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .interactiveDismissDisabled(isJoining)
        // A new link, a pasted link or Try Again checks the link again.
        .task(id: PreviewKey(token: token, attempt: previewAttempt)) {
            guard phase != .paste, token != nil else { return }
            phase = .loading
            // The reason belongs to the link that was here before.
            joinIssue = nil
            await loadPreview()
        }
        .onDisappear {
            guard ownsInvitation, !keepsInvitation,
                  SharedPlanJoinDismissal.dropsInvitation(
                      stage: dismissalStage,
                      isSignedIn: signedInProfile != nil,
                      declined: declined
                  )
            else { return }
            invitationInbox.clear()
        }
    }

    private var dismissalStage: SharedPlanJoinDismissal.Stage {
        switch phase {
        case .paste: .paste
        case .loading: .checking
        case .ready: .ready
        case .unavailable: .unavailable
        case .couldNotCheck: .couldNotCheck
        }
    }

    // MARK: Paste

    private var pasteContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Join with an Invite Link", tableName: "SharedPlans", comment: "Join sheet title before a link is pasted")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("When a friend invites you to their plan, they send you a link. Paste it here to join the plan.", tableName: "SharedPlans", comment: "Join with an Invite Link instructions: what the sheet is for")
                .foregroundStyle(.secondary)
            TextField(
                String(localized: "Paste an invite link", table: "SharedPlans", comment: "Join with an Invite Link field placeholder"),
                text: $pastedText
            )
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .focused($isFieldFocused)
            .onSubmit { submit(pastedText) }
            .onChange(of: pastedText) { pasteIssue = false }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
            .accessibilityIdentifier("shared-plan-join-link-field")
            if pasteIssue {
                Text("This isn't a ComiNavi invite link.", tableName: "SharedPlans", comment: "Join with an Invite Link: the text is not an invite link")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("shared-plan-join-issue")
            }
            PasteButton(payloadType: String.self) { strings in
                guard let text = strings.first else { return }
                Task { @MainActor in
                    pastedText = text
                    submit(text)
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .padding(.top, 4)
        }
    }

    private func submit(_ text: String) {
        guard let url = SharedPlanInvitationLink.url(fromPastedText: text),
              invitationInbox.receive(url: url)
        else {
            pasteIssue = true
            hapticFeedback?.play(.error)
            return
        }
        ownsInvitation = true
        isFieldFocused = false
        // The inbox could not keep the link (Keychain error).
        phase = invitationInbox.pending == nil ? .couldNotCheck : .loading
        previewAttempt += 1
    }

    // MARK: Plan

    private func planContent(_ preview: SharedPlanInvitationPreview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A plan for C\(preview.comiketNo)", tableName: "SharedPlans", comment: "Join sheet line above the plan name; the argument is the Comiket number")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(verbatim: preview.planName)
                .font(.title2.bold())
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shared-plan-join-plan-name")
            if let profile = signedInProfile {
                HStack(spacing: 12) {
                    AuthenticatedProfileAvatar(url: profile.avatarURL, size: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: profile.displayName)
                        Text("Your name in the plan", tableName: "SharedPlans", comment: "Join sheet: under your name and picture")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                .accessibilityElement(children: .combine)
                .padding(.top, 16)
                Text("Everyone in the plan can see what you want and edit the list.", tableName: "SharedPlans", comment: "Join sheet footer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
            } else {
                Text("Sign in to join. The plan shows your name and picture to the people in it.", tableName: "SharedPlans", comment: "Join sheet when signed out")
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
            if let joinIssue {
                Text(verbatim: joinIssue)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    .accessibilityIdentifier("shared-plan-join-issue")
            }
        }
    }

    private func message(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: detail)
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("shared-plan-join-message")
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 4) {
            switch phase {
            case .paste:
                // Paste checks the link at once; typed text needs this.
                SharedPlanPrimaryButton(
                    title: String(localized: "Continue", table: "SharedPlans", comment: "Join with an Invite Link: check the typed link"),
                    isEnabled: !pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    submit(pastedText)
                }
                secondaryButton(Text("Cancel", tableName: "SharedPlans", comment: "Button"))
            case .loading:
                SharedPlanPrimaryButton(
                    title: String(localized: "Join", table: "SharedPlans", comment: "Join sheet primary button"),
                    isEnabled: false
                ) {}
                notNowButton
            case let .ready(preview):
                if signedInProfile != nil {
                    SharedPlanPrimaryButton(
                        title: isJoining
                            ? String(localized: "Joining…", table: "SharedPlans", comment: "Join sheet primary button while joining")
                            : String(localized: "Join", table: "SharedPlans", comment: "Join sheet primary button"),
                        isEnabled: !isJoining
                    ) {
                        join(preview)
                    }
                } else {
                    SharedPlanPrimaryButton(
                        title: String(localized: "Sign In to Join", table: "SharedPlans", comment: "Join sheet primary button when signed out")
                    ) {
                        keepsInvitation = true
                        dismiss()
                        onSignIn()
                    }
                }
                notNowButton
                    .disabled(isJoining)
            case .unavailable:
                SharedPlanPrimaryButton(
                    title: String(localized: "OK", table: "SharedPlans", comment: "Button")
                ) {
                    declined = true
                    dismiss()
                }
            case .couldNotCheck:
                SharedPlanPrimaryButton(
                    title: String(localized: "Try Again", table: "SharedPlans", comment: "Button")
                ) {
                    previewAttempt += 1
                }
                notNowButton
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var notNowButton: some View {
        secondaryButton(Text("Not Now", tableName: "SharedPlans", comment: "Button: leave without joining"))
    }

    private func secondaryButton(_ title: Text) -> some View {
        Button {
            declined = true
            dismiss()
        } label: {
            title
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.sharedPlanAccentText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shared-plan-join-not-now")
    }

    // MARK: Actions

    private func loadPreview() async {
        guard let token else { return }
        do {
            let preview = try await AppData.sharedPlanRemote.previewInvitation(token: token)
            guard stillShows(token) else { return }
            guard preview.expiresAt > .now else {
                invitationInbox.removePersistedCapability(token: token)
                phase = .unavailable
                return
            }
            var isMember = false
            if let profile = signedInProfile {
                isMember = await AppData.sharedPlanStore(for: profile.id).isMember(ofPlan: preview.planID)
            }
            // Reading the device can take a moment, and another link can
            // arrive in it. This answer is for the link it asked about.
            guard stillShows(token) else { return }
            if isMember {
                // Already in the plan: it opens instead (§5.15).
                invitationInbox.consume(token: token)
                keepsInvitation = true
                router.open(.plan(id: preview.planID, joinedName: nil))
                dismiss()
                return
            }
            phase = .ready(preview)
        } catch {
            guard !SharedPlanErrorHandling.isCancellation(error), stillShows(token) else { return }
            if SharedPlanInvitationFailurePolicy.consumesRouteCapability(after: error) {
                invitationInbox.removePersistedCapability(token: token)
                phase = .unavailable
            } else {
                phase = .couldNotCheck
            }
        }
    }

    /// The sheet still shows this link, and the check that asked was not
    /// replaced. A link that arrives while the sheet is open takes it over.
    private func stillShows(_ token: String) -> Bool {
        !Task.isCancelled && self.token == token
    }

    private func join(_ preview: SharedPlanInvitationPreview) {
        guard let profile = signedInProfile, let token, !isJoining else { return }
        isJoining = true
        joinIssue = nil
        Task {
            defer { isJoining = false }
            do {
                let store = AppData.sharedPlanStore(for: profile.id)
                let outcome = try await store.joinPlan(token: token)
                // Another link took the sheet while this one was sent. The
                // answer is not about the link on screen, so it changes
                // nothing there. A plan that was joined is in the list; a
                // refusal is said by the Shared Plans tab.
                guard self.token == token else {
                    if case let .refused(refusal) = outcome { store.reportJoinRefusalLater(refusal) }
                    return
                }
                switch outcome {
                case let .joined(planID):
                    invitationInbox.consume(token: token)
                    keepsInvitation = true
                    hapticFeedback?.play(.completion)
                    router.open(.plan(id: planID, joinedName: preview.planName))
                    dismiss()
                case .waiting:
                    // The store's outbox keeps its own protected copy now,
                    // and sends the request when the connection returns.
                    invitationInbox.consume(token: token)
                    keepsInvitation = true
                    hapticFeedback?.play(.completion)
                    dismiss()
                    // After the sheet has closed, or the toast closes with it.
                    SharedPlanPresentationGate.whenClear {
                        AppToast.showSuccess(
                            String(localized: "You join the plan when you're back online", table: "SharedPlans", comment: "Toast after Join when the request waits for the network"),
                            subtitle: nil
                        )
                    }
                case .refused(.linkUnavailable):
                    // The link stopped working after the sheet checked it.
                    invitationInbox.removePersistedCapability(token: token)
                    phase = .unavailable
                    hapticFeedback?.play(.error)
                case let .refused(refusal):
                    if refusal == .removed {
                        // Only the owner can add you back; the link never can.
                        invitationInbox.removePersistedCapability(token: token)
                    }
                    joinIssue = refusal.message
                    hapticFeedback?.play(.error)
                }
            } catch {
                guard !SharedPlanErrorHandling.isCancellation(error), self.token == token else { return }
                joinIssue = error.localizedDescription
                hapticFeedback?.play(.error)
            }
        }
    }
}

private extension SharedPlanInvitationPreview {
    /// The loading layout's text, redacted.
    static let placeholder = SharedPlanInvitationPreview(
        planID: "",
        planName: "Summer run",
        comiketNo: 104,
        expiresAt: .distantFuture
    )
}
