import Foundation
import Observation

/// Something that needs the person, shown on Needs Your Attention and
/// counted on the Profile tab.
enum AttentionItem: Hashable, Identifiable {
    /// A name or photo change that is not waiting for a connection but
    /// still has not been saved. `needsSignIn` means it waits for the
    /// person to sign in again, which is then the only fix.
    case profileChange(PendingProfileChange.Subject, needsSignIn: Bool)
    /// Favorite changes the service rejected for the open Comiket.
    case favoriteChanges(count: Int)
    case circlemsSignIn
    /// Notifications were never allowed while the person is in a plan:
    /// not asked yet, or, with `isOffInSettings`, turned off in the
    /// Settings app, which is then the only place to turn them back on.
    case notificationsOff(isOffInSettings: Bool)

    var id: String {
        switch self {
        case .profileChange(.name, _): "profile-name"
        case .profileChange(.photo, _): "profile-photo"
        case .favoriteChanges: "favorite-changes"
        case .circlemsSignIn: "circlems-sign-in"
        case .notificationsOff: "notifications-off"
        }
    }
}

struct AttentionInputs: Equatable {
    var unsentProfileSubjects: [PendingProfileChange.Subject] = []
    /// The session ended, so nothing in the queue goes out until the
    /// person signs in again.
    var profileChangesNeedSignIn = false
    var rejectedFavoriteChangeCount = 0
    var circlemsNeedsSignIn = false
    var notificationAuthorization: ProfileNotificationAuthorization?
    var isInActivePlan = false
    var notificationReminderDismissed = false
}

enum AttentionRules {
    static func items(_ inputs: AttentionInputs) -> [AttentionItem] {
        var items = inputs.unsentProfileSubjects.map {
            AttentionItem.profileChange($0, needsSignIn: inputs.profileChangesNeedSignIn)
        }
        if inputs.rejectedFavoriteChangeCount > 0 {
            items.append(.favoriteChanges(count: inputs.rejectedFavoriteChangeCount))
        }
        if inputs.circlemsNeedsSignIn {
            items.append(.circlemsSignIn)
        }
        // Notifications the person switched off for this iPhone in
        // Notification Settings are a choice, not a problem, so they are
        // not listed; the Notification Settings row says "Off".
        if inputs.isInActivePlan, !inputs.notificationReminderDismissed {
            switch inputs.notificationAuthorization {
            case .denied:
                items.append(.notificationsOff(isOffInSettings: true))
            case .notDetermined:
                items.append(.notificationsOff(isOffInSettings: false))
            case .authorized, nil:
                break
            }
        }
        return items
    }

    /// Up to `limit` circle names, one per line, then "and 2 more".
    static func circleList(_ names: [String], limit: Int = 3) -> String? {
        guard !names.isEmpty else { return nil }
        var lines = Array(names.prefix(limit))
        if names.count > limit {
            lines.append(String(localized: "and \(names.count - limit) more", table: "Profile"))
        }
        return lines.joined(separator: "\n")
    }
}

/// The live state behind Needs Your Attention. Most inputs are other
/// observable stores; the rejected favorite changes are loaded here.
@MainActor
@Observable
final class ProfileAttention {
    static let shared = ProfileAttention()

    private(set) var rejectedFavoriteChanges: [QuarantinedCanonicalFavoriteMutation] = []
    private(set) var rejectedCircleNames: [String] = []
    private(set) var rejectedEventNumber: Int?
    /// Changes when the person dismisses the notification reminder, so the
    /// pages that read the stored choice update.
    private var reminderDismissals = 0

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// "Don't Remind Me" is the account's choice: another account on this
    /// iPhone is still reminded.
    static func notificationReminderKey(publicUserID: String) -> String {
        AccountDefaults.key("attention.notifications-dismissed", publicUserID: publicUserID)
    }

    func isNotificationReminderDismissed(publicUserID: String) -> Bool {
        _ = reminderDismissals
        return defaults.bool(forKey: Self.notificationReminderKey(publicUserID: publicUserID))
    }

    var rejectedFavoriteChangeCount: Int {
        let circles = Set(rejectedFavoriteChanges.flatMap(\.affectedPublicCircleIDs))
        return circles.isEmpty ? rejectedFavoriteChanges.count : circles.count
    }

    func items(
        profileStore: CominaviProfileStore = AppData.profileStore,
        notifications: NotificationSettingsModel = .shared,
        sharedPlans: SharedPlanStore = AppData.sharedPlanStore
    ) -> [AttentionItem] {
        AttentionRules.items(inputs(profileStore: profileStore, notifications: notifications, sharedPlans: sharedPlans))
    }

    private func inputs(
        profileStore: CominaviProfileStore,
        notifications: NotificationSettingsModel,
        sharedPlans: SharedPlanStore
    ) -> AttentionInputs {
        let profile = profileStore.profile
        var inputs = AttentionInputs()
        Self.addUnsentProfileChanges(of: profileStore, to: &inputs)
        inputs.rejectedFavoriteChangeCount = rejectedFavoriteChangeCount
        if let profile, profile.identities.contains(where: { $0.provider == "circlems" }) {
            inputs.circlemsNeedsSignIn =
                CirclemsCopyStore.shared(for: profile.id).status(isLinked: true) == .needsSignIn
        }
        inputs.notificationAuthorization = notifications.authorization
        inputs.isInActivePlan = profile != nil && sharedPlans.plans.contains { $0.lifecycle == .active }
        inputs.notificationReminderDismissed = profile.map {
            isNotificationReminderDismissed(publicUserID: $0.id)
        } ?? false
        return inputs
    }

    /// The name and photo changes that need the person. A change that only
    /// waits for a connection, or is being sent, does not. A change that
    /// waits for sign-in does, even offline: no connection will send it.
    static func addUnsentProfileChanges(of profileStore: CominaviProfileStore, to inputs: inout AttentionInputs) {
        let needsSignIn = profileStore.requiresReauthentication
        guard profileStore.profile != nil, !profileStore.isSaving,
              needsSignIn || !profileStore.isWaitingForConnection
        else { return }
        inputs.unsentProfileSubjects = [.name, .photo].filter { profileStore.queue.latest($0) != nil }
        inputs.profileChangesNeedSignIn = needsSignIn
    }

    func dismissNotificationReminder(publicUserID: String) {
        defaults.set(true, forKey: Self.notificationReminderKey(publicUserID: publicUserID))
        reminderDismissals += 1
    }

    /// Loads the rejected favorite changes of the open Comiket and the names
    /// of the circles they touch.
    func refresh(dataSource: CirclemsDataSource?) async {
        guard let dataSource, let eventNumber = dataSource.loadedComiketNumber else {
            rejectedFavoriteChanges = []
            rejectedCircleNames = []
            rejectedEventNumber = nil
            return
        }
        guard let changes = try? await dataSource.userPlanStore
            .quarantinedCanonicalFavoriteMutations(eventNumber: eventNumber)
        else { return }
        rejectedFavoriteChanges = changes
        rejectedEventNumber = eventNumber
        let publicIDs = Array(Set(changes.flatMap(\.affectedPublicCircleIDs))).sorted()
        guard !publicIDs.isEmpty,
              let locations = try? await dataSource.mapCatalog.bookmarkLocations(publicCircleIDs: publicIDs)
        else {
            rejectedCircleNames = []
            return
        }
        let catalogIDs = Set(locations.map(\.catalogCircleID))
        let circles = await dataSource.getCircles()
        rejectedCircleNames = circles
            .filter { catalogIDs.contains($0.id) }
            .compactMap { $0.circleName?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func discardFavoriteChanges(dataSource: CirclemsDataSource?) async throws {
        guard let dataSource else { return }
        for change in rejectedFavoriteChanges {
            AppTrack.userIntent(
                .favoriteRecoveryDiscarded,
                data: ["event_number": change.mutation.eventNumber]
            )
            try await dataSource.userPlanStore.discardQuarantinedCanonicalFavoriteMutation(
                eventNumber: change.mutation.eventNumber,
                mutationID: change.mutation.mutationID
            )
        }
        await refresh(dataSource: dataSource)
    }
}
