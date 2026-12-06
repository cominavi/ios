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
    /// The fade above the delete bar, about one line of the page's body
    /// text at every text size. Read here, where the page's text size is,
    /// not inside the bar, whose text stops growing at accessibility2.
    @ScaledMetric(relativeTo: .body) private var barFadeHeight = BottomBarBacking.fadeHeight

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
                // The last card scrolls clear of the bar's fade (iOS 26).
                .padding(.bottom, BottomBarBacking.reach(fadeHeight: barFadeHeight))
            }
            .background(Color(uiColor: .systemGroupedBackground))
            // The page's own title scrolls away; then the bar takes it, as a
            // large title hands over to an inline one.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > Self.barTitleThreshold
            } action: { _, isPastTitle in
                withAnimation(.easeOut(duration: 0.15)) { showsBarTitle = isPastTitle }
            }
            .modifier(ScrollEdges(isPastTitle: showsBarTitle, fadeHeight: barFadeHeight))
            .profileBottomBar { bottomBar }
            .navigationTitle(Text("Delete Account", tableName: "Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A task sheet's Cancel place: closing is deciding not to
                // delete, and the decision itself is the hold at the bottom,
                // never in the bar (profile-v2 decision 64).
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(fallback: .cancel) { dismiss() }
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
        .modifier(BottomBarBacking(fadeHeight: barFadeHeight))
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
struct DeletionRow: View {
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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the glyph goes on its own line above the
    /// text, as rows in Settings do: beside it, the scaled column took about
    /// a third of the card and Japanese wrapped every four or five
    /// characters.
    static func placesGlyphAbove(_ size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    var body: some View {
        if Self.placesGlyphAbove(dynamicTypeSize) {
            VStack(alignment: .leading, spacing: Spacing.small) {
                if let systemImage {
                    glyph(systemImage)
                }
                text
            }
            .modifier(DeletionRowPadding())
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                Group {
                    if let systemImage {
                        glyph(systemImage)
                    } else {
                        // Keeps the first-line baseline for the empty column.
                        Text(verbatim: " ")
                            .font(.body)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: glyphWidth)

                text
            }
            .modifier(DeletionRowPadding())
        }
    }

    private func glyph(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.body)
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private var text: some View {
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
}

private struct DeletionRowPadding: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, Spacing.medium)
            .padding(.horizontal, Spacing.cardPadding)
            .accessibilityElement(children: .combine)
    }
}

/// A separator that starts under the rows' text, as list separators do:
/// after the glyph column, or at the card's padding once the glyph sits
/// above the text.
struct DeletionDivider: View {
    @ScaledMetric(relativeTo: .body) private var glyphWidth = DeletionRow.glyphWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Divider()
            .padding(.leading, Self.leadingInset(glyphWidth: glyphWidth, dynamicTypeSize: dynamicTypeSize))
    }

    static func leadingInset(glyphWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        DeletionRow.placesGlyphAbove(dynamicTypeSize)
            ? Spacing.cardPadding
            : Spacing.cardPadding + glyphWidth + Spacing.medium
    }
}

/// On iOS 26 the bars over a scrolled page only blur the content, so card
/// text ran on under the close button and the inline title, blurred but
/// readable, and at large text sizes as big ghosted letters. Once the page's
/// title has scrolled away the top bar is backed the way the delete bar is:
/// the page's own background, and under it a fade of one body line, so the
/// cards dissolve into the bar instead of showing through it or being cut
/// at its edge. At the top of the page the bar stays clear with the soft
/// edge, so the sheet shows no slab over nothing. The bottom edge effect is
/// hidden: its soft style blurred card text behind the caption under the
/// delete control, and its hard style cut the last visible row through its
/// glyphs. `BottomBarBacking` ends the page there instead. iOS 18's bars do
/// this by themselves.
private struct ScrollEdges: ViewModifier {
    let isPastTitle: Bool
    /// The fade under the top bar, the same scaled height as the one above
    /// the delete bar.
    let fadeHeight: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            let page = Color(uiColor: .systemGroupedBackground)
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(isPastTitle, for: .top)
                .scrollEdgeEffectHidden(true, for: .bottom)
                .toolbarBackground(page, for: .navigationBar)
                .toolbarBackgroundVisibility(isPastTitle ? .visible : .hidden, for: .navigationBar)
                .overlay(alignment: .top) {
                    LinearGradient(
                        stops: [
                            .init(color: page, location: 0),
                            .init(color: page.opacity(0.5), location: 0.6),
                            .init(color: page.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: fadeHeight)
                    .opacity(isPastTitle ? 1 : 0)
                    // The fade lies over the page: touches go through to it.
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
        } else {
            content
        }
    }
}

/// On iOS 26 the delete bar sits on the page's own background, from a short
/// fade above the capsule down to the bottom of the sheet: the cards
/// dissolve into the page before the control instead of being cut through a
/// line of text, and the caption sits on a clean surface. iOS 18's bar is
/// already opaque.
private struct BottomBarBacking: ViewModifier {
    /// The fade's height at the default text size, about one line of body
    /// text. The page scales it with its text (`@ScaledMetric`), so at every
    /// size the last visible line dissolves whole instead of being cut
    /// through its letters.
    static let fadeHeight: CGFloat = Spacing.xxLarge

    /// More than the bar's bottom padding and the largest home-indicator
    /// inset together.
    private static let overhang: CGFloat = 120

    /// A clear band of page between the fade and the capsule, so nothing
    /// half-faded touches the control.
    private static let clearBand: CGFloat = Spacing.small

    /// How far above the capsule the backing reaches. The page's bottom
    /// padding is this, so the last card scrolls fully clear of it.
    static func reach(fadeHeight: CGFloat) -> CGFloat {
        fadeHeight + clearBand
    }

    /// The fade's height at the page's text size.
    let fadeHeight: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.background {
                let page = Color(uiColor: .systemGroupedBackground)
                VStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: page.opacity(0), location: 0),
                            .init(color: page.opacity(0.5), location: 0.4),
                            .init(color: page, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: fadeHeight)
                    page
                }
                // `profileBottomBar` insets the bar by `Spacing.large` on
                // iOS 26. The bar's area ends above the home indicator and
                // ignoring the safe area does not reach past it there, so
                // the backing runs on past the bottom of the sheet, which
                // clips it.
                .padding(.top, -Self.reach(fadeHeight: fadeHeight))
                .padding(.horizontal, -Spacing.large)
                .padding(.bottom, -Self.overhang)
                // The fade lies over the page: touches go through to it.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}

/// A row that waits: the spinner in the glyph column, so the text starts
/// where every other row's text does and the row keeps a one-line row's
/// height when its result replaces it. At accessibility sizes the spinner
/// goes above the text, where the other rows put their glyph.
private struct DeletionProgressRow: View {
    let title: Text
    @ScaledMetric(relativeTo: .body) private var glyphWidth = DeletionRow.glyphWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = DeletionRow.placesGlyphAbove(dynamicTypeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
            : AnyLayout(HStackLayout(spacing: Spacing.medium))
        layout {
            ProgressView()
                .frame(width: DeletionRow.placesGlyphAbove(dynamicTypeSize) ? nil : glyphWidth)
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
