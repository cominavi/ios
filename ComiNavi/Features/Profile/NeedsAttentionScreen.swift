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
                Button(role: .destructive) {
                    discardingSubject = subject
                } label: {
                    Text("Discard Change…", tableName: "Profile")
                }
                // A dialog is a popover from the view that holds it, so each
                // comes from the button that asked for it.
                .confirmationDialog(
                    Text("Discard the unsent change?", tableName: "Profile"),
                    isPresented: Binding(
                        get: { discardingSubject == subject },
                        set: { if !$0 { discardingSubject = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    Button(role: .destructive) {
                        do throws(ProfileError) {
                            try profileStore.discardPendingChanges(subject)
                        } catch {
                            issue = ProfileFailure.message(for: error, after: .discardChanges)
                        }
                        discardingSubject = nil
                    } label: {
                        Text("Discard Change", tableName: "Profile")
                    }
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
                Button(role: .destructive) {
                    confirmsFavoriteDiscard = true
                } label: {
                    Text("Discard Changes…", tableName: "Profile")
                }
                .confirmationDialog(
                    Text("Discard these favorite changes?", tableName: "Profile"),
                    isPresented: $confirmsFavoriteDiscard,
                    titleVisibility: .visible
                ) {
                    Button(role: .destructive) {
                        Task {
                            do {
                                try await attention.discardFavoriteChanges(dataSource: catalogLibrary.dataSource)
                            } catch {
                                issue = ProfileFailure.message(for: error, after: .discardChanges)
                            }
                        }
                    } label: {
                        Text("Discard Changes", tableName: "Profile")
                    }
                } message: {
                    Text("Your favorites stay as ComiNavi last saved them.", tableName: "Profile")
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
