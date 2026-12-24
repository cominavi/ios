@testable import ComiNavi
import Foundation
import XCTest

@MainActor
final class SharedPlanManagementPresentationTests: XCTestCase {
    func testPrimaryPlanPreferenceIsLocalScopedAndRejectsArchivedPlans() throws {
        let suiteName = "SharedPlanPrimaryPlanPreferenceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preference = SharedPlanPrimaryPlanPreference(defaults: defaults)

        preference.setPlanID(planID, userID: userA, comiketNo: 108)

        XCTAssertEqual(preference.planID(userID: userA, comiketNo: 108), planID)
        XCTAssertNil(preference.planID(userID: userB, comiketNo: 108))
        XCTAssertNil(preference.planID(userID: userA, comiketNo: 109))
        XCTAssertEqual(
            SharedPlanPrimaryPlanPreference.validPlanID(planID, among: [makePlan()]),
            planID
        )

        var archived = makePlan()
        archived.lifecycle = .archived
        XCTAssertNil(
            SharedPlanPrimaryPlanPreference.validPlanID(planID, among: [archived])
        )

        preference.setPlanID(nil, userID: userA, comiketNo: 108)
        XCTAssertNil(preference.planID(userID: userA, comiketNo: 108))
    }

    func testWithoutAChoiceTheTabOpensTheMostRecentlyChangedPlan() {
        func plan(
            _ id: String,
            updated: TimeInterval,
            comiket: Int = 108,
            lifecycle: SharedPlanLifecycle = .active
        ) -> SharedPlan {
            SharedPlan(
                id: id, name: id, comiketNo: comiket, ownership: .owned, role: .owner,
                lifecycle: lifecycle, revision: 1, circleKeys: [],
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: updated)
            )
        }
        let plans = [
            plan("west", updated: 100),
            plan("sweets", updated: 300),
            plan("old", updated: 900, lifecycle: .archived),
            plan("winter", updated: 600, comiket: 109),
        ]
        typealias Preference = SharedPlanPrimaryPlanPreference

        XCTAssertEqual(Preference.resolvedPlanID(nil, among: plans, openComiket: 108), "sweets")
        XCTAssertEqual(Preference.resolvedPlanID("west", among: plans, openComiket: 108), "west")
        XCTAssertEqual(Preference.resolvedPlanID("old", among: plans, openComiket: 108), "sweets")
        XCTAssertEqual(
            Preference.resolvedPlanID("winter", among: plans, openComiket: 108), "winter",
            "a plan for another Comiket stays open once chosen, as after joining it"
        )
        XCTAssertEqual(
            Preference.resolvedPlanID(nil, among: plans, openComiket: 110), "winter",
            "with no plan for the open catalog, the most recent plan of any Comiket opens"
        )
        XCTAssertNil(Preference.resolvedPlanID(nil, among: [], openComiket: 108))
    }

    func testProductionSharedPlanWritesAreEnabled() {
        XCTAssertTrue(SharedPlanPresentationFeatures.production.writesEnabled)

        let store = ManagementStoreStub(plan: makePlan())
        let model = SharedPlanManagementModel(planID: planID)
        model.synchronize(from: store)

        XCTAssertTrue(model.permitsMembershipAdministration)
        XCTAssertTrue(model.permitsInvitationCreation)
    }

    func testManagementPaginationPreservesCachedRowsWhenRefreshFails() async throws {
        let store = ManagementStoreStub(plan: makePlan())
        store.firstMembers = [makeMember(userID: userA, name: "Owner", role: .owner)]
        store.nextMembers = [makeMember(userID: userB, name: "Editor", role: .editor)]
        store.firstInvitations = [makeInvitation(id: invitationA)]
        store.nextInvitations = [makeInvitation(id: invitationB)]

        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        await model.load(using: store)
        XCTAssertEqual(model.members.map(\.userID), [userA])
        XCTAssertEqual(model.invitations.map(\.invitationID), [invitationA])
        XCTAssertTrue(model.canLoadMoreMembers)
        XCTAssertTrue(model.canLoadMoreInvitations)

        await model.loadMoreMembers(using: store)
        await model.loadMoreInvitations(using: store)
        XCTAssertEqual(model.members.map(\.userID), [userA, userB])
        XCTAssertEqual(model.invitations.map(\.invitationID), [invitationA, invitationB])
        XCTAssertFalse(model.canLoadMoreMembers)
        XCTAssertFalse(model.canLoadMoreInvitations)

        store.memberError = URLError(.notConnectedToInternet)
        store.invitationError = URLError(.notConnectedToInternet)
        await model.refresh(using: store)
        XCTAssertEqual(model.members.map(\.userID), [userA, userB])
        XCTAssertEqual(model.invitations.map(\.invitationID), [invitationA, invitationB])
        XCTAssertNotNil(model.memberIssue)
        XCTAssertNotNil(model.invitationIssue)
    }

    func testVisibleInvitationsExcludeRevokedRows() {
        let store = ManagementStoreStub(plan: makePlan())
        store.invitationsByPlanID[planID] = [
            makeInvitation(id: invitationA),
            makeInvitation(
                id: invitationB,
                currentUserCanRevoke: false,
                revokedAt: Date(timeIntervalSince1970: 1_786_280_000)
            ),
        ]
        let model = SharedPlanManagementModel(planID: planID)

        model.synchronize(from: store)

        XCTAssertEqual(model.visibleInvitations.map(\.invitationID), [invitationA])
    }

    func testExplicitReadOnlyGateRejectsAdministrativeMutation() async {
        let store = ManagementStoreStub(plan: makePlan())
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: false)
        )
        model.synchronize(from: store)

        await model.perform(
            .revokeMember(userID: userB, displayName: "Editor"),
            using: store
        )

        XCTAssertEqual(store.administrativeActions, [])
        XCTAssertNotNil(model.actionIssue)
        XCTAssertFalse(model.permitsMembershipAdministration)
        XCTAssertFalse(model.permitsInvitationCreation)
    }

    func testNonOwnerCannotAdministerWhenWriteFeatureIsEnabled() async {
        let store = ManagementStoreStub(plan: makePlan(role: .editor))
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)

        await model.perform(
            .revokeMember(userID: userB, displayName: "Editor"),
            using: store
        )

        XCTAssertEqual(store.administrativeActions, [])
        XCTAssertNotNil(model.actionIssue)
        XCTAssertFalse(model.permitsMembershipAdministration)
        XCTAssertTrue(model.permitsInvitationCreation)
    }

    func testEditorCanCreateAndRevokeOnlyInvitationsAuthorizedByTheRow() async {
        let store = ManagementStoreStub(plan: makePlan(role: .editor))
        store.invitationsByPlanID[planID] = [
            makeInvitation(id: invitationA, currentUserCanRevoke: true),
            makeInvitation(id: invitationB, currentUserCanRevoke: false),
        ]
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)

        XCTAssertFalse(model.permitsMembershipAdministration)
        XCTAssertTrue(model.permitsInvitationCreation)
        XCTAssertTrue(model.permitsInvitationRevocation(invitationID: invitationA))
        XCTAssertFalse(model.permitsInvitationRevocation(invitationID: invitationB))

        await model.perform(
            .revokeInvitation(invitationID: invitationA),
            using: store
        )
        XCTAssertEqual(store.administrativeActions, ["revoke-invitation:\(invitationA)"])

        await model.perform(
            .revokeInvitation(invitationID: invitationB),
            using: store
        )
        XCTAssertEqual(store.administrativeActions, ["revoke-invitation:\(invitationA)"])

        let outcome = await model.createInvitation(
            expiresAt: Date(timeIntervalSince1970: 1_786_886_400),
            using: store,
            now: Date(timeIntervalSince1970: 1_786_281_600)
        )
        guard case .created = outcome else {
            return XCTFail("An active editor should be allowed to create an invitation")
        }
    }

    func testOwnerCreateInvitationDrainsToProtectedOneTimeResult() async throws {
        let store = ManagementStoreStub(plan: makePlan())
        let model = SharedPlanManagementModel(planID: planID)
        model.synchronize(from: store)
        let expiresAt = Date(timeIntervalSince1970: 1_786_886_400)

        let outcome = await model.createInvitation(
            expiresAt: expiresAt,
            using: store,
            now: Date(timeIntervalSince1970: 1_786_281_600)
        )

        guard case .created(let invitation) = outcome else {
            return XCTFail("Expected protected invitation result")
        }
        XCTAssertEqual(invitation.token, "AQEBAQEBAQEB")
        XCTAssertEqual(model.protectedInvitations.map(\.requestID), [invitation.requestID])
        XCTAssertEqual(store.drainRESTCount, 1)

        let discarded = await model.discardProtectedInvitation(
            requestID: invitation.requestID,
            using: store
        )
        XCTAssertTrue(discarded)
        XCTAssertEqual(model.protectedInvitations, [])
    }

    /// A second tap while the first change is still being sent is not a
    /// read-only plan: it does nothing and shows no reason.
    func testATapDuringAnActionShowsNoReadOnlyReason() async {
        let store = ManagementStoreStub(plan: makePlan())
        // A change that Try Again could send, so the retry below is one
        // that would reach the service.
        store.quarantinedRESTWrites = [makeAdministrativeWrite(
            id: UUID(),
            kind: .revokeMember,
            targetUserID: userB,
            quarantineReason: .revisionConflict
        )]
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)
        XCTAssertTrue(model.permitsQuarantineRetry)
        let gate = ManagementTestGate()
        store.administrativeGate = gate
        let first = Task { @MainActor in
            await model.perform(.revokeMember(userID: userB, displayName: "Editor"), using: store)
        }
        await gate.waitUntilEntered()
        XCTAssertTrue(model.isPerformingAction)

        await model.perform(.transferOwnership(userID: userB, displayName: "Editor"), using: store)
        XCTAssertNil(model.actionIssue)
        let invitation = await model.createInvitation(
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            using: store
        )
        XCTAssertNil(invitation)
        XCTAssertNil(model.actionIssue)
        await model.retryQuarantinedWrites(using: store)
        XCTAssertNil(model.actionIssue)
        XCTAssertEqual(store.retryQuarantineCount, 0)
        XCTAssertEqual(store.administrativeActions, ["revoke:\(userB)"])

        await gate.open()
        await first.value
        XCTAssertNil(model.actionIssue)
        XCTAssertFalse(model.isPerformingAction)
        XCTAssertEqual(store.administrativeActions, ["revoke:\(userB)"])
    }

    /// "Stop every invite link" and "Remove from Plan" were confirmed in an
    /// alert, so a change under way must not swallow them.
    func testAConfirmedActionWaitsForTheRunningOne() async {
        let store = ManagementStoreStub(plan: makePlan())
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)
        let gate = ManagementTestGate()
        store.administrativeGate = gate
        let first = Task { @MainActor in
            await model.perform(.revokeMember(userID: userB, displayName: "Editor"), using: store)
        }
        await gate.waitUntilEntered()

        let confirmed = Task { @MainActor in
            await model.performConfirmed(.reinstateMember(userID: userB, displayName: "Editor"), using: store)
        }
        await Task.yield()
        XCTAssertEqual(store.administrativeActions, ["revoke:\(userB)"], "One change at a time")

        await gate.open()
        await first.value
        await confirmed.value
        XCTAssertEqual(store.administrativeActions, ["revoke:\(userB)", "reinstate:\(userB)"])
        XCTAssertNil(model.actionIssue)
        XCTAssertFalse(model.isPerformingAction)
    }

    /// On a slow network the person confirms Remove a second time. The
    /// service would refuse a second removal of the same person.
    func testAnActionConfirmedTwiceIsSentOnce() async {
        let store = ManagementStoreStub(plan: makePlan())
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)
        let gate = ManagementTestGate()
        store.administrativeGate = gate
        let first = Task { @MainActor in
            await model.performConfirmed(.revokeMember(userID: userB, displayName: "Editor"), using: store)
        }
        await gate.waitUntilEntered()
        let second = Task { @MainActor in
            await model.performConfirmed(.revokeMember(userID: userB, displayName: "Editor"), using: store)
        }
        await Task.yield()
        // The store reloads the member list once the service accepted it.
        store.membersByPlanID[planID] = [SharedPlanMember(
            userID: userB,
            displayName: "Editor",
            avatarURL: nil,
            role: .editor,
            membershipStatus: .removed,
            joinedAt: Date(timeIntervalSince1970: 1_786_276_800),
            removedAt: Date(timeIntervalSince1970: 1_786_276_900)
        )]
        await gate.open()
        await first.value
        await second.value

        XCTAssertEqual(store.administrativeActions, ["revoke:\(userB)"])
        XCTAssertNil(model.actionIssue)
    }

    func testOwnerActionsAndQuarantineRecoveryUseStoreAuthority() async {
        let store = ManagementStoreStub(plan: makePlan())
        let quarantinedID = UUID()
        store.quarantinedRESTWrites = [makeAdministrativeWrite(
            id: quarantinedID,
            kind: .revokeMember,
            targetUserID: userB,
            quarantineReason: .revisionConflict
        )]
        let model = SharedPlanManagementModel(
            planID: planID,
            features: SharedPlanPresentationFeatures(writesEnabled: true)
        )
        model.synchronize(from: store)
        XCTAssertTrue(model.hasRevisionConflictRecovery)

        await model.perform(
            .transferOwnership(userID: userB, displayName: "Editor"),
            using: store
        )
        XCTAssertEqual(store.administrativeActions, ["transfer:\(userB)"])
        XCTAssertEqual(store.drainRESTCount, 1)

        await model.retryQuarantinedWrites(using: store)
        XCTAssertEqual(store.retryQuarantineCount, 1)
        await model.discardQuarantinedWrite(id: quarantinedID, using: store)
        XCTAssertEqual(store.discardedQuarantineIDs, [quarantinedID])
    }

    func testProtectedInvitationRequiresMatchingAuthoritativeActiveRowAcrossRelaunch() {
        let expiresAt = Date(timeIntervalSince1970: 1_900_000_000)
        let protected = makeProtectedInvitation(expiresAt: expiresAt)
        let store = ManagementStoreStub(plan: makePlan())
        store.createdInvitations[protected.requestID] = protected
        store.invitationsByPlanID[planID] = [makeInvitation(
            id: protected.invitationID,
            expiresAt: expiresAt
        )]
        let model = SharedPlanManagementModel(planID: planID)
        model.synchronize(from: store)

        XCTAssertEqual(
            model.protectedInvitationAvailability(
                for: protected,
                now: expiresAt.addingTimeInterval(-1)
            ),
            .active
        )

        store.invitationsByPlanID[planID] = [makeInvitation(
            id: protected.invitationID,
            expiresAt: expiresAt,
            revokedAt: expiresAt.addingTimeInterval(-10)
        )]
        model.synchronize(from: store)
        XCTAssertEqual(
            model.protectedInvitationAvailability(
                for: protected,
                now: expiresAt.addingTimeInterval(-1)
            ),
            .revoked
        )

        let relaunchedModel = SharedPlanManagementModel(planID: planID)
        relaunchedModel.synchronize(from: store)
        XCTAssertEqual(
            relaunchedModel.protectedInvitationAvailability(
                for: protected,
                now: expiresAt.addingTimeInterval(-1)
            ),
            .revoked
        )

        store.invitationsByPlanID[planID] = [makeInvitation(
            id: protected.invitationID,
            expiresAt: expiresAt
        )]
        relaunchedModel.synchronize(from: store)
        XCTAssertEqual(
            relaunchedModel.protectedInvitationAvailability(
                for: protected,
                now: expiresAt
            ),
            .expired
        )
        store.invitationsByPlanID[planID] = []
        relaunchedModel.synchronize(from: store)
        XCTAssertEqual(
            relaunchedModel.protectedInvitationAvailability(
                for: protected,
                now: expiresAt.addingTimeInterval(-1)
            ),
            .unavailable
        )
    }

    func testPresentationModelsMutuallyExcludeRefreshAndPagination() async {
        let store = ManagementStoreStub(plan: makePlan())
        store.firstMembers = [makeMember(userID: userA, name: "Owner", role: .owner)]
        store.nextMembers = [makeMember(userID: userB, name: "Editor", role: .editor)]
        store.firstInvitations = [makeInvitation(id: invitationA)]
        store.nextInvitations = [makeInvitation(id: invitationB)]
        let management = SharedPlanManagementModel(planID: planID)
        await management.load(using: store)

        let refreshGate = ManagementTestGate()
        store.memberRefreshGate = refreshGate
        let refresh = Task { @MainActor in
            await management.refresh(using: store)
        }
        await refreshGate.waitUntilEntered()
        await management.loadMoreMembers(using: store)
        await management.loadMoreInvitations(using: store)
        XCTAssertEqual(store.memberLoadMoreCount, 0)
        XCTAssertEqual(store.invitationLoadMoreCount, 0)
        await refreshGate.open()
        await refresh.value

        let cached = makeNotification(idCharacter: "a", operationType: .circleMemoSplice)
        store.firstNotifications = [cached]
        store.nextNotifications = [makeNotification(
            idCharacter: "b",
            operationType: .needCreate
        )]
        let inbox = SharedPlanNotificationInboxModel()
        await inbox.load(using: store)
        let loadMoreGate = ManagementTestGate()
        store.notificationLoadMoreGate = loadMoreGate
        let loadMore = Task { @MainActor in
            await inbox.loadMore(using: store)
        }
        await loadMoreGate.waitUntilEntered()
        let refreshCount = store.notificationRefreshCount
        await inbox.refresh(using: store)
        XCTAssertEqual(store.notificationRefreshCount, refreshCount)
        await loadMoreGate.open()
        await loadMore.value
    }

    func testNotificationInboxRetainsCachedHistoryPaginatesAndMarksRead() async throws {
        let cached = makeNotification(idCharacter: "a", operationType: .circleMemoSplice)
        let next = makeNotification(idCharacter: "b", operationType: .needCreate)
        let store = ManagementStoreStub(plan: makePlan())
        store.notifications = [cached]
        store.notificationError = URLError(.notConnectedToInternet)
        let model = SharedPlanNotificationInboxModel()

        await model.load(using: store)
        XCTAssertEqual(model.notifications.map(\.id), [cached.id])
        XCTAssertNotNil(model.issueMessage)

        store.notificationError = nil
        store.firstNotifications = [cached]
        store.nextNotifications = [next]
        await model.refresh(using: store)
        XCTAssertTrue(model.canLoadMore)
        await model.loadMore(using: store)
        XCTAssertEqual(Set(model.notifications.map(\.id)), Set([cached.id, next.id]))

        let readAt = cached.createdAt.addingTimeInterval(60)
        store.notificationReadAt = readAt
        let cachedDisplayItem = try XCTUnwrap(
            model.displayItems.first { $0.notifications.contains(cached) }
        )
        await model.markSeen(
            cachedDisplayItem,
            using: store,
            now: cached.createdAt.addingTimeInterval(10)
        )
        XCTAssertEqual(model.notifications.first(where: { $0.id == cached.id })?.readAt, readAt)
        XCTAssertEqual(store.markedNotificationIDs, [cached.id])
        XCTAssertEqual(store.drainReadCount, 1)
    }

    func testNotificationInboxCollapsesCircleAndPurchaseAdditionAndMarksBothSeen() async throws {
        let createdAt = Date(timeIntervalSince1970: 1_786_320_000)
        let purchase = makeNotification(
            idCharacter: "b",
            operationType: .needCreate,
            createdAt: createdAt.addingTimeInterval(2),
            itemName: "New release set"
        )
        let circle = makeNotification(
            idCharacter: "a",
            operationType: .circlePresence,
            createdAt: createdAt
        )
        let store = ManagementStoreStub(plan: makePlan())
        store.notifications = [purchase, circle]
        store.notificationReadAt = createdAt.addingTimeInterval(30)
        let model = SharedPlanNotificationInboxModel()
        model.synchronize(from: store)

        let displayItem = try XCTUnwrap(model.displayItems.first)
        XCTAssertEqual(model.displayItems.count, 1)
        XCTAssertEqual(displayItem.notifications.map(\.id), [purchase.id, circle.id])
        XCTAssertTrue(displayItem.isCircleAndPurchaseAddition)

        let presentation = try XCTUnwrap(
            SharedPlanNotificationPresentation.make(
                displayItem: displayItem,
                planName: "買い物リスト"
            )
        )
        XCTAssertEqual(String(localized: presentation.title), "Circle and purchase added")
        XCTAssertTrue(presentation.detail.contains("New release set"))

        await model.markSeen(displayItem, using: store, now: createdAt.addingTimeInterval(5))
        XCTAssertEqual(store.markedNotificationIDs, [purchase.id, circle.id])
        XCTAssertEqual(store.drainReadCount, 1)
        XCTAssertTrue(model.notifications.allSatisfy { $0.readAt != nil })
    }

    func testNotificationInboxMarksEveryRowReadAtOnce() async {
        let createdAt = Date(timeIntervalSince1970: 1_786_320_000)
        let first = makeNotification(idCharacter: "a", operationType: .circleMemoSplice, createdAt: createdAt)
        let second = makeNotification(
            idCharacter: "b",
            operationType: .needCreate,
            createdAt: createdAt.addingTimeInterval(600)
        )
        let store = ManagementStoreStub(plan: makePlan())
        store.notifications = [second, first]
        let model = SharedPlanNotificationInboxModel()
        model.synchronize(from: store)
        XCTAssertEqual(model.displayItems.count, 2)
        XCTAssertEqual(model.unreadCount, 2)

        var unreadWhileSending: Int?
        store.beforeDrain = { unreadWhileSending = model.unreadCount }
        await model.markAllSeen(using: store, now: createdAt.addingTimeInterval(700))

        // The count is zero before the service answers, and one drain sends
        // both.
        XCTAssertEqual(unreadWhileSending, 0)
        XCTAssertEqual(Set(store.markedNotificationIDs), [first.id, second.id])
        XCTAssertEqual(store.drainReadCount, 1)
        XCTAssertEqual(model.unreadCount, 0)

        await model.markAllSeen(using: store)
        XCTAssertEqual(store.drainReadCount, 1, "nothing left to mark")
    }

    /// A read the service rejects (400, 404, 409, 422) stays unread. The
    /// Inbox does not send it again on each round trip; the row's retry
    /// still does.
    func testNotificationInboxDoesNotResendARejectedRead() async {
        let createdAt = Date(timeIntervalSince1970: 1_786_320_000)
        let rejected = makeNotification(idCharacter: "a", operationType: .circleMemoSplice, createdAt: createdAt)
        let store = ManagementStoreStub(plan: makePlan())
        store.notifications = [rejected]
        store.rejectedNotificationReadIDs = [rejected.id]
        let model = SharedPlanNotificationInboxModel()
        model.synchronize(from: store)

        await model.markAllSeen(using: store)
        XCTAssertEqual(store.markedNotificationIDs, [rejected.id])
        XCTAssertNotNil(model.readIssues[rejected.id])
        XCTAssertEqual(model.unreadCount, 1)

        await model.markAllSeen(using: store)
        await model.markAllSeen(using: store)
        XCTAssertEqual(store.markedNotificationIDs, [rejected.id], "a rejected read is not sent again")
        XCTAssertEqual(store.drainReadCount, 1)

        guard let item = model.displayItems.first else { return XCTFail("the row is gone") }
        await model.retryRead(item, using: store)
        XCTAssertEqual(store.markedNotificationIDs, [rejected.id, rejected.id], "the row's retry sends it")
    }

    func testNotificationInboxDoesNotCollapseUnrelatedAdditions() {
        let createdAt = Date(timeIntervalSince1970: 1_786_320_000)
        let circle = makeNotification(
            idCharacter: "a",
            operationType: .circlePresence,
            createdAt: createdAt
        )
        let latePurchase = makeNotification(
            idCharacter: "b",
            operationType: .needCreate,
            createdAt: createdAt.addingTimeInterval(16)
        )
        let otherCirclePurchase = makeNotification(
            idCharacter: "c",
            operationType: .needCreate,
            wcID: 9_002,
            createdAt: createdAt.addingTimeInterval(1)
        )

        XCTAssertEqual(
            SharedPlanNotificationDisplayItem.collapsing([latePurchase, circle]).count,
            2
        )
        XCTAssertEqual(
            SharedPlanNotificationDisplayItem.collapsing([otherCirclePurchase, circle]).count,
            2
        )
    }

    func testNotificationPresentationMapsEveryFrozenI18nKeyWithoutServerProse() throws {
        for operationType in SharedPlanOperationType.allCases {
            let notification = makeNotification(
                idCharacter: "c",
                operationType: operationType
            )
            let presentation = try XCTUnwrap(
                SharedPlanNotificationPresentation.make(
                    notification: notification,
                    planName: "買い物リスト"
                )
            )
            XCTAssertEqual(
                presentation.localizationKey.rawValue,
                String(operationType.rawValue.dropLast(".v1".count))
            )
            XCTAssertFalse(presentation.detail.contains(notification.i18nKey))
            XCTAssertFalse(presentation.detail.contains(notification.eventType))
            XCTAssertFalse(presentation.detail.contains("WCID"))
            XCTAssertEqual(presentation.publicCircleID, 9_001)
        }

        let conflict = makeConflictNotification(idCharacter: "d")
        let presentation = try XCTUnwrap(
            SharedPlanNotificationPresentation.make(
                notification: conflict,
                planName: "買い物リスト"
            )
        )
        XCTAssertEqual(presentation.localizationKey, .conflict)
        XCTAssertTrue(presentation.isConflict)
        XCTAssertFalse(presentation.detail.contains("WCID"))
        XCTAssertEqual(presentation.publicCircleID, 9_001)

        let mismatched = SharedPlanNotificationItem(
            id: conflict.id,
            kind: conflict.kind,
            planID: conflict.planID,
            eventType: conflict.eventType,
            i18nKey: SharedPlanNotificationLocalizationKey.circleMemoSplice.rawValue,
            payloadVersion: conflict.payloadVersion,
            payload: conflict.payload,
            createdAt: conflict.createdAt,
            readAt: nil
        )
        XCTAssertNil(SharedPlanNotificationPresentation.make(
            notification: mismatched,
            planName: nil
        ))
    }

    func testSynchronizingAnotherAccountRemovesPriorAccountPresentationState() {
        let firstStore = ManagementStoreStub(plan: makePlan())
        firstStore.firstMembers = [makeMember(userID: userA, name: "Owner", role: .owner)]
        firstStore.membersByPlanID[planID] = firstStore.firstMembers
        firstStore.notifications = [makeNotification(
            idCharacter: "e",
            operationType: .circlePresence
        )]

        let management = SharedPlanManagementModel(planID: planID)
        let inbox = SharedPlanNotificationInboxModel()
        management.synchronize(from: firstStore)
        inbox.synchronize(from: firstStore)
        XCTAssertFalse(management.members.isEmpty)
        XCTAssertFalse(inbox.notifications.isEmpty)

        let secondStore = ManagementStoreStub(plan: nil)
        management.synchronize(from: secondStore)
        inbox.synchronize(from: secondStore)
        XCTAssertEqual(management.members, [])
        XCTAssertEqual(management.protectedInvitations, [])
        XCTAssertEqual(inbox.notifications, [])
        XCTAssertEqual(inbox.planNames, [:])
    }
}

@MainActor
private final class ManagementStoreStub: SharedPlanManagementServicing,
    SharedPlanNotificationServicing
{
    var plans: [SharedPlan]
    var membersByPlanID: [String: [SharedPlanMember]] = [:]
    var memberNextCursorByPlanID: [String: String] = [:]
    var invitationsByPlanID: [String: [SharedPlanInvitation]] = [:]
    var invitationNextCursorByPlanID: [String: String] = [:]
    var createdInvitations: [UUID: SharedPlanCreatedInvitation] = [:]
    var pendingRESTWrites: [SharedPlanRESTWrite] = []
    var quarantinedRESTWrites: [SharedPlanRESTWrite] = []
    var restWriteIssues: [UUID: String] = [:]
    var notifications: [SharedPlanNotificationItem] = []
    var notificationNextCursor: String?
    var pendingNotificationReadIDs: Set<String> = []
    var notificationReadIssues: [String: String] = [:]
    /// Runs when the read outbox starts to drain, before any notification
    /// is acknowledged.
    var beforeDrain: (() -> Void)?
    /// Reads the service rejects with a terminal status: they stay unread
    /// and get a read issue.
    var rejectedNotificationReadIDs: Set<String> = []

    var firstMembers: [SharedPlanMember] = []
    var nextMembers: [SharedPlanMember] = []
    var firstInvitations: [SharedPlanInvitation] = []
    var nextInvitations: [SharedPlanInvitation] = []
    var firstNotifications: [SharedPlanNotificationItem] = []
    var nextNotifications: [SharedPlanNotificationItem] = []
    var memberError: Error?
    var invitationError: Error?
    var notificationError: Error?
    var notificationReadAt: Date?
    var administrativeActions: [String] = []
    var markedNotificationIDs: [String] = []
    var discardedQuarantineIDs: [UUID] = []
    var retryQuarantineCount = 0
    var drainRESTCount = 0
    var drainReadCount = 0
    var memberLoadMoreCount = 0
    var invitationLoadMoreCount = 0
    var notificationRefreshCount = 0
    var notificationLoadMoreCount = 0
    var memberRefreshGate: ManagementTestGate?
    /// Holds a member change before it is queued.
    var administrativeGate: ManagementTestGate?
    var notificationLoadMoreGate: ManagementTestGate?
    private var queuedInvitation: (UUID, Date)?

    init(plan: SharedPlan?) {
        plans = plan.map { [$0] } ?? []
    }

    func load() async {}

    func refreshMembers(planID: String, limit: Int) async throws {
        if let memberRefreshGate { await memberRefreshGate.wait() }
        if let memberError { throw memberError }
        membersByPlanID[planID] = firstMembers
        memberNextCursorByPlanID[planID] = nextMembers.isEmpty ? nil : "members-next"
    }

    func loadMoreMembers(planID: String, limit: Int) async throws {
        memberLoadMoreCount += 1
        if let memberError { throw memberError }
        membersByPlanID[planID, default: []].append(contentsOf: nextMembers)
        memberNextCursorByPlanID[planID] = nil
    }

    func refreshInvitations(planID: String, limit: Int) async throws {
        if let invitationError { throw invitationError }
        invitationsByPlanID[planID] = firstInvitations
        invitationNextCursorByPlanID[planID] = nextInvitations.isEmpty
            ? nil : "invitations-next"
    }

    func loadMoreInvitations(planID: String, limit: Int) async throws {
        invitationLoadMoreCount += 1
        if let invitationError { throw invitationError }
        invitationsByPlanID[planID, default: []].append(contentsOf: nextInvitations)
        invitationNextCursorByPlanID[planID] = nil
    }

    func revokeMember(
        planID: String,
        userID: String,
        now: Date
    ) async throws -> UUID {
        administrativeActions.append("revoke:\(userID)")
        if let administrativeGate { await administrativeGate.wait() }
        return enqueue(kind: .revokeMember, targetUserID: userID, now: now)
    }

    func reinstateMember(
        planID: String,
        userID: String,
        now: Date
    ) async throws -> UUID {
        administrativeActions.append("reinstate:\(userID)")
        return enqueue(kind: .reinstateMember, targetUserID: userID, now: now)
    }

    func transferOwnership(
        planID: String,
        newOwnerUserID: String,
        now: Date
    ) async throws -> UUID {
        administrativeActions.append("transfer:\(newOwnerUserID)")
        return enqueue(kind: .transferOwnership, targetUserID: newOwnerUserID, now: now)
    }

    func createInvitation(
        planID: String,
        expiresAt: Date,
        now: Date
    ) async throws -> UUID {
        let requestID = enqueue(kind: .createInvitation, expiresAt: expiresAt, now: now)
        queuedInvitation = (requestID, expiresAt)
        return requestID
    }

    func revokeInvitation(
        planID: String,
        invitationID: String,
        now: Date
    ) async throws -> UUID {
        administrativeActions.append("revoke-invitation:\(invitationID)")
        return enqueue(kind: .revokeInvitation, invitationID: invitationID, now: now)
    }

    func discardCreatedInvitation(requestID: UUID) async throws {
        createdInvitations[requestID] = nil
    }

    func retryQuarantinedMetadataChanges(planID: String, now: Date) async throws {
        retryQuarantineCount += 1
    }

    func discardQuarantinedWrite(id: UUID) async throws {
        discardedQuarantineIDs.append(id)
        quarantinedRESTWrites.removeAll { $0.id == id }
    }

    func drainRESTOutbox() async {
        drainRESTCount += 1
        if let (requestID, expiresAt) = queuedInvitation {
            let receipt = SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: 5,
                resultStatus: .active
            )
            createdInvitations[requestID] = SharedPlanCreatedInvitation(
                requestID: requestID,
                planID: SharedPlanManagementPresentationTests.planID,
                invitationID: SharedPlanManagementPresentationTests.invitationA,
                token: "AQEBAQEBAQEB",
                expiresAt: expiresAt,
                canonicalURL: URL(string: "https://cominavi.net/join/AQEBAQEBAQEB")!,
                fallbackURL: URL(string: "cominavi://join/AQEBAQEBAQEB")!,
                receipt: receipt
            )
            queuedInvitation = nil
        }
        pendingRESTWrites.removeAll()
    }

    func refreshNotifications(limit: Int) async throws {
        notificationRefreshCount += 1
        if let notificationError { throw notificationError }
        notifications = merge(notifications, firstNotifications)
        notificationNextCursor = nextNotifications.isEmpty ? nil : "notifications-next"
    }

    func loadMoreNotifications(limit: Int) async throws {
        notificationLoadMoreCount += 1
        if let notificationLoadMoreGate { await notificationLoadMoreGate.wait() }
        if let notificationError { throw notificationError }
        notifications = merge(notifications, nextNotifications)
        notificationNextCursor = nil
    }

    func markNotificationRead(id: String, now: Date) async throws {
        markedNotificationIDs.append(id)
        pendingNotificationReadIDs.insert(id)
    }

    func drainNotificationReadOutbox() async {
        drainReadCount += 1
        beforeDrain?()
        for id in pendingNotificationReadIDs {
            if rejectedNotificationReadIDs.contains(id) {
                notificationReadIssues[id] = "rejected"
                continue
            }
            guard let index = notifications.firstIndex(where: { $0.id == id }) else { continue }
            notifications[index].readAt = notificationReadAt ?? Date()
        }
        pendingNotificationReadIDs.removeAll()
    }

    private func enqueue(
        kind: SharedPlanRESTWriteKind,
        targetUserID: String? = nil,
        invitationID: String? = nil,
        expiresAt: Date? = nil,
        now: Date
    ) -> UUID {
        let id = UUID()
        pendingRESTWrites.append(SharedPlanRESTWrite(
            id: id,
            planID: SharedPlanManagementPresentationTests.planID,
            kind: kind,
            baseRevision: 4,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            targetUserID: targetUserID,
            invitationID: invitationID,
            expiresAt: expiresAt,
            createdAt: now
        ))
        return id
    }

    private func merge(
        _ existing: [SharedPlanNotificationItem],
        _ incoming: [SharedPlanNotificationItem]
    ) -> [SharedPlanNotificationItem] {
        var values = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for item in incoming { values[item.id] = item }
        return values.values.sorted { $0.id > $1.id }
    }
}

private extension SharedPlanManagementPresentationTests {
    static let planID = "11111111-1111-4111-8111-111111111111"
    static let userA = "00000000000000000000000000000001"
    static let userB = "00000000000000000000000000000002"
    static let invitationA = "55555555-5555-4555-8555-555555555555"
    static let invitationB = "55555555-5555-4555-8555-555555555556"

    var planID: String { Self.planID }
    var userA: String { Self.userA }
    var userB: String { Self.userB }
    var invitationA: String { Self.invitationA }
    var invitationB: String { Self.invitationB }

    func makePlan(role: SharedPlanRole = .owner) -> SharedPlan {
        SharedPlan(
            id: planID,
            name: "買い物リスト",
            comiketNo: 108,
            ownership: .owned,
            role: role,
            lifecycle: .active,
            revision: 4,
            circleKeys: [],
            createdAt: Date(timeIntervalSince1970: 1_786_276_800),
            updatedAt: Date(timeIntervalSince1970: 1_786_276_800)
        )
    }

    func makeMember(
        userID: String,
        name: String,
        role: SharedPlanRole
    ) -> SharedPlanMember {
        SharedPlanMember(
            userID: userID,
            displayName: name,
            avatarURL: nil,
            role: role,
            membershipStatus: .active,
            joinedAt: Date(timeIntervalSince1970: 1_786_276_800),
            removedAt: nil
        )
    }

    func makeInvitation(
        id: String,
        currentUserCanRevoke: Bool = true,
        expiresAt: Date = Date(timeIntervalSince1970: 1_786_886_400),
        revokedAt: Date? = nil
    ) -> SharedPlanInvitation {
        SharedPlanInvitation(
            invitationID: id,
            createdByUserID: userA,
            currentUserCanRevoke: currentUserCanRevoke,
            expiresAt: expiresAt,
            revokedAt: revokedAt,
            createdAt: Date(timeIntervalSince1970: 1_786_276_800)
        )
    }

    func makeProtectedInvitation(expiresAt: Date) -> SharedPlanCreatedInvitation {
        let requestID = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
        return SharedPlanCreatedInvitation(
            requestID: requestID,
            planID: planID,
            invitationID: invitationA,
            token: "AQEBAQEBAQEB",
            expiresAt: expiresAt,
            canonicalURL: URL(string: "https://cominavi.net/join/AQEBAQEBAQEB")!,
            fallbackURL: URL(string: "cominavi://join/AQEBAQEBAQEB")!,
            receipt: SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: 5,
                resultStatus: .active
            )
        )
    }

    func makeAdministrativeWrite(
        id: UUID,
        kind: SharedPlanRESTWriteKind,
        targetUserID: String?,
        quarantineReason: SharedPlanRESTWriteQuarantineReason
    ) -> SharedPlanRESTWrite {
        SharedPlanRESTWrite(
            id: id,
            planID: planID,
            kind: kind,
            baseRevision: 4,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            targetUserID: targetUserID,
            createdAt: Date(timeIntervalSince1970: 1_786_276_800),
            quarantineReason: quarantineReason,
            conflictRevision: 5
        )
    }

    func makeNotification(
        idCharacter: Character,
        operationType: SharedPlanOperationType,
        actorUserID: String = userA,
        wcID: Int64 = 9_001,
        createdAt: Date = Date(timeIntervalSince1970: 1_786_320_000),
        itemName: String? = nil
    ) -> SharedPlanNotificationItem {
        var payload: [String: SharedPlanJSONValue] = [
            "v": .integer(1),
            "wcID": .integer(wcID),
            "state": .string("active"),
            "wantedQuantity": .integer(2),
            "quantity": .integer(1),
            "fulfilledQuantity": .integer(1),
        ]
        if operationType == .circleMemoSplice {
            payload["insertedTextPreview"] = .string("メモ")
        }
        if let itemName {
            payload["itemName"] = .string(itemName)
        }
        let operation = SharedPlanOperationNotificationPayload(
            v: 1,
            planID: planID,
            operationID: "22222222-2222-4222-8222-222222222222",
            operationType: operationType,
            actorUserID: actorUserID,
            payload: payload,
            heads: [String(repeating: "a", count: 64)],
            membershipEpoch: 7
        )
        return SharedPlanNotificationItem(
            id: String(repeating: String(idCharacter), count: 64),
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: operationType.rawValue,
            i18nKey: String(operationType.rawValue.dropLast(".v1".count)),
            payloadVersion: 1,
            payload: .operation(operation),
            createdAt: createdAt,
            readAt: nil
        )
    }

    func makeConflictNotification(idCharacter: Character) -> SharedPlanNotificationItem {
        let payload = SharedPlanConflictNotificationPayload(
            v: 1,
            planID: planID,
            conflictID: String(repeating: "b", count: 64),
            path: ["circles", "9001", "needs", "need", "wantedQuantity"],
            changeHashes: [String(repeating: "c", count: 64), String(repeating: "d", count: 64)],
            heads: [String(repeating: "a", count: 64)],
            membershipEpoch: 7
        )
        return SharedPlanNotificationItem(
            id: String(repeating: String(idCharacter), count: 64),
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: "shared_plan.conflict.v1",
            i18nKey: "shared_plan.conflict",
            payloadVersion: 1,
            payload: .conflict(payload),
            createdAt: Date(timeIntervalSince1970: 1_786_320_000),
            readAt: nil
        )
    }
}

private actor ManagementTestGate {
    private var hasEntered = false
    private var isOpen = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        hasEntered = true
        let waiters = entryWaiters
        entryWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            openWaiters.append(continuation)
        }
    }

    func waitUntilEntered() async {
        guard !hasEntered else { return }
        await withCheckedContinuation { continuation in
            entryWaiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let waiters = openWaiters
        openWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}
