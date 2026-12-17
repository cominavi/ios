import SwiftUI
import UIKit

/// One section per thing that needs the person: what happened, what it
/// affects, and the actions as rows.
struct NeedsAttentionScreen: View {
    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    /// Presents the sign-in sheet from the Profile root.
    let onSignIn: () -> Void
    @State private var attention = ProfileAttention.shared
    @State private var notifications = NotificationSettingsModel.shared
    @State private var discardingSubject: PendingProfileChange.Subject?
    @State private var confirmsFavoriteDiscard = false
    @State private var issue: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var items: [AttentionItem] {
        attention.items(profileStore: profileStore, notifications: notifications)
    }

    private var eventName: String {
        catalogLibrary.selectedEvent?.shortName ?? "Comiket"
    }

    var body: some View {
        List {
            if let issue {
                Section {
                    Text(issue).foregroundStyle(.red)
                }
            }
            ForEach(items) { item in
                section(for: item)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("All set", tableName: "Profile")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                }
            }
        }
        .animation(.default, value: items)
        .navigationTitle(Text("Needs Your Attention", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await notifications.refresh()
            await attention.refresh(dataSource: catalogLibrary.dataSource)
        }
    }

    /// One identifier per change, so a test can tell the name's Discard
    /// from the photo's when both are listed.
    private static func discardIdentifier(for subject: PendingProfileChange.Subject) -> String {
        switch subject {
        case .name: "attention-discard-change-name"
        case .photo: "attention-discard-change-photo"
        }
    }

    private func setDiscarding(_ subject: PendingProfileChange.Subject?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { discardingSubject = subject }
    }

    private func setConfirmsFavoriteDiscard(_ confirms: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { confirmsFavoriteDiscard = confirms }
    }

    private func favoriteChangesText(count: Int) -> String {
        let changes = String(localized: "\(count) favorite changes", table: "Profile")
        let event = attention.rejectedEventNumber.map { "C\($0)" } ?? eventName
        return String(localized: "\(changes) for \(event) couldn't be saved.", table: "Profile")
    }

    @ViewBuilder
    private func section(for item: AttentionItem) -> some View {
        switch item {
        case .profileChange(let subject, let needsSignIn):
            Section {
                Text(subject == .name
                    ? String(localized: "Your new name hasn't been saved to ComiNavi yet.", table: "Profile")
                    : String(localized: "Your new photo hasn't been saved to ComiNavi yet.", table: "Profile"))
                // Nothing is sent without a session, so then signing in is
                // the fix; signing in sends the change.
                if needsSignIn {
                    Button(action: onSignIn) {
                        Text("Sign In Again", tableName: "Profile")
                    }
                } else {
                    Button {
                        Task { await profileStore.drainPendingChanges() }
                    } label: {
                        Text("Try Again", tableName: "Profile")
                    }
                    .disabled(profileStore.isSaving)
                }
                // The question takes the row's place, so the answer is
                // where the finger was and nothing covers the page.
                if discardingSubject == subject {
                    InlineConfirmation(
                        title: subject == .name
                            ? Text("Discard your new name?", tableName: "Profile")
                            : Text("Discard your new photo?", tableName: "Profile"),
                        message: subject == .name
                            ? Text("Your name stays as ComiNavi last saved it.", tableName: "Profile")
                            : Text("Your photo stays as ComiNavi last saved it.", tableName: "Profile"),
                        cancelTitle: Text("Cancel", tableName: "Profile"),
                        actionTitle: Text("Discard Change", tableName: "Profile"),
                        accessibilityIdentifier: Self.discardIdentifier(for: subject),
                        onCancel: { setDiscarding(nil) },
                        onConfirm: {
                            do throws(ProfileError) {
                                try profileStore.discardPendingChanges(subject)
                            } catch {
                                issue = ProfileFailure.message(for: error, after: .discardChanges)
                            }
                            setDiscarding(nil)
                        }
                    )
                    .padding(.vertical, Spacing.xSmall)
                } else {
                    Button(role: .destructive) {
                        setDiscarding(subject)
                    } label: {
                        Text("Discard Change…", tableName: "Profile")
                    }
                    .accessibilityIdentifier(Self.discardIdentifier(for: subject))
                }
            }
        case .favoriteChanges(let count):
            Section {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    Text(favoriteChangesText(count: count))
                    if let names = AttentionRules.circleList(attention.rejectedCircleNames) {
                        Text(names)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if confirmsFavoriteDiscard {
                    InlineConfirmation(
                        title: Text("Discard these favorite changes?", tableName: "Profile"),
                        message: Text("Your favorites stay as ComiNavi last saved them.", tableName: "Profile"),
                        cancelTitle: Text("Cancel", tableName: "Profile"),
                        actionTitle: Text("Discard Changes", tableName: "Profile"),
                        accessibilityIdentifier: "attention-discard-favorites",
                        onCancel: { setConfirmsFavoriteDiscard(false) },
                        onConfirm: {
                            setConfirmsFavoriteDiscard(false)
                            Task {
                                do {
                                    try await attention.discardFavoriteChanges(dataSource: catalogLibrary.dataSource)
                                } catch {
                                    issue = ProfileFailure.message(for: error, after: .discardChanges)
                                }
                            }
                        }
                    )
                    .padding(.vertical, Spacing.xSmall)
                } else {
                    Button(role: .destructive) {
                        setConfirmsFavoriteDiscard(true)
                    } label: {
                        Text("Discard Changes…", tableName: "Profile")
                    }
                    .accessibilityIdentifier("attention-discard-favorites")
                }
            } footer: {
                Text("Report a Problem in Profile sends the details to ComiNavi.", tableName: "Profile")
            }
        case .circlemsSignIn:
            Section {
                Text("Circle.ms asked you to sign in again. Copying favorites is paused.", tableName: "Profile")
                NavigationLink {
                    CirclemsLinkScreen(profileStore: profileStore, catalogLibrary: catalogLibrary)
                } label: {
                    Text("Sign In Again", tableName: "Profile")
                        .foregroundStyle(Color.accentColor)
                }
            }
        case .notificationsOff(let isOffInSettings):
            Section {
                // Never asked is an offer; "are off" is for someone who
                // switched them off in Settings.
                if isOffInSettings {
                    Text("Notifications are off, so you won't hear when friends buy your items.", tableName: "Profile")
                } else {
                    Text("Turn on notifications to hear when friends buy your items.", tableName: "Profile")
                }
                if isOffInSettings {
                    Button {
                        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    } label: {
                        Text("Open Settings", tableName: "Profile")
                    }
                } else {
                    Button {
                        Task { await notifications.turnOn() }
                    } label: {
                        Text("Turn On", tableName: "Profile")
                    }
                }
                // The way out is quieter than the fix. A list button draws
                // its label in the tint, so the tint is what changes.
                Button {
                    guard let userID = profileStore.profile?.id else { return }
                    attention.dismissNotificationReminder(publicUserID: userID)
                } label: {
                    Text("Don't Remind Me", tableName: "Profile")
                }
                .tint(.primary)
            }
        }
    }
}
