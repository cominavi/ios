import AuthenticationServices
import SwiftUI

/// Circle.ms: the link, its health, and copying favorites. Reached from
/// the Profile row "Copy Favorites to Circle.ms".
struct CirclemsLinkScreen: View {
    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    @StateObject private var linkViewModel = SignInViewModel()
    @State private var linkIssue: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        List {
            if let identity = circlemsIdentity, let userID = profileStore.profile?.id {
                linkedSections(identity: identity, copyStore: CirclemsCopyStore.shared(for: userID))
            } else {
                notLinkedSections
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text(verbatim: "Circle.ms"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var circlemsIdentity: CominaviProfileIdentity? {
        profileStore.profile?.identities.first { $0.provider == "circlems" }
    }

    private var isLinking: Bool { linkViewModel.state == .authenticating }

    // MARK: - Not linked

    @ViewBuilder
    private var notLinkedSections: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text("Link Circle.ms", tableName: "Profile")
                    .font(.title3.bold())
                Text("Linking lets you:", tableName: "Profile")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
        }

        Section {
            Label {
                Text("Copy your favorites to Circle.ms", tableName: "Profile")
            } icon: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            Label {
                Text("Bring Circle.ms favorites into a shared plan", tableName: "Profile")
            } icon: {
                Image(systemName: "person.2")
            }
        }

        Section {
            Button {
                link()
            } label: {
                HStack(spacing: Spacing.small) {
                    Text(isLinking
                        ? String(localized: "Linking…", table: "Profile")
                        : String(localized: "Link Circle.ms Account", table: "Profile"))
                    Spacer(minLength: 0)
                    if isLinking { ProgressView() }
                }
            }
            .disabled(isLinking || !profileStore.isIdentityVerified)
            .accessibilityIdentifier("profile-link-circlems")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                if let linkIssue {
                    Text(linkIssue).foregroundStyle(.red)
                }
                Text(
                    "You sign in on Circle.ms's own page. ComiNavi keeps the connection on its server and never shows your Circle.ms password to anyone.",
                    tableName: "Profile"
                )
            }
        }
    }

    // MARK: - Linked

    @ViewBuilder
    private func linkedSections(
        identity: CominaviProfileIdentity,
        copyStore: CirclemsCopyStore
    ) -> some View {
        let needsSignIn = copyStore.lastOutcome?.kind == .needsSignIn
        // Circle.ms refused the connection the service keeps, or could not
        // be reached to renew it; the service doesn't say which yet.
        let couldNotConnect = copyStore.lastOutcome?.reason == .circlemsConnection
        Section {
            LabeledContent {
                // One line, cut in the middle, until accessibility sizes,
                // where the whole address wraps.
                (identity.email.map(SignInAddress.text) ?? Text("Linked", tableName: "Profile"))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.middle)
            } label: {
                Text("Signed in as", tableName: "Profile")
            }
            LabeledContent {
                Text(needsSignIn
                    ? String(localized: "Needs sign-in again", table: "Profile")
                    : couldNotConnect
                    ? String(localized: "Couldn't connect", table: "Profile")
                    : String(localized: "Connected", table: "Profile"))
                    .foregroundStyle(needsSignIn || couldNotConnect ? Color.orange : Color.secondary)
            } label: {
                Text("Status", tableName: "Profile")
            }
            if needsSignIn || couldNotConnect {
                Button {
                    link(copyStore: copyStore)
                } label: {
                    HStack {
                        Text("Sign In Again", tableName: "Profile")
                        Spacer(minLength: 0)
                        if isLinking { ProgressView() }
                    }
                }
                .disabled(isLinking)
            }
        } header: {
            Text("Account", tableName: "Profile")
        } footer: {
            if let linkIssue {
                Text(linkIssue).foregroundStyle(.red)
            }
        }

        Section {
            LabeledContent {
                Text("Always saved", tableName: "Profile")
            } label: {
                Text(verbatim: "ComiNavi")
            }
            Toggle(isOn: Binding(
                get: { copyStore.isEnabled },
                set: { enabled in
                    copyStore.setEnabled(enabled)
                    if enabled, let dataSource = catalogLibrary.dataSource {
                        Task { await copyStore.copy(dataSource: dataSource) }
                    }
                }
            )) {
                Text("Copy to Circle.ms", tableName: "Profile")
            }
            .accessibilityIdentifier("profile-circlems-copy-toggle")
            // Copy Now comes before its result, as Back Up Now does in
            // iCloud Backup: the first result appears below the button
            // instead of pushing it down under the finger.
            Button {
                guard let dataSource = catalogLibrary.dataSource else { return }
                Task { await copyStore.copy(dataSource: dataSource) }
            } label: {
                HStack {
                    Text("Copy Now", tableName: "Profile")
                    Spacer(minLength: 0)
                    if copyStore.isCopying { ProgressView() }
                }
            }
            .disabled(copyStore.isCopying || needsSignIn || catalogLibrary.dataSource == nil)
            .accessibilityIdentifier("profile-circlems-copy-now")
            lastCopiedRow(copyStore)
        } header: {
            Text("Favorites", tableName: "Profile")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                if catalogLibrary.dataSource == nil {
                    Text("Open a Comiket catalog first.", tableName: "Profile")
                }
                Text(
                    "While this is on, favorites you change are copied a moment later, and again when you open ComiNavi.",
                    tableName: "Profile"
                )
                Text(
                    "Copying adds and updates favorites on Circle.ms. It never deletes favorites you made there.",
                    tableName: "Profile"
                )
            }
        }
    }

    @ViewBuilder
    private func lastCopiedRow(_ copyStore: CirclemsCopyStore) -> some View {
        if let outcome = copyStore.lastOutcome {
            // The value is the one-line summary. A failure's reason runs the
            // full width under it, from the leading edge like the rest of
            // the page, in secondary text: Status above carries the colour,
            // and every reason here is one to try again.
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                LabeledContent {
                    Text(Self.summary(of: outcome))
                } label: {
                    Text("Last copied", tableName: "Profile")
                }
                if outcome.kind != .copied, let message = outcome.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    static func summary(of outcome: CirclemsCopyStore.Outcome) -> String {
        let time = ProfileFormatting.relativeDayAndTime(outcome.date)
        switch outcome.kind {
        case .copied:
            return String(
                localized: "\(time) · \(outcome.addedCount) added, \(outcome.updatedCount) updated",
                table: "Profile"
            )
        case .failed, .needsSignIn:
            return String(localized: "Didn't finish · \(time)", table: "Profile")
        }
    }

    // MARK: - Linking

    private func link(copyStore: CirclemsCopyStore? = nil) {
        guard let userID = profileStore.profile?.id else { return }
        linkIssue = nil
        Task {
            do {
                _ = try await linkViewModel.linkCirclems(publicUserID: userID)
                copyStore?.clearSignInRequest()
                await profileStore.load()
            } catch {
                let value = error as NSError
                if value.code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    linkIssue = ProfileFailure.message(for: error, after: .linkCirclems)
                }
            }
        }
    }
}
