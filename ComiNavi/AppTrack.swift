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
        SentrySDK.addBreadcrumb(userIntentBreadcrumb(intent, data: data))

        let event = userIntentPostHogEvent(intent, data: data)
        PostHogSDK.shared.capture(event.name, properties: event.properties)
    }

    static func userIntentBreadcrumb(
        _ intent: UserIntent,
        data: [String: Any] = [:]
    ) -> Breadcrumb {
        let breadcrumb = Breadcrumb()
        breadcrumb.type = "user"
        breadcrumb.level = .info
        breadcrumb.category = intent.category
        breadcrumb.message = intent.rawValue
        if !data.isEmpty {
            breadcrumb.data = data
        }
        return breadcrumb
    }

    static func userIntentPostHogEvent(
        _ intent: UserIntent,
        data: [String: Any] = [:]
    ) -> (name: String, properties: [String: Any]) {
        var properties = data
        properties["intent_category"] = intent.category
        return (intent.rawValue, properties)
    }

    static func user(_ user: User?) {
        let publicUserID = MainActor.assumeIsolated {
            AppData.profileStore.profile?.id
        }
        syncIdentity(publicUserID: publicUserID, legacyUser: user)
    }

    static func syncIdentity(publicUserID: String?, legacyUser: User?) {
        identityCoordinator.sync(
            publicUserID: publicUserID,
            legacyUserID: legacyUser?.userId.map(String.init),
            onSentryUser: { userID in
                SentrySDK.configureScope { scope in
                    if let userID {
                        scope.setUser(Sentry.User(userId: userID))
                    } else {
                        scope.setUser(nil)
                    }
                }
            },
            onPostHogIdentify: { userID in
                PostHogSDK.shared.identify(userID)
            },
            onPostHogReset: {
                PostHogSDK.shared.reset()
            }
        )
    }

    private static let identityCoordinator = AppTrackIdentityCoordinator()
}

/// Synchronizes analytics identity with the backend public user ID (falling back
/// to the legacy Circle.ms ID only when present), without sending nickname PII
/// and without resetting anonymous PostHog sessions on cold launch.
final class AppTrackIdentityCoordinator: @unchecked Sendable {
    static let hasIdentifiedSessionKey = "cominavi.analytics.hasIdentifiedSession"

    private let defaults: UserDefaults
    private var lastIdentifiedID: String?
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func sync(
        publicUserID: String?,
        legacyUserID: String?,
        onSentryUser: (String?) -> Void,
        onPostHogIdentify: (String) -> Void,
        onPostHogReset: () -> Void
    ) {
        let resolvedID: String? = [publicUserID, legacyUserID]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

        let (shouldIdentify, shouldReset): (Bool, Bool) = lock.withLock {
            if let resolvedID {
                let identify = lastIdentifiedID != resolvedID
                if identify {
                    lastIdentifiedID = resolvedID
                    defaults.set(true, forKey: Self.hasIdentifiedSessionKey)
                }
                return (identify, false)
            } else {
                let hadSession = defaults.bool(forKey: Self.hasIdentifiedSessionKey)
                lastIdentifiedID = nil
                if hadSession {
                    defaults.set(false, forKey: Self.hasIdentifiedSessionKey)
                }
                return (false, hadSession)
            }
        }

        onSentryUser(resolvedID)
        if let resolvedID, shouldIdentify {
            onPostHogIdentify(resolvedID)
        } else if shouldReset {
            onPostHogReset()
        }
    }
}
