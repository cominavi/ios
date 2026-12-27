//
//  AppTrack.swift
//  ComiNavi
//
//  Created by Galvin Gao on 10/6/24.
//

import Foundation
import PostHog
import Sentry

enum AppTrack {
    enum UserIntent: String, CaseIterable, Sendable {
        case favoriteAdded = "favorite.add"
        case favoriteRemoved = "favorite.remove"
        case favoriteColorChanged = "favorite.color_change"
        case favoritesImported = "favorite.import"
        case favoriteRecoveryDiscarded = "favorite.recovery_discard"
        case followingImportStarted = "following_import.start"

        case authenticationStarted = "authentication.start"
        case identityLinkStarted = "authentication.identity_link"
        case signOutStarted = "authentication.sign_out"
        case accountDeletionRequested = "profile.account_delete"
        case profileUpdated = "profile.update"
        case eventReminderChanged = "reminder.change"

        case sharedPlanCreated = "shared_plan.create"
        case sharedPlanRenamed = "shared_plan.rename"
        case sharedPlanArchived = "shared_plan.archive"
        case sharedPlanReopened = "shared_plan.reopen"
        case sharedPlanInvitationAccepted = "shared_plan.invitation_accept"
        case sharedPlanMemberRevoked = "shared_plan.member_revoke"
        case sharedPlanMemberReinstated = "shared_plan.member_reinstate"
        case sharedPlanOwnershipTransferred = "shared_plan.ownership_transfer"
        case sharedPlanInvitationCreated = "shared_plan.invitation_create"
        case sharedPlanInvitationRevoked = "shared_plan.invitation_revoke"
        case sharedPlanFavoritesImported = "shared_plan.favorites_import"
        case sharedPlanCircleAdded = "shared_plan.circle_add"
        case sharedPlanCircleRemoved = "shared_plan.circle_remove"
        case sharedPlanMemoUpdated = "shared_plan.memo_update"
        case sharedPlanPurchaseNeedCreated = "shared_plan.purchase_need_create"
        case sharedPlanPurchaseNeedDeleted = "shared_plan.purchase_need_delete"
        case sharedPlanWantedQuantityUpdated = "shared_plan.wanted_quantity_update"
        case sharedPlanPurchaseProgressUpdated = "shared_plan.purchase_progress_update"
        case sharedPlanBuyerAllocationUpdated = "shared_plan.buyer_allocation_update"
        case sharedPlanFulfilledQuantityUpdated = "shared_plan.fulfilled_quantity_update"
        case sharedPlanCommunicationUpdated = "shared_plan.communication_update"
        case sharedPlanConflictResolved = "shared_plan.conflict_resolve"
        case sharedPlanUnsyncedContentDiscarded = "shared_plan.unsynced_content_discard"
        case sharedPlanUnsyncedContentRebased = "shared_plan.unsynced_content_rebase"
        case sharedPlanMetadataRetry = "shared_plan.metadata_retry"
        case sharedPlanMetadataDiscarded = "shared_plan.metadata_discard"

        var category: String {
            switch self {
            case .favoriteAdded,
                 .favoriteRemoved,
                 .favoriteColorChanged,
                 .favoritesImported,
                 .favoriteRecoveryDiscarded:
                "user.favorite"
            case .followingImportStarted:
                "user.following_import"
            case .authenticationStarted, .identityLinkStarted, .signOutStarted:
                "user.authentication"
            case .accountDeletionRequested, .profileUpdated:
                "user.profile"
            case .eventReminderChanged:
                "user.reminder"
            case .sharedPlanCreated,
                 .sharedPlanRenamed,
                 .sharedPlanArchived,
                 .sharedPlanReopened,
                 .sharedPlanInvitationAccepted,
                 .sharedPlanMemberRevoked,
                 .sharedPlanMemberReinstated,
                 .sharedPlanOwnershipTransferred,
                 .sharedPlanInvitationCreated,
                 .sharedPlanInvitationRevoked,
                 .sharedPlanFavoritesImported,
                 .sharedPlanCircleAdded,
                 .sharedPlanCircleRemoved,
                 .sharedPlanMemoUpdated,
                 .sharedPlanPurchaseNeedCreated,
                 .sharedPlanPurchaseNeedDeleted,
                 .sharedPlanWantedQuantityUpdated,
                 .sharedPlanPurchaseProgressUpdated,
                 .sharedPlanBuyerAllocationUpdated,
                 .sharedPlanFulfilledQuantityUpdated,
                 .sharedPlanCommunicationUpdated,
                 .sharedPlanConflictResolved,
                 .sharedPlanUnsyncedContentDiscarded,
                 .sharedPlanUnsyncedContentRebased,
                 .sharedPlanMetadataRetry,
                 .sharedPlanMetadataDiscarded:
                "user.shared_plan"
            }
        }
    }

    static func userIntent(_ intent: UserIntent, data: [String: Any] = [:]) {
        let event = userIntentPostHogEvent(intent, data: data)
        SentrySDK.addBreadcrumb(userIntentBreadcrumb(intent, data: data))
        PostHogSDK.shared.capture(event.name, properties: event.properties)
    }

    static func userIntentBreadcrumb(_ intent: UserIntent, data: [String: Any] = [:]) -> Breadcrumb {
        let crumb = Breadcrumb(level: .info, category: intent.category)
        crumb.type = "user"
        crumb.message = intent.rawValue
        crumb.data = safeProperties(intent, data: data, analytics: false)
        return crumb
    }

    static func userIntentPostHogEvent(
        _ intent: UserIntent, data: [String: Any] = [:]
    ) -> (name: String, properties: [String: Any]) {
        var fields = safeProperties(intent, data: data, analytics: true)
        fields["intent_category"] = intent.category
        return (intent.rawValue, fields)
    }

    private static func safeProperties(
        _ intent: UserIntent, data: [String: Any], analytics: Bool
    ) -> [String: Any] {
        let telemetry = Telemetry.shared
        var fields = telemetry.properties(telemetry.current)
        func copy(_ key: String, _ allowed: Set<String>) {
            if let value = data[key] as? String, allowed.contains(value) { fields[key] = value }
        }
        if let number = (data["comiket_no"] ?? data["event_number"]) as? Int,
           (1...10000).contains(number) { fields["comiket_no"] = number }
        switch intent {
        case .authenticationStarted, .identityLinkStarted:
            copy("provider", ["apple", "google", "circlems"])
            copy("entry_context", ["special", "invitation"])
            copy("trigger", ["manual", "resume"])
        case .favoriteAdded, .favoriteRemoved, .favoriteColorChanged, .favoritesImported:
            copy("source", ["circle_detail", "following_import", "map"])
            if analytics, let color = data["color"] as? Int, (0...20).contains(color) {
                fields["color"] = color
            }
        case .profileUpdated:
            copy("avatar_action", ["unchanged", "replaced", "removed"])
            fields["display_name_changed"] = data["display_name_changed"] as? Bool
        case .eventReminderChanged:
            copy("kind", Set(ComiketReminderKind.allCases.map(\.rawValue)))
            fields["enabled"] = data["enabled"] as? Bool
        case .signOutStarted:
            copy("reason", ["catalog_error_reset"])
        default: break
        }
        if intent.category == "user.favorite" || intent.category == "user.shared_plan" {
            for key in ["circle_count", "change_count"] {
                if let count = data[key] as? Int, count >= 0 { fields[key] = count }
            }
        }
        return fields
    }

    @MainActor static func resume() {
        let store = AppData.profileStore
        if let id = store.profile?.id, store.isIdentityVerified {
            syncIdentity(publicUserID: id)
        }
    }

    @MainActor static func syncIdentity(publicUserID: String?, restoring: Bool = false) {
        identityCoordinator.sync(
            publicUserID: publicUserID, legacyUserID: nil, restoring: restoring,
            persistedID: PostHogSDK.shared.getDistinctId(),
            onSentryUser: { id in
                SentrySDK.configureScope { scope in
                    scope.setUser(id.map { Sentry.User(userId: $0) })
                }
            },
            onPostHogIdentify: { PostHogSDK.shared.identify($0) },
            onPostHogReset: {
                Telemetry.shared.changeAccount()
                ImageObservations.shared.flush(discard: true)
                SentrySDK.configureScope { $0.clearBreadcrumbs() }
                PostHogSDK.shared.reset()
                Telemetry.shared.foreground()
            }
        )
    }

    private static let identityCoordinator = AppTrackIdentityCoordinator()
}

/// Only backend account IDs identify a person. The legacy ID parameter is
/// deliberately ignored while older call sites and tests migrate.
final class AppTrackIdentityCoordinator: @unchecked Sendable {
    static let hasIdentifiedSessionKey = "cominavi.analytics.hasIdentifiedSession"
    private let defaults: UserDefaults
    private var lastIdentifiedID: String?
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func sync(
        publicUserID: String?, legacyUserID: String?, restoring: Bool = false,
        persistedID: String? = nil,
        onSentryUser: (String?) -> Void,
        onPostHogIdentify: (String) -> Void,
        onPostHogReset: () -> Void
    ) {
        let id = publicUserID?.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock {
            let identified = defaults.bool(forKey: Self.hasIdentifiedSessionKey)
            if let id, !id.isEmpty {
                let previous = lastIdentifiedID ?? (identified ? persistedID : nil)
                if let previous, previous != id { onPostHogReset() }
                onSentryUser(id)
                if lastIdentifiedID != id {
                    onPostHogIdentify(id)
                    lastIdentifiedID = id
                    defaults.set(true, forKey: Self.hasIdentifiedSessionKey)
                }
            } else if !restoring {
                onSentryUser(nil)
                if identified { onPostHogReset() }
                lastIdentifiedID = nil
                defaults.set(false, forKey: Self.hasIdentifiedSessionKey)
            }
        }
    }
}
