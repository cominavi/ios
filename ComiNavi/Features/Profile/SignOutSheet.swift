import SwiftUI

/// Sign Out, asked in a small sheet sized to its content: who is signed in,
/// what stays in the account, what leaves this iPhone and any change that
/// would be lost, then one button. Signing out runs here, so its progress
/// and a failure show where it was asked.
struct SignOutSheet: View {
    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    /// Called once the session has ended; Account closes then.
    let onSignedOut: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @State private var isSigningOut = false
    @State private var issue: String?
    /// The header and the unsent count as they were when Sign Out was
    /// tapped. Signing out clears the profile store; the sheet keeps
    /// showing these while it slides away, and lets go of them if signing
    /// out fails.
    @State private var held: Held?

    private struct Held {
        var avatar: ProfileAvatar.Snapshot
        var displayName: String?
        var pendingChangeCount: Int
    }

    private var displayName: String? { held.map(\.displayName) ?? profileStore.displayName }
    private var pendingChangeCount: Int { held?.pendingChangeCount ?? profileStore.pendingChangeCount }
    /// The content, the bars around it with the safe areas, and the
    /// bottom safe area alone; measured, because text size and language
    /// change all three.
    @State private var contentHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    @State private var bottomSafeArea: CGFloat = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxLarge) {
                    header
                    consequences
                }
                .readableWidth(ReadableWidth.form)
                .padding(.horizontal, Spacing.screenGutter)
                .padding(.bottom, Spacing.large)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                chromeHeight = height
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeButton
                        .disabled(isSigningOut)
                        .accessibilityIdentifier("profile-sign-out-close")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeArea = $0 }
        .presentationDetents(detents)
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .interactiveDismissDisabled(isSigningOut)
    }

    /// As tall as the content once it is measured; the system keeps a
    /// sheet within the screen, and the page scrolls when it is taller. A
    /// `.height` detent leaves out the bottom safe area, which the sheet
    /// then adds below it, while the scroll view's insets count it.
    private var detents: Set<PresentationDetent> {
        guard contentHeight > 0, chromeHeight > 0 else { return [.medium] }
        return [.height((contentHeight + chromeHeight - bottomSafeArea).rounded(.up))]
    }

    // MARK: - Content

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            ProfileAvatar(profileStore: profileStore, size: 56, held: held?.avatar)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                // A phrase title: Japanese marks its break, so the sheet
                // never leaves "か？" alone on the second line (#110).
                PhraseText(String(localized: "Sign out of ComiNavi?", table: "Profile"))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if let name = displayName, !name.isEmpty {
                    Text("Signed in as \(name)", tableName: "Profile")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            .wrapsFully()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The device the copies are on, named as the person knows it
    /// (cominavi/cominavi#110 PA24).
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var consequences: some View {
        VStack(alignment: .leading, spacing: 0) {
            SignOutRow(
                systemImage: "checkmark.icloud",
                tint: .green,
                title: Text("Your plans and favorites stay in your account", tableName: "Profile"),
                detail: Text("Sign in again, here or on another device, to pick up where you left off.", tableName: "Profile")
            )
            SignOutDivider()
            // The service ends every session of the account when the logout arrives.
            SignOutRow(
                systemImage: "ipad.and.iphone",
                tint: .secondary,
                title: Text("You'll be signed out on all your devices", tableName: "Profile")
            )
            .accessibilityIdentifier("profile-sign-out-all-devices")
            SignOutDivider()
            SignOutRow(
                systemImage: Self.isPad ? "ipad" : "iphone",
                tint: .secondary,
                title: Self.isPad
                    ? Text("Copies on this iPad are removed", tableName: "Profile")
                    : Text("Copies on this iPhone are removed", tableName: "Profile")
            )
            let unsent = pendingChangeCount
            if unsent > 0 {
                SignOutDivider()
                SignOutRow(
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    title: Text("\(unsent) changes haven't reached ComiNavi yet. Signing out loses them.", tableName: "Profile")
                )
                .accessibilityIdentifier("profile-sign-out-unsent")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.card, padding: 0)
    }

    // MARK: - Sign out

    private var bottomBar: some View {
        VStack(spacing: Spacing.small) {
            Button(role: .destructive) {
                signOut()
            } label: {
                HStack(spacing: Spacing.small) {
                    if isSigningOut {
                        ProgressView()
                            .tint(.red)
                        Text("Signing Out…", tableName: "Profile")
                    } else if issue != nil {
                        Text("Try Again", tableName: "Profile")
                    } else {
                        Text("Sign Out", tableName: "Profile")
                    }
                }
            }
            .buttonStyle(ActionButtonStyle(role: .destructive, size: .large))
            .disabled(isSigningOut)
            .accessibilityIdentifier("profile-sign-out-confirm")
            if let issue {
                Text(issue)
                    .font(.meta)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .wrapsFully()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("profile-sign-out-issue")
            }
        }
        .readableWidth(ReadableWidth.form)
        .padding(.horizontal, Spacing.screenGutter)
        .padding(.top, Spacing.small)
        .padding(.bottom, Spacing.small)
        .background(Color(uiColor: .systemGroupedBackground))
        .animation(.easeOut(duration: 0.2), value: issue)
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

    private func signOut() {
        guard !isSigningOut else { return }
        held = Held(
            avatar: ProfileAvatar.Snapshot(profileStore),
            displayName: profileStore.displayName,
            pendingChangeCount: profileStore.pendingChangeCount
        )
        isSigningOut = true
        issue = nil
        Task {
            do {
                try await ProfileSessionActions.signOut(catalogLibrary: catalogLibrary)
                // The sheet is closing: it keeps saying "Signing Out…" and
                // the held header until it is off screen.
                onSignedOut()
            } catch {
                issue = ProfileFailure.message(for: error, after: .signOut)
                isSigningOut = false
                held = nil
                hapticFeedback?.play(.error)
            }
        }
    }
}

// MARK: - Parts

/// One consequence of signing out: a glyph on the first line, the title and
/// an optional line under it.
private struct SignOutRow: View {
    let systemImage: String
    let tint: Color
    let title: Text
    var detail: Text?

    /// The glyph column, scaled with the text, so every row's text starts
    /// at one x.
    @ScaledMetric(relativeTo: .body) private var glyphWidth = SignOutRow.glyphWidth

    static let glyphWidth: CGFloat = 28

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(tint)
                .frame(width: glyphWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                title
                    .font(.body)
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
private struct SignOutDivider: View {
    @ScaledMetric(relativeTo: .body) private var glyphWidth = SignOutRow.glyphWidth

    var body: some View {
        Divider()
            .padding(.leading, Spacing.cardPadding + glyphWidth + Spacing.medium)
    }
}
