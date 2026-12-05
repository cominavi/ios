import SwiftUI

/// Delete Account: one sheet that says in plain words what is deleted, what
/// happens to the plans other people are in, and what stays, and ends in a
/// control that deletes only when held. The deletion request and the local
/// cleanup follow AGENTS: the request is durable before it is sent, and
/// caches are cleared only after the service accepted it.
struct AccountDeletionScreen: View {
    let profileStore: CominaviProfileStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @State private var planCheck = AccountDeletionImpact.PlanCheck.checking
    @State private var isDeleting = false
    @State private var issue: String?
    /// Set when the person lets go of the delete control before it fills.
    @State private var showsHoldHint = false
    /// Whether the page's title has scrolled under the bar.
    @State private var showsBarTitle = false

    /// How far the page scrolls before the bar shows the title: about where
    /// the large title's baseline passes under the bar.
    private static let barTitleThreshold: CGFloat = 110

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                    header
                    plansSection
                    deletedSection
                    staysSection
                }
                .readableWidth(ReadableWidth.form)
                .padding(.horizontal, Spacing.screenGutter)
                .padding(.top, Spacing.small)
                .padding(.bottom, Spacing.xxLarge)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            // The page's own title scrolls away; then the bar takes it, as a
            // large title hands over to an inline one.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > Self.barTitleThreshold
            } action: { _, isPastTitle in
                withAnimation(.easeOut(duration: 0.15)) { showsBarTitle = isPastTitle }
            }
            .modifier(ScrollEdges(isTopHard: showsBarTitle))
            .profileBottomBar { bottomBar }
            .navigationTitle(Text("Delete Account", tableName: "Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeButton
                        .disabled(isDeleting)
                        .accessibilityIdentifier("profile-delete-account-close")
                }
                ToolbarItem(placement: .principal) {
                    Text("Delete Account", tableName: "Profile")
                        .font(.headline)
                        .opacity(showsBarTitle ? 1 : 0)
                        .accessibilityHidden(!showsBarTitle)
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isDeleting)
        .task { await loadOwnedPlans() }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            Image(systemName: "person.crop.circle.badge.xmark")
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.small) {
                Text("Delete Account", tableName: "Profile")
                    .font(.focusedSurfaceTitle)
                    .accessibilityAddTraits(.isHeader)
                Text("Your account and what's saved in it are removed from ComiNavi. This can't be undone.", tableName: "Profile")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .wrapsFully()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - What's deleted

    private var deletedSection: some View {
        DeletionSection(title: Text("What's deleted", tableName: "Profile")) {
            DeletionRow(
                systemImage: "person.crop.circle",
                tint: .red,
                title: Text("Your ComiNavi account and profile", tableName: "Profile"),
                detail: Text("Your name, photo and ways to sign in", tableName: "Profile")
            )
            DeletionDivider()
            DeletionRow(
                systemImage: "star",
                tint: .red,
                title: Text("Your favorites saved to ComiNavi", tableName: "Profile")
            )
            DeletionDivider()
            DeletionRow(
                systemImage: "checklist",
                tint: .red,
                title: Text("Plans you own, archived ones included", tableName: "Profile"),
                detail: Text("They're deleted for everyone in them.", tableName: "Profile")
            )
            DeletionDivider()
            DeletionRow(
                systemImage: "rectangle.portrait.and.arrow.right",
                tint: .red,
                title: Text("Your place in plans you joined", tableName: "Profile"),
                detail: Text("Those plans go on without you.", tableName: "Profile")
            )
            DeletionDivider()
            DeletionRow(
                systemImage: "person.2",
                tint: .red,
                title: Text("Your Find Circles from X results", tableName: "Profile")
            )
        }
    }

    // MARK: - Plans you own

    private var plansSection: some View {
        DeletionSection(title: Text("Plans you own", tableName: "Profile")) {
            switch planCheck {
            case .checking:
                DeletionProgressRow(title: Text("Checking your plans…", tableName: "Profile"))
                    .accessibilityIdentifier("profile-delete-plans-checking")
            case .checked(let plans) where plans.isEmpty:
                DeletionRow(
                    systemImage: "checkmark.circle",
                    tint: .green,
                    title: Text("No plan ends for anyone else", tableName: "Profile")
                )
                .accessibilityIdentifier("profile-delete-plans-none")
            case .checked(let plans):
                endingPlans(plans)
            case .unavailable:
                DeletionRow(
                    systemImage: "exclamationmark.triangle",
                    tint: .orange,
                    title: Text("Plans you own end for everyone in them", tableName: "Profile"),
                    detail: Text(
                        "Your plans couldn't be checked just now. To keep one going, first make someone else its owner in Shared Plans.",
                        tableName: "Profile"
                    )
                )
            }
        }
    }

    private func endingPlans(_ plans: [AccountDeletionImpact.OwnedPlan]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DeletionRow(
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange,
                title: Text("\(plans.count) plans end for everyone in them", tableName: "Profile"),
                titleFont: .rowTitle,
                detail: plans.count == 1
                    ? Text("To keep it going, first make someone else its owner in Shared Plans.", tableName: "Profile")
                    : Text("To keep one going, first make someone else its owner in Shared Plans.", tableName: "Profile")
            )
            ForEach(plans) { plan in
                DeletionDivider()
                DeletionRow(
                    title: Text(verbatim: plan.name),
                    detail: plan.otherMemberCount.map {
                        Text("Shared with \($0) other people", tableName: "Profile")
                    } ?? Text("Members couldn't be loaded", tableName: "Profile")
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile-delete-plans-ending")
    }

    // MARK: - What stays

    private var staysSection: some View {
        DeletionSection(title: Text("What stays", tableName: "Profile")) {
            DeletionRow(
                systemImage: "arrow.triangle.2.circlepath",
                tint: .green,
                title: Text("Your Circle.ms account and its favorites", tableName: "Profile"),
                detail: Text("Circle.ms is a separate account.", tableName: "Profile")
            )
        }
    }

    // MARK: - Delete

    private var bottomBar: some View {
        VStack(spacing: Spacing.small) {
            if isDeleting {
                HStack(spacing: Spacing.small) {
                    ProgressView()
                        .tint(.red)
                    Text("Deleting…", tableName: "Profile")
                }
                .font(.largeControl)
                .foregroundStyle(Color.red)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background { DestructiveCapsule(progress: 1) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-delete-account-progress")
            } else if issue != nil {
                // The deletion was already confirmed and is kept until it is
                // sent, so trying again is a plain tap.
                Button(role: .destructive) {
                    delete()
                } label: {
                    Text("Try Again", tableName: "Profile")
                        .font(.largeControl)
                        .foregroundStyle(Color.red)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background { DestructiveCapsule() }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile-delete-account-retry")
            } else {
                HoldToConfirmButton(
                    title: Text("Hold to Delete Account", tableName: "Profile"),
                    accessibilityTitle: Text("Delete Account", tableName: "Profile"),
                    onConfirm: delete,
                    onReleaseEarly: { showsHoldHint = true }
                )
                .disabled(!planCheck.allowsDeletion)
                .accessibilityHint(Text("This can't be undone.", tableName: "Profile"))
                .accessibilityIdentifier("profile-delete-account-confirm")
            }
            caption
        }
        // At the largest text sizes the bar took 40% of the screen and left
        // half of it for the page it confirms; capped, it stays readable.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .modifier(OpaqueBottomBar())
    }

    /// One line under the control that changes its words but never its
    /// place, so the control does not move when it does.
    @ViewBuilder
    private var caption: some View {
        Group {
            if let issue {
                Text(issue)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("profile-delete-account-issue")
            } else if showsHoldHint, !isDeleting {
                Text("Keep holding until the button fills.", tableName: "Profile")
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("profile-delete-account-hold-hint")
            } else if !planCheck.allowsDeletion {
                Text("You can delete once your plans are checked.", tableName: "Profile")
                    .foregroundStyle(.secondary)
            } else {
                Text("This can't be undone.", tableName: "Profile")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.meta)
        .multilineTextAlignment(.center)
        .wrapsFully()
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: showsHoldHint)
    }

    @ViewBuilder
    private var closeButton: some View {
        if #available(iOS 26, *) {
            Button(role: .close) { dismiss() }
        } else {
            Button(role: .cancel) {
                dismiss()
            } label: {
                Text("Cancel", tableName: "Profile")
            }
        }
    }

    // MARK: - Actions

    private func loadOwnedPlans() async {
        guard let userID = profileStore.profile?.id, profileStore.isIdentityVerified else {
            planCheck = .unavailable
            return
        }
        let check = await AccountDeletionImpact.check(
            store: AppData.sharedPlanStore(for: userID),
            userID: userID
        )
        withAnimation(.easeOut(duration: 0.2)) { planCheck = check }
    }

    private func delete() {
        guard !isDeleting else { return }
        isDeleting = true
        issue = nil
        showsHoldHint = false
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

// MARK: - Parts

/// A titled card of the deletion sheet.
private struct DeletionSection<Content: View>: View {
    let title: Text
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            title
                .font(.rowTitle)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Spacing.xSmall)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(.card, padding: 0)
        }
    }
}

/// One thing the deletion removes or keeps: a glyph on the first line, the
/// title, and an optional line that says what it means. Without a glyph the
/// text still starts where the other rows' text does.
private struct DeletionRow: View {
    let systemImage: String?
    let tint: Color
    let title: Text
    let titleFont: Font
    let detail: Text?

    /// The glyph column, scaled with the text, so every row's text starts
    /// at one x.
    @ScaledMetric(relativeTo: .body) private var glyphWidth = DeletionRow.glyphWidth

    static let glyphWidth: CGFloat = 28

    init(
        systemImage: String? = nil,
        tint: Color = .secondary,
        title: Text,
        titleFont: Font = .body,
        detail: Text? = nil
    ) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.titleFont = titleFont
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.body)
                        .foregroundStyle(tint)
                } else {
                    // Keeps the first-line baseline for the empty column.
                    Text(verbatim: " ")
                        .font(.body)
                }
            }
            .frame(width: glyphWidth)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                title
                    .font(titleFont)
                if let detail {
                    detail
                        .font(.rowSubtitle)
                        .foregroundStyle(.secondary)
                }
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Spacing.medium)
        .padding(.horizontal, Spacing.cardPadding)
        .accessibilityElement(children: .combine)
    }
}

/// A separator that starts under the rows' text, as list separators do.
private struct DeletionDivider: View {
    @ScaledMetric(relativeTo: .body) private var glyphWidth = DeletionRow.glyphWidth

    var body: some View {
        Divider()
            .padding(.leading, Spacing.cardPadding + glyphWidth + Spacing.medium)
    }
}

/// On iOS 26 the bars over a scrolled page fade the content only softly, so
/// the cards' headings ran under the close button and blurred card text
/// showed behind the caption under the delete control. Once the page's
/// title has scrolled away the top edge is hard, which gives the bar a solid
/// backing; at the top it stays soft, so the sheet shows no bar slab over
/// nothing. The bottom edge is always hard: the bottom bar is always there.
/// iOS 18's bars do this by themselves.
private struct ScrollEdges: ViewModifier {
    let isTopHard: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectStyle(isTopHard ? .hard : .soft, for: .top)
                .scrollEdgeEffectStyle(.hard, for: .bottom)
        } else {
            content
        }
    }
}

/// On iOS 26 even the hard bottom edge let the cards' text ghost through
/// around the caption under the delete control. The bar is backed with the
/// page's own background, from the hard edge's line down to the bottom of
/// the screen, so the caption sits on a clean surface. iOS 18's bar is
/// already opaque.
private struct OpaqueBottomBar: ViewModifier {
    /// More than the bar's bottom padding and the largest home-indicator
    /// inset together.
    private static let overhang: CGFloat = 120

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.background {
                Color(uiColor: .systemGroupedBackground)
                    // `profileBottomBar` insets the bar by `Spacing.large`
                    // on iOS 26. The bar's area ends above the home
                    // indicator and ignoring the safe area does not reach
                    // past it there, so the backing runs on past the bottom
                    // of the sheet, which clips it.
                    .padding(.horizontal, -Spacing.large)
                    .padding(.bottom, -Self.overhang)
            }
        } else {
            content
        }
    }
}

/// A row that waits: the spinner in the glyph column, so the text starts
/// where every other row's text does and the row keeps a one-line row's
/// height when its result replaces it.
private struct DeletionProgressRow: View {
    let title: Text
    @ScaledMetric(relativeTo: .body) private var glyphWidth = DeletionRow.glyphWidth

    var body: some View {
        HStack(spacing: Spacing.medium) {
            ProgressView()
                .frame(width: glyphWidth)
            title
                .font(.body)
                .foregroundStyle(.secondary)
                .wrapsFully()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Spacing.medium)
        .padding(.horizontal, Spacing.cardPadding)
        .accessibilityElement(children: .combine)
    }
}
