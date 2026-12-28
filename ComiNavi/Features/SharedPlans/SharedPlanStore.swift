import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class SharedPlanStore {
    @ObservationIgnored private let syncDiagnostics: SharedPlanSyncDiagnostics

    private func reportSyncFailure(_ failure: SharedPlanSyncFailure, planID: String) {
        syncDiagnostics.failed(
            failure, planID: planID, snapshot: documentSnapshots[planID], board: boardSources[planID]
        )
    }

    private func reportSyncError(_ error: Error, stage: SharedPlanSyncFailure.Stage, planID: String) {
        guard !SharedPlanErrorHandling.isCancellation(error) else { return }
        reportSyncFailure(SharedPlanSyncFailure(stage: stage, error: error), planID: planID)
    }

    private(set) var plans: [SharedPlan] = [] {
        didSet {
            publishEditorProjectionChanges(for: Self.changedPlanIDs(
                from: Dictionary(uniqueKeysWithValues: oldValue.map { ($0.id, $0) }),
                to: Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
            ))
        }
    }
    private(set) var pendingRESTWrites: [SharedPlanRESTWrite] = [] {
        didSet {
            publishEditorProjectionChanges(for: Set(
                oldValue.map(\.planID) + pendingRESTWrites.map(\.planID)
            ))
        }
    }
    private(set) var quarantinedRESTWrites: [SharedPlanRESTWrite] = [] {
        didSet {
            publishEditorProjectionChanges(for: Set(
                oldValue.map(\.planID) + quarantinedRESTWrites.map(\.planID)
            ))
        }
    }
    private(set) var documentSnapshots: [String: SharedPlanDocumentSnapshot] = [:] {
        didSet {
            let changed = Self.changedPlanIDs(from: oldValue, to: documentSnapshots)
            publishEditorProjectionChanges(for: changed)
            refreshLoadedBoardSources(for: changed)
        }
    }
    /// What each loaded plan's board is derived from (design §9.1). Set
    /// after every local or remote change to a plan whose document is open.
    private(set) var boardSources: [String: SharedPlanBoardSource] = [:]
    private(set) var archivedRecoveries: [UUID: ArchivedSharedPlanRecovery] = [:] {
        didSet {
            publishEditorProjectionChanges(for: Set(
                oldValue.values.map(\.snapshot.planID)
                    + archivedRecoveries.values.map(\.snapshot.planID)
            ))
        }
    }
    private(set) var syncStatuses: [String: SharedPlanSyncConnectionStatus] = [:] {
        didSet {
            publishEditorProjectionChanges(for: Set(oldValue.keys).union(syncStatuses.keys))
            // A plan was up to date until the moment it stops being in sync.
            for (planID, old) in oldValue {
                guard case .synchronized = old else { continue }
                if case .synchronized = syncStatuses[planID] { continue }
                lastSynchronizedAt[planID] = Date()
            }
            for planID in Set(oldValue.keys).union(syncStatuses.keys)
            where oldValue[planID] != syncStatuses[planID] {
                examineConflicts(planID: planID)
            }
        }
    }
    /// Settles the conflicts that need no person and tracks the ones that
    /// stayed open too long (design §3.6, §9.4).
    let automaticResolver: SharedPlanAutomaticResolver
    /// When each plan stopped being up to date with the server in this
    /// launch, for People and Settings' "Last synced" (design §5.12).
    private(set) var lastSynchronizedAt: [String: Date] = [:]
    private(set) var localEditLimits: [String: SharedPlanLocalEditLimit] = [:] {
        didSet {
            publishEditorProjectionChanges(for: Self.changedPlanIDs(
                from: oldValue,
                to: localEditLimits
            ))
        }
    }
    private(set) var membersByPlanID: [String: [SharedPlanMember]] = [:] {
        didSet { publishEditorProjectionChanges(for: Set(oldValue.keys).union(membersByPlanID.keys)) }
    }
    private(set) var memoDraftsByPlanID: [String: [SharedPlanMemoDraft]] = [:] {
        didSet { publishEditorProjectionChanges(for: Set(oldValue.keys).union(memoDraftsByPlanID.keys)) }
    }
    private(set) var editorProjectionGenerations: [String: UInt64] = [:]
    private(set) var memberNextCursorByPlanID: [String: String] = [:]
    private(set) var invitationsByPlanID: [String: [SharedPlanInvitation]] = [:]
    private(set) var invitationNextCursorByPlanID: [String: String] = [:]
    private(set) var createdInvitations: [UUID: SharedPlanCreatedInvitation] = [:]
    private(set) var notifications: [SharedPlanNotificationItem] = []
    private(set) var notificationNextCursor: String?
    private(set) var pendingNotificationReadIDs: Set<String> = []
    private(set) var notificationReadIssues: [String: String] = [:]
    private(set) var isLoaded = false
    private(set) var isRefreshing = false
    private(set) var isDrainingOutbox = false
    private(set) var restWriteIssues: [UUID: String] = [:]
    /// Joins that waited for the network and that the service then refused
    /// for good, until a screen reports them (`takeUnreportedJoinRefusals`).
    /// The Join sheet reports the answers it waits for itself.
    private(set) var unreportedJoinRefusals: [SharedPlanJoinRefusal] = []
    var issueMessage: String?
    /// The last plan list fetch failed while no plan is stored, so the list
    /// is unknown, not empty: the tab says it couldn't load the plans
    /// instead of inviting the member to make a first one.
    private(set) var planListUnavailable = false

    @ObservationIgnored private let persistence: any SharedPlanPersisting
    @ObservationIgnored private let remote: any SharedPlanRemoteServicing
    @ObservationIgnored private let inviteCapabilityVault: any SharedPlanInviteCapabilityVault
    @ObservationIgnored private let createdInvitationVault:
        any SharedPlanCreatedInvitationVault
    @ObservationIgnored private let actorUserID: @MainActor @Sendable () -> String?
    @ObservationIgnored private let syncRequestAuthorizer:
        (any SharedPlanSyncRequestAuthorizing)?
    @ObservationIgnored private let syncConnector: any SharedPlanSyncConnecting
    @ObservationIgnored private let allowsUnconnectedContentMutations: Bool
    @ObservationIgnored private let automaticallySchedulesOutboxDrain: Bool
    @ObservationIgnored private var documents: [String: SharedPlanAutomergeDocument] = [:]
    @ObservationIgnored private var syncCoordinators: [String: SharedPlanSyncCoordinator] = [:]
    @ObservationIgnored private let backgroundUploadTime: SharedPlanBackgroundUploadTime
    /// Plans whose last hold ended in the background with an unsent edit.
    /// Their sessions run on until the background time ends.
    @ObservationIgnored private var planIDsKeptForUpload: Set<String> = []
    @ObservationIgnored private var syncCoordinatorBindings: [String: UUID] = [:]
    /// The replica that the last rotation of each plan created, until the
    /// server accepts one of its frames. A rejection of that replica means the
    /// rotation did not help, so the store stops instead of rotating again.
    @ObservationIgnored private var unconfirmedRotatedReplicaIDs: [String: UUID] = [:]
    /// Replicas that the server rejected in this process. A rebuild never
    /// reuses one of them.
    @ObservationIgnored private var rejectedReplicaIDs: Set<UUID> = []
    @ObservationIgnored private var outboxDrainWaiters: [CheckedContinuation<Void, Never>] = []
    /// Join requests whose sheet is waiting for the answer, and the answers
    /// that arrived for them.
    @ObservationIgnored private var awaitedJoinRequestIDs: Set<UUID> = []
    @ObservationIgnored private var awaitedJoinOutcomes: [UUID: SharedPlanJoinOutcome] = [:]
    @ObservationIgnored private var awaitedJoinSignals: [UUID: AsyncStream<Void>.Continuation] = [:]
    /// The link of each Join that this launch sent and that has no answer
    /// yet, to tell two requests for one link from requests for two links.
    @ObservationIgnored private var joinLinks: [UUID: String] = [:]
    /// A Join was accepted for a plan that is not in the plan list, so the
    /// list is fetched when the drain ends, until a fetch succeeds.
    @ObservationIgnored private var needsPlanListAfterJoin = false
    @ObservationIgnored private var planListAfterJoinTask: Task<Void, Never>?
    @ObservationIgnored private let planListRetryDelay: Duration
    /// Calls waiting for the refresh under way to end.
    @ObservationIgnored private var refreshEndWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var notificationReadQueue: [String] = []
    @ObservationIgnored private var isDrainingNotificationReadOutbox = false
    @ObservationIgnored private var notificationReadDrainWaiters:
        [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var isClearingUserData = false
    @ObservationIgnored private var outboxRetryTask: Task<Void, Never>?
    @ObservationIgnored private var outboxRetryAttempt = 0
    @ObservationIgnored private var notificationReadRetryTask: Task<Void, Never>?
    @ObservationIgnored private var notificationReadRetryAttempt = 0
    @ObservationIgnored private var durableStorageAvailable = true
    @ObservationIgnored private var notificationCollectionGeneration: UInt64 = 0
    @ObservationIgnored private var memberCollectionGenerations: [String: UInt64] = [:]
    @ObservationIgnored private var allocationMemberAuthorityPlanIDs: Set<String> = []
    @ObservationIgnored private var invitationCollectionGenerations: [String: UInt64] = [:]
    @ObservationIgnored private var memoDraftsLoadedPlanIDs: Set<String> = []
    /// Plans a screen asked to sync with `startSync`.
    @ObservationIgnored private var explicitSyncPlanIDs: Set<String> = []
    /// Active `holdSync` calls per plan.
    @ObservationIgnored private var syncHoldCounts: [String: Int] = [:]
    @ObservationIgnored private var boardBuilders: [String: SharedPlanBoardBuilder] = [:]
    @ObservationIgnored private var boardSourceRequests: [String: UInt64] = [:]
    @ObservationIgnored private var editorProjectionContinuations:
        [String: [UUID: AsyncStream<UInt64>.Continuation]] = [:]
    // Local revisioned-write publication, membership refresh, and REST
    // acknowledgements all rewrite the same authoritative plan/outbox state.
    // Keep persistence + in-memory publication in one ordered critical section
    // so a drain cannot observe a durable write before it is available to rebase,
    // or resurrect a plan that a newer membership snapshot removed.
    @ObservationIgnored private var authorityOperationIsActive = false
    @ObservationIgnored private var authorityOperationWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var authorityOperationGeneration: UInt64 = 0
    @ObservationIgnored private var contentOperationIsActive = false
    @ObservationIgnored private var contentOperationWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        persistence: any SharedPlanPersisting,
        remote: any SharedPlanRemoteServicing = OfflineSharedPlanRemoteService(),
        inviteCapabilityVault: any SharedPlanInviteCapabilityVault = InMemorySharedPlanInviteCapabilityVault(),
        createdInvitationVault: any SharedPlanCreatedInvitationVault = InMemorySharedPlanCreatedInvitationVault(),
        syncRequestAuthorizer: (any SharedPlanSyncRequestAuthorizing)? = nil,
        syncConnector: any SharedPlanSyncConnecting = NetworkFrameworkSharedPlanSyncConnector(),
        allowsUnconnectedContentMutations: Bool = false,
        automaticallySchedulesOutboxDrain: Bool = true,
        automaticResolverStorage: SharedPlanAutomaticResolver.Storage? = nil,
        syncDiagnostics: SharedPlanSyncDiagnostics = .init(),
        planListRetryDelay: Duration = .seconds(2),
        backgroundUploadTime: SharedPlanBackgroundUploadTime = .init(),
        actorUserID: @escaping @MainActor @Sendable () -> String?
    ) {
        self.syncDiagnostics = syncDiagnostics
        self.planListRetryDelay = planListRetryDelay
        self.backgroundUploadTime = backgroundUploadTime
        self.automaticResolver = SharedPlanAutomaticResolver(storage: automaticResolverStorage)
        self.persistence = persistence
        self.remote = remote
        self.inviteCapabilityVault = inviteCapabilityVault
        self.createdInvitationVault = createdInvitationVault
        self.syncRequestAuthorizer = syncRequestAuthorizer
        self.syncConnector = syncConnector
        self.allowsUnconnectedContentMutations = allowsUnconnectedContentMutations
        self.automaticallySchedulesOutboxDrain = automaticallySchedulesOutboxDrain
        self.actorUserID = actorUserID
        backgroundUploadTime.onExpiry = { [weak self] in self?.stopSessionsKeptForUpload() }
    }

    static func live(
        userID: String,
        baseDirectory: URL = DirectoryManager.shared.environmentApplicationSupportDirectory,
        remote: any SharedPlanRemoteServicing = OfflineSharedPlanRemoteService(),
        syncRequestAuthorizer: (any SharedPlanSyncRequestAuthorizing)? = nil,
        actorUserID: @escaping @MainActor @Sendable () -> String?
    ) -> SharedPlanStore {
        let url = databaseURL(baseDirectory: baseDirectory, userID: userID)
        let persistence = RecoveringSQLiteSharedPlanPersistence(url: url)
        return SharedPlanStore(
            persistence: persistence,
            remote: remote,
            inviteCapabilityVault: KeychainSharedPlanInviteCapabilityVault(
                account: "\(AppEnvironment.current.storageNamespace).\(url.lastPathComponent)"
            ),
            createdInvitationVault: KeychainSharedPlanCreatedInvitationVault(
                account: "\(AppEnvironment.current.storageNamespace).\(url.lastPathComponent)"
            ),
            syncRequestAuthorizer: syncRequestAuthorizer,
            // The ten minutes before an unsettled conflict becomes a
            // decision outlive a relaunch (§9.4).
            automaticResolverStorage: .init(
                defaults: .standard,
                key: "SharedPlanAutomaticResolver.firstSeen.\(AppEnvironment.current.storageNamespace).\(url.lastPathComponent)"
            ),
            actorUserID: actorUserID
        )
    }

    nonisolated static func databaseURL(baseDirectory: URL, userID: String) -> URL {
        let digest = SHA256.hash(data: Data(userID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return baseDirectory.appendingPathComponent("shared-plans-\(digest).sqlite")
    }

    func load() async {
        guard !isLoaded else {
            await drainRESTOutbox()
            await drainNotificationReadOutbox()
            return
        }
        do {
            async let cachedPlans = persistence.loadPlans()
            async let writes = persistence.loadRESTWrites()
            async let archivedRecoveryTask = persistence.loadArchivedRecoveryDocuments()
            async let cachedNotifications = persistence.loadNotifications()
            async let notificationReadIntents = persistence.loadNotificationReadIntents()
            var loadedWrites = try await writes
            // One-time migration: old builds stored invite capabilities in the
            // SQLite JSON payload. Move them into ThisDeviceOnly Keychain and
            // overwrite the database row before any network delivery.
            for index in loadedWrites.indices {
                let write = loadedWrites[index]
                guard write.kind == .acceptInvitation, let token = write.inviteToken else {
                    continue
                }
                try await inviteCapabilityVault.save(token: token, requestID: write.id)
                let sanitized = write.removingInviteCapability()
                try await persistence.saveRESTWrite(sanitized)
                loadedWrites[index] = sanitized
            }
            try await inviteCapabilityVault.retainOnly(requestIDs: Set(
                loadedWrites.filter { $0.kind == .acceptInvitation }.map(\.id)
            ))
            let loadedCreatedInvitations = try await createdInvitationVault.loadAll()
            guard loadedCreatedInvitations.allSatisfy({ requestID, invitation in
                requestID == invitation.requestID
                    && Self.isStructurallyValidCreatedInvitation(invitation)
            }) else { throw SharedPlanError.persistenceFailed }
            createdInvitations = loadedCreatedInvitations
            quarantinedRESTWrites = loadedWrites.filter(\.isQuarantined)
            pendingRESTWrites = loadedWrites.filter { !$0.isQuarantined }
            let revokedPlanIDs = Set(quarantinedRESTWrites.compactMap { write in
                write.quarantineReason == .membershipRevoked ? write.planID : nil
            })
            let loadedPlans = try await cachedPlans
            plans = loadedPlans
                .filter { !revokedPlanIDs.contains($0.id) }
                .sorted(by: Self.planOrder)
            // A visible cache row can still be awaiting a fresh membership
            // generation after a transient reinstatement bootstrap failure.
            // Load durable issues before exposing edits, while leaving normal
            // healthy documents lazy.
            for plan in plans {
                guard var snapshot = try await persistence.loadDocument(planID: plan.id)
                else { continue }
                let normalizedLimit = Self.normalizedLocalEditLimit(
                    snapshot.localEditLimit,
                    pendingCount: snapshot.pendingOperationIDs.count
                )
                if normalizedLimit != snapshot.localEditLimit {
                    snapshot = SharedPlanDocumentSnapshot(
                        planID: snapshot.planID,
                        replicaID: snapshot.replicaID,
                        actorID: snapshot.actorID,
                        document: snapshot.document,
                        pendingOperationIDs: snapshot.pendingOperationIDs,
                        syncIssue: snapshot.syncIssue,
                        localEditLimit: normalizedLimit,
                        offlineMutationAuthority: snapshot.offlineMutationAuthority,
                        membershipGeneration: snapshot.membershipGeneration
                    )
                    try await persistence.saveMutation(plan: plan, document: snapshot)
                }
                guard snapshot.syncIssue != nil || snapshot.localEditLimit != nil else {
                    continue
                }
                documentSnapshots[plan.id] = snapshot
                updateLocalEditLimit(planID: plan.id, snapshot: snapshot)
            }
            let orphaned = try await persistence.loadOrphanedDocuments(
                excludingPlanIDs: Set(plans.map(\.id))
            )
            for snapshot in orphaned {
                documentSnapshots[snapshot.planID] = snapshot
            }
            let loadedArchivedRecoveries = try await archivedRecoveryTask
            archivedRecoveries = Dictionary(
                uniqueKeysWithValues: loadedArchivedRecoveries.map {
                    ($0.id, $0)
                }
            )
            for write in quarantinedRESTWrites {
                restWriteIssues[write.id] = Self.issueMessage(for: write)
            }
            let loadedNotifications = try await cachedNotifications
            let loadedNotificationReadIntents = try await notificationReadIntents
            let notificationIDs = Set(loadedNotifications.map(\.id))
            guard notificationIDs.count == loadedNotifications.count,
                  loadedNotifications.allSatisfy({
                      Self.isCanonicalNotificationID($0.id)
                          && Self.isCanonicalUUIDString($0.planID)
                  }),
                  Set(loadedNotificationReadIntents).count
                    == loadedNotificationReadIntents.count,
                  loadedNotificationReadIntents.allSatisfy({
                      Self.isCanonicalNotificationID($0)
                          && notificationIDs.contains($0)
                  })
            else { throw SharedPlanError.persistenceFailed }
            notifications = loadedNotifications
            notificationReadQueue = loadedNotificationReadIntents
            // The last complete member list of each plan stands until this
            // session fetches a fresh one. The server checks membership of
            // every buyer again when the edits arrive.
            let memberLists = (try? await persistence.loadMemberLists()) ?? [:]
            for plan in plans where membersByPlanID[plan.id] == nil {
                guard let members = memberLists[plan.id] else { continue }
                membersByPlanID[plan.id] = members
                allocationMemberAuthorityPlanIDs.insert(plan.id)
            }
            pendingNotificationReadIDs = Set(notificationReadQueue)
            isLoaded = true
            await drainRESTOutbox()
            await drainNotificationReadOutbox()
        } catch {
            issueMessage = error.localizedDescription
        }
    }

    /// Fetches the plan list and merges it into the cache. Returns whether
    /// the server's list arrived; false when the fetch failed (the cache
    /// stays) or when the call did nothing because local storage has not
    /// loaded yet, a refresh was already under way, or the account's data is
    /// being cleared.
    @discardableResult
    func refresh() async -> Bool {
        if !isLoaded { await load() }
        // Never reconcile a server list against an unloaded cache/outbox or
        // latch durableStorageAvailable = false while local open is retrying.
        guard isLoaded, !isRefreshing, !isClearingUserData else { return false }
        isRefreshing = true
        await acquireAuthorityOperation()
        var shouldDrainAfterRefresh = true
        var fetchedPlans = false
        do {
            var refreshIssue: String?
            let fetched = try await remote.fetchPlans()
            // The list of a different account that signed in meanwhile would
            // mark every plan here as one this person was removed from.
            guard actorUserID() != nil else { throw CancellationError() }
            fetchedPlans = true
            planListUnavailable = false
            let reinstated = fetched.compactMap { plan -> (
                SharedPlan,
                SharedPlanDocumentSnapshot
            )? in
                // Only the authoritative list can restore edit access.
                // A cached role or an optimistic reopen is insufficient.
                guard let snapshot = documentSnapshots[plan.id],
                      snapshot.syncIssue == .membershipRevoked || snapshot.syncIssue == .roleChanged,
                      plan.lifecycle == .active, plan.role == .owner || plan.role == .editor
                else { return nil }
                return (plan, snapshot)
            }
            let visiblePlanIDs = Set(fetched.map(\.id))
            let removedPlanIDs = Set(plans.map(\.id)).subtracting(visiblePlanIDs)
            let newlyQuarantined = pendingRESTWrites.compactMap { write -> SharedPlanRESTWrite? in
                guard Self.isMetadataWrite(write.kind),
                      !visiblePlanIDs.contains(write.planID)
                else { return nil }
                return write.quarantined(for: .membershipRevoked)
            }
            let newlyQuarantinedIDs = Set(newlyQuarantined.map(\.id))
            let remainingPending = pendingRESTWrites.filter {
                !newlyQuarantinedIDs.contains($0.id)
            }
            let allQuarantined = Self.mergingQuarantinedWrites(
                quarantinedRESTWrites,
                newlyQuarantined
            )
            let merged = Self.merged(
                remote: fetched,
                local: plans,
                pendingWrites: remainingPending
            )
            // Authority is fail-closed in memory as soon as the server omits a
            // plan, even if the following durability transaction fails.
            plans = merged
            pendingRESTWrites = remainingPending
            quarantinedRESTWrites = allQuarantined
            for planID in removedPlanIDs {
                syncCoordinatorBindings[planID] = nil
                if let coordinator = syncCoordinators.removeValue(forKey: planID) {
                    updateBackgroundUploadTime()
                    await coordinator.stop()
                }
                syncStatuses[planID] = .quarantined(.membershipRevoked)
            }
            for write in newlyQuarantined {
                restWriteIssues[write.id] = Self.issueMessage(for: write)
            }
            do {
                var recoveries: [SharedPlanDocumentSnapshot] = []
                for planID in removedPlanIDs {
                    let existing: SharedPlanDocumentSnapshot?
                    if let loaded = documentSnapshots[planID] {
                        existing = loaded
                    } else {
                        existing = try await persistence.loadDocument(planID: planID)
                    }
                    guard let existing else { continue }
                    let recovery = SharedPlanDocumentSnapshot(
                        planID: existing.planID,
                        replicaID: existing.replicaID,
                        actorID: existing.actorID,
                        document: existing.document,
                        pendingOperationIDs: existing.pendingOperationIDs,
                        syncIssue: .membershipRevoked,
                        localEditLimit: existing.localEditLimit,
                        offlineMutationAuthority: existing.offlineMutationAuthority,
                        membershipGeneration: existing.membershipGeneration
                    )
                    recoveries.append(recovery)
                }
                try await persistence.reconcileCachedPlans(
                    merged,
                    quarantinedWrites: newlyQuarantined,
                    recoveryDocuments: recoveries
                )
                for recovery in recoveries {
                    documentSnapshots[recovery.planID] = recovery
                }
            } catch {
                durableStorageAvailable = false
                refreshIssue = error.localizedDescription
                shouldDrainAfterRefresh = false
            }
            if durableStorageAvailable {
                var reinstatementIssue: String?
                for (remotePlan, revokedSnapshot) in reinstated {
                    let archivedIntents = quarantinedRESTWrites.filter {
                        $0.planID == remotePlan.id
                            && $0.quarantineReason == .membershipRevoked
                    }
                    do {
                        let bootstrap = try await remote.fetchSyncBootstrap(planID: remotePlan.id)
                        let freshReplicaID = UUID()
                        let rebuilt = try await validatedBootstrapDocument(
                            bootstrap,
                            for: remotePlan,
                            replicaID: freshReplicaID
                        )
                        var reinstatedPlan = remotePlan
                        reinstatedPlan.circleKeys = try await rebuilt.circleKeys()
                        let newSnapshot = await rebuilt.snapshot(pendingOperationIDs: [])
                        let recovery = ArchivedSharedPlanRecovery(
                            id: UUID(),
                            snapshot: revokedSnapshot,
                            metadataIntents: archivedIntents
                        )
                        // A session that a sync error ended still holds the
                        // revoked replica. It must never start again.
                        await detachSyncCoordinator(planID: remotePlan.id)
                        do {
                            try await persistence.replaceReinstatedPlan(
                                reinstatedPlan,
                                document: newSnapshot,
                                retaining: recovery
                            )
                        } catch {
                            durableStorageAvailable = false
                            shouldDrainAfterRefresh = false
                            throw error
                        }
                        archivedRecoveries[recovery.id] = recovery
                        let archivedIntentIDs = Set(archivedIntents.map(\.id))
                        quarantinedRESTWrites.removeAll {
                            archivedIntentIDs.contains($0.id)
                        }
                        for intent in archivedIntents { restWriteIssues[intent.id] = nil }
                        documents[remotePlan.id] = rebuilt
                        documentSnapshots[remotePlan.id] = newSnapshot
                        updateLocalEditLimit(planID: remotePlan.id, snapshot: newSnapshot)
                        upsert(reinstatedPlan)
                        // A foreground hold or a visible plan can outlive a
                        // failed bootstrap. Only the fresh replica may resume.
                        syncDiagnostics.repaired(planID: remotePlan.id, action: .reinstate)
                        resumeSyncAfterRecovery(planID: remotePlan.id)
                    } catch {
                        reportSyncError(error, stage: .reinstate, planID: remotePlan.id)
                        reinstatementIssue = error.localizedDescription
                        if !durableStorageAvailable { break }
                    }
                }
                if let reinstatementIssue {
                    refreshIssue = reinstatementIssue
                }
            }
            if let refreshIssue {
                issueMessage = refreshIssue
            } else if shouldDrainAfterRefresh {
                issueMessage = nil
            }
        } catch {
            // The durable cache remains fully usable offline. Avoid replacing a
            // useful screen with a transient network error. A cancelled refresh
            // is no error: the Shared Plans screen restarts its refresh task
            // when the catalog opens during the first fetch.
            if plans.isEmpty, !SharedPlanErrorHandling.isCancellation(error) {
                planListUnavailable = true
            }
        }
        releaseAuthorityOperation()
        isRefreshing = false
        let waiters = refreshEndWaiters
        refreshEndWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        if shouldDrainAfterRefresh {
            await drainRESTOutbox()
        }
        return fetchedPlans
    }

    /// Fetches the plan list for a decision that rests on it, such as
    /// Delete Account's warning about plans that end for other people, and
    /// returns whether the list in `plans` now comes from the server. A
    /// refresh already under way is waited for and followed by one of this
    /// call's own, so the answer never rests on a fetch that failed or that
    /// another screen started earlier. False means the list is unknown: the
    /// cache may be empty or out of date.
    func refreshPlansForDecision() async -> Bool {
        if !isLoaded { await load() }
        while isRefreshing {
            await withCheckedContinuation { continuation in
                refreshEndWaiters.append(continuation)
            }
        }
        return await refresh()
    }

    func createAvailability(comiketNo: Int) -> SharedPlanCreateAvailability {
        let pendingCreates = pendingRESTWrites.filter {
            $0.kind == .create && $0.comiketNo == comiketNo
        }.count
        return SharedPlanCreateAvailability(
            activeOwnedCount: plans.filter {
                $0.comiketNo == comiketNo && $0.isOwnedActive
            }.count + pendingCreates
        )
    }

    @discardableResult
    func createPlan(
        name: String,
        comiketNo: Int,
        now: Date = Date()
    ) async throws -> SharedPlan {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        let name = try SharedPlanValidation.normalizedPlanName(name)
        guard createAvailability(comiketNo: comiketNo).canCreate else {
            throw SharedPlanError.planLimitReached(comiketNo: comiketNo)
        }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        AppTrack.userIntent(
            .sharedPlanCreated,
            data: ["comiket_no": comiketNo]
        )
        let requestID = UUID()
        let write = SharedPlanRESTWrite(
            id: requestID,
            planID: "pending-create:\(requestID.uuidString.lowercased())",
            kind: .create,
            baseRevision: nil,
            name: name,
            comiketNo: comiketNo,
            inviteToken: nil,
            createdAt: now
        )
        // Persist the idempotent request before network I/O. No editable local
        // plan is exposed until the service returns its UUID and exact root.
        let trace = Workflow(.plan)
        trace.phase("plans.persist")
        do {
            try await persistence.saveRESTWrite(write)
        } catch {
            trace.finish(.failure(error))
            throw error
        }
        pendingRESTWrites.append(write)
        trace.phase("plans.confirm")
        do {
            let plan = try await completePendingCreate(write)
            trace.finish(.success)
            return plan
        } catch {
            trace.finish(.failure(error), [.queued: pendingRESTWrites.contains { $0.id == requestID } ? 1 : 0])
            scheduleOutboxDrain()
            throw error
        }
    }

    /// Drains in creation order and stops at the first failure so later writes
    /// cannot overtake a revision-dependent predecessor.
    func drainRESTOutbox() async {
        guard !isClearingUserData else { return }
        guard !isDrainingOutbox else {
            await withCheckedContinuation { continuation in
                outboxDrainWaiters.append(continuation)
            }
            return
        }
        isDrainingOutbox = true
        await acquireAuthorityOperation()
        let batch = pendingRESTWrites.isEmpty ? nil : Workflow(.outbox, [.count: pendingRESTWrites.count])
        if let oldest = pendingRESTWrites.map(\.createdAt).min() {
            batch?.set(.oldestSeconds, max(0, Int(-oldest.timeIntervalSinceNow)))
        }
        var drainOutcome: ResultCode?
        defer {
            let remaining = pendingRESTWrites.count
            batch?.finish(drainOutcome ?? (remaining == 0 ? .success : .pending), [.pending: remaining])
            releaseAuthorityOperation()
            isDrainingOutbox = false
            let waiters = outboxDrainWaiters
            outboxDrainWaiters.removeAll()
            waiters.forEach { $0.resume() }
            fetchPlanListAfterJoin()
        }
        guard !isClearingUserData else { return }
        // A retry can start after this account's session expired and a
        // different account signed in. The writes then wait for their account.
        while !isClearingUserData,
              actorUserID() != nil,
              let write = pendingRESTWrites.sorted(by: Self.writeOrder).first
        {
            do {
                switch write.kind {
                case .create:
                    _ = try await completePendingCreate(write)
                case .rename:
                    guard let name = write.name, let baseRevision = write.baseRevision else {
                        throw SharedPlanError.persistenceFailed
                    }
                    let result = try await remote.renamePlan(
                        id: write.planID,
                        requestID: write.id,
                        baseRevision: baseRevision,
                        name: name
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                case .archive:
                    guard let baseRevision = write.baseRevision else {
                        throw SharedPlanError.persistenceFailed
                    }
                    let result = try await remote.archivePlan(
                        id: write.planID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                case .reopen:
                    guard let baseRevision = write.baseRevision else {
                        throw SharedPlanError.persistenceFailed
                    }
                    let result = try await remote.reopenPlan(
                        id: write.planID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                case .acceptInvitation:
                    guard let token = try await inviteCapabilityVault.token(requestID: write.id) else {
                        let quarantined = write.quarantined(
                            for: .terminalFailure,
                            code: "invite_capability_missing",
                            message: String(localized: "Open the invitation link again.")
                        )
                        try await persistence.saveQuarantinedRESTWrites(
                            [quarantined],
                            currentPlan: nil
                        )
                        pendingRESTWrites.removeAll { $0.id == write.id }
                        quarantinedRESTWrites = Self.mergingQuarantinedWrites(
                            quarantinedRESTWrites,
                            [quarantined]
                        )
                        restWriteIssues[write.id] = Self.issueMessage(for: quarantined)
                        batch?.increment(.quarantined)
                        drainOutcome = .quarantined
                        continue
                    }
                    // The Keychain read takes time; see the loop condition.
                    guard actorUserID() != nil else { continue }
                    // A request from an earlier launch has no link here yet.
                    joinLinks[write.id] = token
                    let result = try await remote.acceptInvitation(
                        token: token,
                        requestID: write.id
                    )
                    try validateReceipt(result.receipt, for: write)
                    guard result.plan.revision >= result.receipt.resultRevision else {
                        throw SharedPlanError.persistenceFailed
                    }
                    if try await holdsDocument(planID: result.plan.id) {
                        // The service answers a second Join by a member
                        // with success. The plan keeps the document this
                        // device has: the edits that have not reached the
                        // service exist only there.
                        try await discardAcceptedInvitationWrite(write)
                        if !plans.contains(where: { $0.id == result.plan.id })
                            || documentSnapshots[result.plan.id]?.syncIssue == .membershipRevoked
                        {
                            // A copy kept from a plan this person was
                            // removed from. The plan list brings the plan
                            // back and sets that copy aside (`refresh`).
                            needsPlanListAfterJoin = true
                        }
                    } else {
                        try await bootstrapAcceptedPlan(result.plan, removing: write)
                    }
                    recordJoinOutcome(.joined(planID: result.plan.id), requestID: write.id)
                case .revokeMember:
                    guard let userID = write.targetUserID,
                          let baseRevision = write.baseRevision
                    else { throw SharedPlanError.persistenceFailed }
                    let result = try await remote.revokeMember(
                        planID: write.planID,
                        userID: userID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                    await refreshMembersAfterMutation(planID: write.planID)
                case .reinstateMember:
                    guard let userID = write.targetUserID,
                          let baseRevision = write.baseRevision
                    else { throw SharedPlanError.persistenceFailed }
                    let result = try await remote.reinstateMember(
                        planID: write.planID,
                        userID: userID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                    await refreshMembersAfterMutation(planID: write.planID)
                case .transferOwnership:
                    guard let userID = write.targetUserID,
                          let baseRevision = write.baseRevision
                    else { throw SharedPlanError.persistenceFailed }
                    let result = try await remote.transferOwnership(
                        planID: write.planID,
                        newOwnerUserID: userID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    try await acknowledgeMetadataWrite(write, result: result)
                    await refreshMembersAfterMutation(planID: write.planID)
                case .createInvitation:
                    guard let baseRevision = write.baseRevision,
                          let expiresAt = write.expiresAt
                    else { throw SharedPlanError.persistenceFailed }
                    if let protected = createdInvitations[write.id] {
                        try await acknowledgeCreatedInvitation(write, result: protected)
                    } else {
                        let result = try await remote.createInvitation(
                            planID: write.planID,
                            requestID: write.id,
                            baseRevision: baseRevision,
                            expiresAt: expiresAt
                        )
                        guard Self.isStructurallyValidCreatedInvitation(result) else {
                            throw SharedPlanError.persistenceFailed
                        }
                        try validateCreatedInvitation(result, for: write)
                        try await createdInvitationVault.save(result)
                        createdInvitations[write.id] = result
                        try await acknowledgeCreatedInvitation(write, result: result)
                    }
                case .revokeInvitation:
                    guard let invitationID = write.invitationID,
                          let baseRevision = write.baseRevision
                    else { throw SharedPlanError.persistenceFailed }
                    let result = try await remote.revokeInvitation(
                        planID: write.planID,
                        invitationID: invitationID,
                        requestID: write.id,
                        baseRevision: baseRevision
                    )
                    _ = advanceInvitationCollectionGeneration(planID: write.planID)
                    try await acknowledgeMetadataWrite(write, result: result)
                    invitationNextCursorByPlanID[write.planID] = nil
                    if var invitations = invitationsByPlanID[write.planID],
                       let index = invitations.firstIndex(where: {
                           $0.invitationID == invitationID
                       })
                    {
                        let invitation = invitations[index]
                        invitations[index] = SharedPlanInvitation(
                            invitationID: invitation.invitationID,
                            createdByUserID: invitation.createdByUserID,
                            currentUserCanRevoke: invitation.currentUserCanRevoke,
                            expiresAt: invitation.expiresAt,
                            revokedAt: result.plan.updatedAt,
                            createdAt: invitation.createdAt
                        )
                        invitationsByPlanID[write.planID] = invitations
                    }
                }
                restWriteIssues[write.id] = nil
                let operation: Work = switch write.kind {
                case .create: .plan
                case .createInvitation: .invite
                case .acceptInvitation: .join
                default: .administration
                }
                Telemetry.shared.record(operation, .success, [.ageSeconds: max(0, Int(-write.createdAt.timeIntervalSinceNow))])
            } catch let error as CominaviServiceError {
                batch?.increment(.failed)
                if write.kind == .acceptInvitation || write.kind == .createInvitation {
                    Telemetry.shared.record(write.kind == .acceptInvitation ? .join : .invite,
                                            Self.isTransientRESTError(error) ? .pending : .failure(error))
                }
                if case .revisionConflict(
                    _, _, let currentRevision, let currentPlan
                ) = error {
                    do {
                        batch?.increment(.conflicted)
                        drainOutcome = .conflict
                        try await quarantineRevisionConflict(
                            startingWith: write,
                            currentRevision: currentRevision,
                            currentPlan: currentPlan
                        )
                        continue
                    } catch {
                        restWriteIssues[write.id] = error.localizedDescription
                        break
                    }
                }
                if write.kind == .acceptInvitation,
                   Self.isTerminalInvitationError(error)
                {
                    do {
                        try await discardInvitationWrite(write)
                        drainOutcome = .rejected
                        restWriteIssues[write.id] = error.localizedDescription
                        recordJoinOutcome(.refused(SharedPlanJoinRefusal(error)), requestID: write.id)
                        continue
                    } catch {
                        restWriteIssues[write.id] = error.localizedDescription
                        break
                    }
                }
                if Self.isTerminalRESTError(error) {
                    do {
                        try await quarantineTerminalFailure(write, error: error)
                        batch?.increment(.quarantined)
                        drainOutcome = .quarantined
                        continue
                    } catch {
                        restWriteIssues[write.id] = error.localizedDescription
                        break
                    }
                }
                if Self.isTransientRESTError(error) {
                    scheduleTransientOutboxRetry()
                }
                restWriteIssues[write.id] = error.localizedDescription
                // 409/422 require user-visible reconciliation; transient and
                // offline failures retain the exact same durable request too.
                break
            } catch {
                batch?.increment(.failed)
                drainOutcome = .failure(error)
                if error is URLError {
                    scheduleTransientOutboxRetry()
                }
                restWriteIssues[write.id] = error.localizedDescription
                break
            }
        }
        if pendingRESTWrites.isEmpty {
            outboxRetryAttempt = 0
            outboxRetryTask?.cancel()
            outboxRetryTask = nil
        }
    }

    func networkBecameReachable() async {
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        outboxRetryAttempt = 0
        notificationReadRetryTask?.cancel()
        notificationReadRetryTask = nil
        notificationReadRetryAttempt = 0
        if let waiting = planListAfterJoinTask {
            waiting.cancel()
            await waiting.value
            fetchPlanListAfterJoin()
        }
        await drainRESTOutbox()
        await drainNotificationReadOutbox()
        for (planID, coordinator) in syncCoordinators
        where Self.permitsSync(documentSnapshots[planID]?.syncIssue) {
            // A screen can close and stop its session while an earlier
            // restart runs. Nothing would ever stop that session again.
            guard syncCoordinators[planID] === coordinator else { continue }
            await coordinator.restartAfterNetworkRecovery()
        }
    }

    /// The app goes to the background. With an edit that the server does
    /// not have yet, on a session that can send it, the app asks iOS for
    /// time to send it before it is suspended.
    func sceneEnteredBackground() {
        changeBackgroundUploadTime {
            $0.sceneEnteredBackground(hasUnsentEdits: !planIDsWithUnsentEditsOnASession.isEmpty)
        }
    }

    /// The app is active again: it needs no background time. This does not
    /// wait for any other work, so a second stay in the background that
    /// follows at once starts from a clean state.
    func sceneLeftBackground() {
        changeBackgroundUploadTime { $0.sceneBecameActive() }
    }

    /// The plans with an edit that a sync session can still send: one that
    /// connects, or one on which the server allows edits.
    private var planIDsWithUnsentEditsOnASession: [String] {
        syncCoordinators.keys.filter { planID in
            guard let snapshot = documentSnapshots[planID],
                  !snapshot.pendingOperationIDs.isEmpty,
                  Self.permitsSync(snapshot.syncIssue)
            else { return false }
            switch syncStatuses[planID] {
            case .connecting, .reconnecting,
                 .connected(true, _),
                 .synchronized(true, _):
                return true
            default:
                return false
            }
        }
    }

    /// Ends the background time when no session has an unsent edit any
    /// more, and asks for it when one appears in the background.
    private func updateBackgroundUploadTime() {
        changeBackgroundUploadTime {
            $0.update(hasUnsentEdits: !planIDsWithUnsentEditsOnASession.isEmpty)
        }
    }

    private func changeBackgroundUploadTime(
        _ change: (SharedPlanBackgroundUploadTime) -> Void
    ) {
        let wasHoldingTime = backgroundUploadTime.isHoldingTime
        change(backgroundUploadTime)
        if !wasHoldingTime, backgroundUploadTime.isHoldingTime {
            let coordinators = planIDsWithUnsentEditsOnASession.compactMap { syncCoordinators[$0] }
            Task {
                for coordinator in coordinators { await coordinator.endReconnectDelay() }
            }
        }
        stopSessionsKeptForUpload()
    }

    /// Stops the sessions that only the background time kept, once that time
    /// is over and nothing holds them again.
    private func stopSessionsKeptForUpload() {
        guard !backgroundUploadTime.isHoldingTime, !planIDsKeptForUpload.isEmpty else { return }
        let planIDs = planIDsKeptForUpload
        planIDsKeptForUpload.removeAll()
        // Not from here: the caller can be a callback of the coordinator
        // that is stopped.
        Task {
            for planID in planIDs where !isSyncHeld(planID: planID) {
                await stopSyncSession(planID: planID)
            }
        }
    }

    private func isSyncHeld(planID: String) -> Bool {
        explicitSyncPlanIDs.contains(planID) || (syncHoldCounts[planID] ?? 0) > 0
    }

    /// A stay in the background at least this long counts as a long
    /// absence: iOS suspended the app, and nothing read the sockets.
    static let longBackgroundStaySeconds: TimeInterval = 30

    /// The app is in the foreground again, after `secondsInBackground` in
    /// the background, or nil when it was only inactive. Each sync session
    /// that may run checks its socket, or starts again after a long
    /// absence, so the member does not look at a board that a dead socket
    /// no longer updates.
    func sceneBecameActive(secondsInBackground: TimeInterval?) async {
        let afterLongAbsence = (secondsInBackground ?? 0) >= Self.longBackgroundStaySeconds
        for (planID, coordinator) in syncCoordinators
        where Self.permitsSync(documentSnapshots[planID]?.syncIssue) {
            await coordinator.appBecameActive(afterLongAbsence: afterLongAbsence)
        }
    }

    /// Starts the plan's sync session for a screen that shows it. The
    /// session runs while any screen asked for it here or a `holdSync` is
    /// active (design §9.5).
    func startSync(planID: String) async {
        explicitSyncPlanIDs.insert(planID)
        await startSyncSession(planID: planID)
    }

    /// Keeps the plan's sync session running until the calling task is
    /// cancelled: the Shared Plans tab holds its selected plan while it is
    /// visible, and the app holds it in the foreground on event days, so
    /// friends' changes arrive before a screen opens and a screen that
    /// closes does not end the session under another (design §9.5).
    func holdSync(planID: String) async {
        syncHoldCounts[planID, default: 0] += 1
        await startSyncSession(planID: planID)
        let (cancellation, continuation) = AsyncStream<Never>.makeStream()
        // Ends when this task is cancelled.
        for await _ in cancellation {}
        continuation.finish()
        let remaining = (syncHoldCounts[planID] ?? 1) - 1
        syncHoldCounts[planID] = remaining > 0 ? remaining : nil
        guard !isSyncHeld(planID: planID) else { return }
        // The event-day hold ends when the app goes to the background. An
        // edit that is still on its way keeps the session for as long as
        // iOS lets the app run.
        if backgroundUploadTime.isHoldingTime,
           planIDsWithUnsentEditsOnASession.contains(planID)
        {
            planIDsKeptForUpload.insert(planID)
            return
        }
        await stopSyncSession(planID: planID)
    }

    private func startSyncSession(planID: String) async {
        guard !isClearingUserData, actorUserID() != nil else { return }
        if let issue = documentSnapshots[planID]?.syncIssue,
           !Self.permitsSync(issue)
        {
            syncStatuses[planID] = .quarantined(issue)
            return
        }
        if let existing = syncCoordinators[planID] {
            await existing.start()
            return
        }
        guard let syncRequestAuthorizer else {
            syncStatuses[planID] = .quarantined(.unavailable(
                String(localized: "Cannot connect to the Shared Plan.")
            ))
            return
        }

        await acquireAuthorityOperation()
        await acquireContentOperation()
        // A hold and a screen can ask at the same moment; the first one in
        // creates the session.
        if let existing = syncCoordinators[planID] {
            releaseContentOperation()
            releaseAuthorityOperation()
            await existing.start()
            return
        }
        let document: SharedPlanAutomergeDocument
        do {
            let currentPlan = try plan(id: planID)
            guard currentPlan.lifecycle == .active,
                  [.owner, .editor].contains(currentPlan.role)
            else { throw SharedPlanError.insufficientRole }
            document = try await self.document(for: planID)
            if let issue = documentSnapshots[planID]?.syncIssue,
               !Self.permitsSync(issue)
            {
                throw Self.error(for: issue)
            }
        } catch {
            releaseContentOperation()
            releaseAuthorityOperation()
            // The person went to another plan while this one was being
            // fetched for the first time. Nothing failed.
            guard !SharedPlanErrorHandling.isCancellation(error) else { return }
            issueMessage = error.localizedDescription
            return
        }
        releaseContentOperation()
        releaseAuthorityOperation()

        // A queued restart can outlive its screen while waiting for the
        // refresh lock or reading the document from disk.
        guard !isClearingUserData, actorUserID() != nil,
              explicitSyncPlanIDs.contains(planID) || (syncHoldCounts[planID] ?? 0) > 0
        else { return }
        let bindingID = UUID()
        let session = SharedPlanSyncSession(planID: planID, document: document)
        let callbacks = SharedPlanSyncCoordinatorCallbacks(
            pendingOperationCount: { [weak self] in
                await self?.pendingOperationCount(
                    planID: planID,
                    bindingID: bindingID
                ) ?? 0
            },
            generateOutboundFrame: { [weak self] session in
                guard let self else { throw CancellationError() }
                return try await self.generateSyncFrame(
                    session,
                    planID: planID,
                    bindingID: bindingID
                )
            },
            receiveServerFrame: { [weak self] session, frame in
                guard let self else { throw CancellationError() }
                return try await self.receiveSyncFrame(
                    frame,
                    session: session,
                    planID: planID,
                    bindingID: bindingID
                )
            },
            receiveAcknowledgement: { [weak self] session, acknowledgement in
                guard let self else { throw CancellationError() }
                return try await self.receiveSyncAcknowledgement(
                    acknowledgement,
                    session: session,
                    planID: planID,
                    bindingID: bindingID
                )
            },
            receiveError: { [weak self] error in
                await self?.handleSyncError(
                    error,
                    planID: planID,
                    bindingID: bindingID
                )
            },
            updateStatus: { [weak self] status in
                await self?.updateSyncStatus(
                    status,
                    planID: planID,
                    bindingID: bindingID
                )
            },
            reportFailure: { [weak self] failure in
                await self?.reportBoundFailure(failure, planID: planID, bindingID: bindingID)
            }
        )
        let coordinator = SharedPlanSyncCoordinator(
            planID: planID,
            authorizer: syncRequestAuthorizer,
            connector: syncConnector,
            session: session,
            callbacks: callbacks
        )
        syncCoordinatorBindings[planID] = bindingID
        syncCoordinators[planID] = coordinator
        await coordinator.start()
    }

    /// The screen that called `startSync` closed. The session keeps running
    /// while a `holdSync` is active.
    func stopSync(planID: String) async {
        explicitSyncPlanIDs.remove(planID)
        guard (syncHoldCounts[planID] ?? 0) == 0 else { return }
        await stopSyncSession(planID: planID)
    }

    private func stopSyncSession(planID: String) async {
        syncCoordinatorBindings[planID] = nil
        guard let coordinator = syncCoordinators.removeValue(forKey: planID) else {
            syncStatuses[planID] = .idle
            return
        }
        updateBackgroundUploadTime()
        await coordinator.stop()
        // A hold can start a new session during the stop.
        if syncCoordinators[planID] == nil { syncStatuses[planID] = .idle }
    }

    func activeSyncDocumentIdentity(
        planID: String
    ) async -> SharedPlanSyncDocumentIdentity? {
        guard let coordinator = syncCoordinators[planID] else { return nil }
        return await coordinator.documentIdentity()
    }

    func clearUserData() async {
        isClearingUserData = true
        invalidateCollectionRequests()
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        notificationReadRetryTask?.cancel()
        notificationReadRetryTask = nil
        let coordinators = Array(syncCoordinators.values)
        syncCoordinators.removeAll()
        syncCoordinatorBindings.removeAll()
        updateBackgroundUploadTime()
        syncDiagnostics.reset()
        automaticResolver.forgetAll()
        unconfirmedRotatedReplicaIDs.removeAll()
        rejectedReplicaIDs.removeAll()
        for coordinator in coordinators { await coordinator.stop() }
        if isDrainingOutbox {
            await withCheckedContinuation { continuation in
                outboxDrainWaiters.append(continuation)
            }
        }
        if isDrainingNotificationReadOutbox {
            await withCheckedContinuation { continuation in
                notificationReadDrainWaiters.append(continuation)
            }
        }
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        do {
            try await persistence.removeAll()
        } catch {
            issueMessage = error.localizedDescription
        }
        do {
            try await inviteCapabilityVault.removeAll()
        } catch {
            issueMessage = error.localizedDescription
        }
        do {
            try await createdInvitationVault.removeAll()
        } catch {
            issueMessage = error.localizedDescription
        }
        plans.removeAll()
        pendingRESTWrites.removeAll()
        quarantinedRESTWrites.removeAll()
        documentSnapshots.removeAll()
        archivedRecoveries.removeAll()
        syncStatuses.removeAll()
        documents.removeAll()
        restWriteIssues.removeAll()
        unreportedJoinRefusals.removeAll()
        awaitedJoinOutcomes.removeAll()
        joinLinks.removeAll()
        needsPlanListAfterJoin = false
        planListAfterJoinTask?.cancel()
        membersByPlanID.removeAll()
        allocationMemberAuthorityPlanIDs.removeAll()
        memoDraftsByPlanID.removeAll()
        memoDraftsLoadedPlanIDs.removeAll()
        for continuations in editorProjectionContinuations.values {
            for continuation in continuations.values { continuation.finish() }
        }
        editorProjectionContinuations.removeAll()
        editorProjectionGenerations.removeAll()
        memberNextCursorByPlanID.removeAll()
        invitationsByPlanID.removeAll()
        invitationNextCursorByPlanID.removeAll()
        createdInvitations.removeAll()
        notifications.removeAll()
        notificationNextCursor = nil
        pendingNotificationReadIDs.removeAll()
        notificationReadIssues.removeAll()
        notificationReadQueue.removeAll()
        isLoaded = false
        isClearingUserData = false
    }

    func renamePlan(id: String, name: String, now: Date = Date()) async throws {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        var plan = try editablePlan(id: id, ownerOnly: true)
        let name = try SharedPlanValidation.normalizedPlanName(name)
        guard name != plan.name else { return }
        AppTrack.userIntent(
            .sharedPlanRenamed,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        let write = SharedPlanRESTWrite(
            id: UUID(),
            planID: id,
            kind: .rename,
            baseRevision: plan.revision,
            name: name,
            comiketNo: nil,
            inviteToken: nil,
            createdAt: now
        )
        plan.name = name
        plan.updatedAt = now
        try await persistence.savePlan(plan, write: write)
        pendingRESTWrites.append(write)
        upsert(plan)
        scheduleOutboxDrain()
    }

    func archivePlan(id: String, now: Date = Date()) async throws {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        var plan = try editablePlan(id: id, ownerOnly: true)
        guard plan.lifecycle != .archived else { return }
        AppTrack.userIntent(
            .sharedPlanArchived,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        let write = SharedPlanRESTWrite(
            id: UUID(),
            planID: id,
            kind: .archive,
            baseRevision: plan.revision,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            createdAt: now
        )
        plan.lifecycle = .archived
        plan.updatedAt = now
        try await persistence.savePlan(plan, write: write)
        pendingRESTWrites.append(write)
        upsert(plan)
        scheduleOutboxDrain()
    }

    func reopenPlan(id: String, now: Date = Date()) async throws {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        var plan = try editablePlan(id: id, ownerOnly: true, allowArchived: true)
        guard plan.lifecycle != .active else { return }
        guard createAvailability(comiketNo: plan.comiketNo).canCreate else {
            throw SharedPlanError.planLimitReached(comiketNo: plan.comiketNo)
        }
        AppTrack.userIntent(
            .sharedPlanReopened,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        let write = SharedPlanRESTWrite(
            id: UUID(),
            planID: id,
            kind: .reopen,
            baseRevision: plan.revision,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            createdAt: now
        )
        plan.lifecycle = .active
        plan.updatedAt = now
        try await persistence.savePlan(plan, write: write)
        pendingRESTWrites.append(write)
        upsert(plan)
        scheduleOutboxDrain()
    }

    @discardableResult
    func acceptInvitation(token: String, now: Date = Date()) async throws -> UUID {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard SharedPlanInvitationLink.isValid(token: token) else {
            throw SharedPlanError.invalidInvite
        }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        AppTrack.userIntent(.sharedPlanInvitationAccepted)
        let requestID = UUID()
        let write = SharedPlanRESTWrite(
            id: requestID,
            planID: "pending-invite:\(requestID.uuidString.lowercased())",
            kind: .acceptInvitation,
            baseRevision: nil,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            createdAt: now
        )
        let trace = Workflow(.join)
        do {
            try await inviteCapabilityVault.save(token: token, requestID: requestID)
        } catch {
            trace.finish(.failure(error))
            throw error
        }
        do {
            try await persistence.saveRESTWrite(write)
        } catch {
            trace.finish(.failure(error))
            try? await inviteCapabilityVault.remove(requestID: requestID)
            throw error
        }
        trace.finish(.queued)
        joinLinks[requestID] = token
        pendingRESTWrites.append(write)
        scheduleOutboxDrain()
        return requestID
    }

    /// Join from the sheet: saves the request, sends it, and says what
    /// became of it, so the sheet never closes on an unknown result. On a
    /// connection that does not answer within `patience` the result is
    /// `.waiting`: the request stays in the outbox and is sent again.
    func joinPlan(
        token: String,
        patience: Duration = .seconds(10),
        now: Date = Date()
    ) async throws -> SharedPlanJoinOutcome {
        // The stored outbox must be in memory before a request joins it.
        if !isLoaded { await load() }
        let requestID = try await acceptInvitation(token: token, now: now)
        awaitedJoinRequestIDs.insert(requestID)
        await drainRESTOutbox(waitingAtMost: patience, orUntilAnswerTo: requestID)
        awaitedJoinRequestIDs.remove(requestID)
        if let outcome = awaitedJoinOutcomes.removeValue(forKey: requestID) {
            return outcome
        }
        if pendingRESTWrites.contains(where: { $0.id == requestID }) { return .waiting }
        // Set aside without an answer from the service.
        return .refused(.other(
            restWriteIssues[requestID] ?? SharedPlanError.invalidInvite.localizedDescription
        ))
    }

    /// Whether this person is in the plan, read from the device first. A
    /// link opened on a cold start meets a store that has not loaded, and
    /// its empty list would send a member through Join again.
    func isMember(ofPlan planID: String) async -> Bool {
        if !isLoaded { await load() }
        return plans.contains { $0.id == planID }
    }

    /// The refusals of Joins that no sheet waited for, once.
    func takeUnreportedJoinRefusals() -> [SharedPlanJoinRefusal] {
        defer { unreportedJoinRefusals.removeAll() }
        return unreportedJoinRefusals
    }

    /// The sheet that waited for this refusal shows another link now, so the
    /// Shared Plans tab reports it.
    func reportJoinRefusalLater(_ refusal: SharedPlanJoinRefusal) {
        unreportedJoinRefusals.append(refusal)
    }

    /// Fetches the plan list for a Join that was accepted, until it arrives:
    /// the plan opens only from the list, and with the request answered
    /// nothing else would ask again on a bad connection.
    private func fetchPlanListAfterJoin() {
        guard needsPlanListAfterJoin, planListAfterJoinTask == nil else { return }
        planListAfterJoinTask = Task { @MainActor [weak self, planListRetryDelay] in
            var delay = planListRetryDelay
            while !Task.isCancelled {
                // `actorUserID` is nil once another account is signed in: its
                // plan list must not get into this store.
                guard let self, self.needsPlanListAfterJoin, !self.isClearingUserData,
                      self.actorUserID() != nil
                else { break }
                // A cancelled fetch can have the list and not the plan's
                // document; the next loop gets both.
                if await self.refreshPlansForDecision(), !Task.isCancelled {
                    self.needsPlanListAfterJoin = false
                    break
                }
                try? await Task.sleep(for: delay)
                delay = min(delay * 2, .seconds(30))
            }
            self?.planListAfterJoinTask = nil
        }
    }

    /// This device has a document for the plan, open or stored, whatever
    /// the plan list says.
    private func holdsDocument(planID: String) async throws -> Bool {
        if documents[planID] != nil || documentSnapshots[planID] != nil { return true }
        return try await persistence.loadDocument(planID: planID) != nil
    }

    private func recordJoinOutcome(_ outcome: SharedPlanJoinOutcome, requestID: UUID) {
        let link = joinLinks.removeValue(forKey: requestID)
        if awaitedJoinRequestIDs.contains(requestID) {
            awaitedJoinOutcomes[requestID] = outcome
            awaitedJoinSignals[requestID]?.finish()
        } else if case let .refused(refusal) = outcome {
            // An earlier request for the link that a sheet waits for now is
            // answered in the same drain. The person reads the reason in
            // the sheet, so it is not said a second time.
            let sheetSaysIt = link != nil && awaitedJoinRequestIDs.contains { joinLinks[$0] == link }
            if !sheetSaysIt { unreportedJoinRefusals.append(refusal) }
        }
    }

    /// Drains the outbox, and returns when the request has its answer, the
    /// drain ends, or `patience` has passed, whichever is first. The drain
    /// itself is never cut short.
    private func drainRESTOutbox(
        waitingAtMost patience: Duration,
        orUntilAnswerTo requestID: UUID
    ) async {
        let (ended, continuation) = AsyncStream.makeStream(of: Void.self)
        awaitedJoinSignals[requestID] = continuation
        defer { awaitedJoinSignals[requestID] = nil }
        Task { @MainActor [weak self] in
            await self?.drainRESTOutbox()
            continuation.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: patience)
            continuation.finish()
        }
        for await _ in ended {}
        timer.cancel()
    }

    func cancelInvitationAcceptance(requestID: UUID) async throws {
        guard let write = pendingRESTWrites.first(where: {
            $0.id == requestID && $0.kind == .acceptInvitation
        }) else { return }
        try await discardInvitationWrite(write)
    }

    func refreshNotifications(limit: Int = 50) async throws {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        notificationCollectionGeneration &+= 1
        let generation = notificationCollectionGeneration
        let page = try await remote.fetchNotifications(limit: limit, cursor: nil)
        guard generation == notificationCollectionGeneration else { return }
        try await persistence.saveNotifications(page.items)
        guard generation == notificationCollectionGeneration else { return }
        notifications = Self.mergingNotifications(notifications, page.items)
        notificationNextCursor = page.nextCursor
    }

    func loadMoreNotifications(limit: Int = 50) async throws {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        guard let cursor = notificationNextCursor else { return }
        let generation = notificationCollectionGeneration
        let page = try await remote.fetchNotifications(limit: limit, cursor: cursor)
        guard generation == notificationCollectionGeneration,
              notificationNextCursor == cursor
        else { return }
        try await persistence.saveNotifications(page.items)
        guard generation == notificationCollectionGeneration,
              notificationNextCursor == cursor
        else { return }
        notifications = Self.mergingNotifications(notifications, page.items)
        notificationNextCursor = page.nextCursor
    }

    func markNotificationRead(id: String, now: Date = Date()) async throws {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        guard Self.isCanonicalNotificationID(id),
              let notification = notifications.first(where: { $0.id == id })
        else { throw SharedPlanError.persistenceFailed }
        guard notification.readAt == nil,
              !pendingNotificationReadIDs.contains(id)
        else { return }
        try await persistence.saveNotificationReadIntent(eventID: id, createdAt: now)
        notificationReadQueue.append(id)
        pendingNotificationReadIDs.insert(id)
        scheduleNotificationReadDrain()
    }

    func drainNotificationReadOutbox() async {
        guard isLoaded, !isClearingUserData, !isDrainingNotificationReadOutbox else {
            return
        }
        isDrainingNotificationReadOutbox = true
        defer {
            isDrainingNotificationReadOutbox = false
            let waiters = notificationReadDrainWaiters
            notificationReadDrainWaiters.removeAll()
            for waiter in waiters { waiter.resume() }
        }
        while let eventID = notificationReadQueue.first,
              !isClearingUserData,
              actorUserID() != nil
        {
            do {
                let receipt = try await remote.markNotificationRead(id: eventID)
                guard receipt.id == eventID,
                      let notification = notifications.first(where: { $0.id == eventID }),
                      receipt.readAt >= notification.createdAt
                else {
                    throw SharedPlanError.persistenceFailed
                }
                try await persistence.acknowledgeNotificationRead(receipt)
                if let index = notifications.firstIndex(where: { $0.id == eventID }) {
                    notifications[index].readAt = notifications[index].readAt ?? receipt.readAt
                }
                notificationReadQueue.removeFirst()
                pendingNotificationReadIDs.remove(eventID)
                notificationReadIssues[eventID] = nil
                notificationReadRetryAttempt = 0
            } catch let error as CominaviServiceError {
                if Self.isTerminalNotificationReadError(error) {
                    do {
                        try await persistence.removeNotificationReadIntent(eventID: eventID)
                        notificationReadQueue.removeFirst()
                        pendingNotificationReadIDs.remove(eventID)
                        notificationReadIssues[eventID] = error.localizedDescription
                        continue
                    } catch {
                        notificationReadIssues[eventID] = error.localizedDescription
                        break
                    }
                }
                notificationReadIssues[eventID] = error.localizedDescription
                scheduleNotificationReadRetry()
                break
            } catch {
                notificationReadIssues[eventID] = error.localizedDescription
                scheduleNotificationReadRetry()
                break
            }
        }
        if notificationReadQueue.isEmpty {
            notificationReadRetryAttempt = 0
            notificationReadRetryTask?.cancel()
            notificationReadRetryTask = nil
        }
    }

    func refreshMembers(planID: String, limit: Int = 50) async throws {
        _ = try memberVisiblePlan(id: planID, allowArchived: true)
        allocationMemberAuthorityPlanIDs.remove(planID)
        let generation = advanceMemberCollectionGeneration(planID: planID)
        let page = try await remote.fetchMembers(
            planID: planID,
            limit: limit,
            cursor: nil
        )
        guard memberCollectionGenerations[planID] == generation else { return }
        membersByPlanID[planID] = page.items
        memberNextCursorByPlanID[planID] = page.nextCursor
    }

    func loadMoreMembers(planID: String, limit: Int = 50) async throws {
        _ = try memberVisiblePlan(id: planID, allowArchived: true)
        guard let cursor = memberNextCursorByPlanID[planID] else { return }
        let generation = memberCollectionGenerations[planID] ?? 0
        let page = try await remote.fetchMembers(
            planID: planID,
            limit: limit,
            cursor: cursor
        )
        guard (memberCollectionGenerations[planID] ?? 0) == generation,
              memberNextCursorByPlanID[planID] == cursor
        else { return }
        membersByPlanID[planID] = Self.mergingMembers(
            membersByPlanID[planID] ?? [],
            page.items
        )
        memberNextCursorByPlanID[planID] = page.nextCursor
    }

    /// Loads a complete, generation-consistent member authority for buyer
    /// assignment. Active membership is capped at 50 by the service, while an
    /// owner's removed-member history may require additional pages.
    func refreshAllAllocationMembers(planID: String) async throws {
        _ = try memberVisiblePlan(id: planID, allowArchived: true)
        allocationMemberAuthorityPlanIDs.remove(planID)
        let generation = advanceMemberCollectionGeneration(planID: planID)
        var cursor: String?
        var seenCursors: Set<String> = []
        var members: [SharedPlanMember] = []
        var pageCount = 0
        repeat {
            pageCount += 1
            guard pageCount <= 200 else { throw SharedPlanError.syncProtocolViolation }
            let page = try await remote.fetchMembers(
                planID: planID,
                limit: 50,
                cursor: cursor
            )
            guard memberCollectionGenerations[planID] == generation else { return }
            members = Self.mergingMembers(members, page.items)
            guard members.filter({ $0.membershipStatus == .active }).count <= 50 else {
                throw SharedPlanError.syncProtocolViolation
            }
            if let next = page.nextCursor {
                guard !next.isEmpty, seenCursors.insert(next).inserted else {
                    throw SharedPlanError.syncProtocolViolation
                }
            }
            cursor = page.nextCursor
        } while cursor != nil

        guard memberCollectionGenerations[planID] == generation else { return }
        membersByPlanID[planID] = members
        memberNextCursorByPlanID[planID] = nil
        allocationMemberAuthorityPlanIDs.insert(planID)
        // Kept for the next launch, which may have no network: claims for
        // other people and the board's names read this list (§8.1).
        try? await persistence.saveMemberList(members, planID: planID)
    }

    @discardableResult
    func revokeMember(
        planID: String,
        userID: String,
        now: Date = Date()
    ) async throws -> UUID {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let plan = try editablePlan(id: planID, ownerOnly: true)
        guard userID != actorUserID(), Self.isPublicUserID(userID) else {
            throw SharedPlanError.insufficientRole
        }
        AppTrack.userIntent(
            .sharedPlanMemberRevoked,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        return try await enqueueAdministrativeWrite(
            plan: plan,
            kind: .revokeMember,
            targetUserID: userID,
            now: now
        )
    }

    @discardableResult
    func reinstateMember(
        planID: String,
        userID: String,
        now: Date = Date()
    ) async throws -> UUID {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let plan = try editablePlan(id: planID, ownerOnly: true)
        guard Self.isPublicUserID(userID) else { throw SharedPlanError.insufficientRole }
        AppTrack.userIntent(
            .sharedPlanMemberReinstated,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        return try await enqueueAdministrativeWrite(
            plan: plan,
            kind: .reinstateMember,
            targetUserID: userID,
            now: now
        )
    }

    @discardableResult
    func transferOwnership(
        planID: String,
        newOwnerUserID: String,
        now: Date = Date()
    ) async throws -> UUID {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let plan = try editablePlan(id: planID, ownerOnly: true)
        guard let member = membersByPlanID[planID]?.first(where: {
            $0.userID == newOwnerUserID
        }), member.membershipStatus == .active, member.role == .editor
        else { throw SharedPlanError.insufficientRole }
        AppTrack.userIntent(
            .sharedPlanOwnershipTransferred,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        return try await enqueueAdministrativeWrite(
            plan: plan,
            kind: .transferOwnership,
            targetUserID: newOwnerUserID,
            now: now
        )
    }

    func refreshInvitations(planID: String, limit: Int = 50) async throws {
        _ = try memberVisiblePlan(id: planID, allowArchived: true)
        let generation = advanceInvitationCollectionGeneration(planID: planID)
        let page = try await remote.fetchInvitations(
            planID: planID,
            limit: limit,
            cursor: nil
        )
        guard invitationCollectionGenerations[planID] == generation else { return }
        invitationsByPlanID[planID] = page.items
        invitationNextCursorByPlanID[planID] = page.nextCursor
    }

    func loadMoreInvitations(planID: String, limit: Int = 50) async throws {
        _ = try memberVisiblePlan(id: planID, allowArchived: true)
        guard let cursor = invitationNextCursorByPlanID[planID] else { return }
        let generation = invitationCollectionGenerations[planID] ?? 0
        let page = try await remote.fetchInvitations(
            planID: planID,
            limit: limit,
            cursor: cursor
        )
        guard (invitationCollectionGenerations[planID] ?? 0) == generation,
              invitationNextCursorByPlanID[planID] == cursor
        else { return }
        invitationsByPlanID[planID] = Self.mergingInvitations(
            invitationsByPlanID[planID] ?? [],
            page.items
        )
        invitationNextCursorByPlanID[planID] = page.nextCursor
    }

    @discardableResult
    func createInvitation(
        planID: String,
        expiresAt: Date,
        now: Date = Date()
    ) async throws -> UUID {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let plan = try memberVisiblePlan(id: planID, allowArchived: false)
        let expiresAt = SharedPlanInvitationExpiration.canonical(expiresAt)
        guard expiresAt > SharedPlanInvitationExpiration.canonical(now) else {
            throw SharedPlanError.invalidInvite
        }
        AppTrack.userIntent(
            .sharedPlanInvitationCreated,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        return try await enqueueAdministrativeWrite(
            plan: plan,
            kind: .createInvitation,
            expiresAt: expiresAt,
            now: now
        )
    }

    @discardableResult
    func revokeInvitation(
        planID: String,
        invitationID: String,
        now: Date = Date()
    ) async throws -> UUID {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let plan = try memberVisiblePlan(id: planID, allowArchived: false)
        guard let invitation = invitationsByPlanID[planID]?.first(where: {
            $0.invitationID == invitationID
        }), invitation.currentUserCanRevoke
        else { throw SharedPlanError.insufficientRole }
        AppTrack.userIntent(
            .sharedPlanInvitationRevoked,
            data: [
                "comiket_no": plan.comiketNo,
            ]
        )
        return try await enqueueAdministrativeWrite(
            plan: plan,
            kind: .revokeInvitation,
            invitationID: invitationID,
            now: now
        )
    }

    func discardCreatedInvitation(requestID: UUID) async throws {
        guard createdInvitations[requestID] != nil else { return }
        try await createdInvitationVault.remove(requestID: requestID)
        createdInvitations[requestID] = nil
    }

    private func enqueueAdministrativeWrite(
        plan: SharedPlan,
        kind: SharedPlanRESTWriteKind,
        targetUserID: String? = nil,
        invitationID: String? = nil,
        expiresAt: Date? = nil,
        now: Date
    ) async throws -> UUID {
        let write = SharedPlanRESTWrite(
            id: UUID(),
            planID: plan.id,
            kind: kind,
            baseRevision: plan.revision,
            name: nil,
            comiketNo: nil,
            inviteToken: nil,
            targetUserID: targetUserID,
            invitationID: invitationID,
            expiresAt: expiresAt,
            createdAt: now
        )
        let trace = Workflow(kind == .createInvitation ? .invite : .administration)
        do {
            try await persistence.savePlan(plan, write: write)
            trace.finish(.queued)
        } catch {
            trace.finish(.failure(error))
            throw error
        }
        pendingRESTWrites.append(write)
        scheduleOutboxDrain()
        return write.id
    }

    @discardableResult
    func addCircle(
        _ key: SharedPlanCircleKey,
        to planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setCirclePresence(key, .active)
        )
    }

    /// Adds circles in one batch, one `circle.presence` operation each and
    /// one flush (design §5.8). With `need`, its circle and the want go in
    /// the same batch (§5.9). Circles already in the plan are skipped.
    /// Returns how many operations committed.
    @discardableResult
    func addCircles(
        _ keys: [SharedPlanCircleKey],
        wanting need: SharedPlanPurchaseNeed? = nil,
        at needCircle: SharedPlanCircleKey? = nil,
        to planID: String,
        now: Date = Date()
    ) async throws -> Int {
        await loadBoard(planID: planID)
        let inPlan = Set(
            boardSources[planID]?.circles
                .filter { $0.presence == .present }
                .map(\.key) ?? []
        )
        let mutations = SharedPlanWritePlanner.addCircles(
            keys,
            inPlan: inPlan,
            wanting: need,
            at: needCircle
        )
        let (completed, failure) = try await performBatch(mutations, planID: planID, now: now)
        if let failure, completed == 0 { throw failure }
        return completed
    }

    @discardableResult
    func removeCircle(
        _ key: SharedPlanCircleKey,
        from planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setCirclePresence(key, .removed)
        )
    }

    @discardableResult
    func updateMemo(
        _ memo: String,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .replaceMemo(memo, circle: key)
        )
    }

    func persistMemoDraft(_ draft: SharedPlanMemoDraft) async throws {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard draft.planID == draft.planID.lowercased(),
              Self.isCanonicalUUIDString(draft.planID),
              draft.generation > 0,
              draft.circle.comiketNo > 0,
              draft.circle.wcID > 0
        else { throw SharedPlanError.persistenceFailed }
        var retainedReplicaIDs = Set(
            documentSnapshots.values
                .filter { $0.planID == draft.planID }
                .map(\.replicaID)
        )
        retainedReplicaIDs.formUnion(
            archivedRecoveries.values
                .filter { $0.snapshot.planID == draft.planID }
                .map(\.snapshot.replicaID)
        )
        if retainedReplicaIDs.isEmpty,
           let persisted = try await persistence.loadDocument(planID: draft.planID)
        {
            retainedReplicaIDs.insert(persisted.replicaID)
        }
        guard retainedReplicaIDs.contains(draft.replicaID) else {
            throw SharedPlanError.membershipRevoked
        }
        try await persistence.saveMemoDraft(draft)
        memoDraftsByPlanID[draft.planID] = try await persistence.loadMemoDrafts(
            planID: draft.planID
        )
        memoDraftsLoadedPlanIDs.insert(draft.planID)
    }

    func commitMemoDraft(
        _ draft: SharedPlanMemoDraft,
        now: Date = Date()
    ) async throws -> Bool {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }

        // The durable draft row is the exact-once binding between the staged
        // text and its Automerge operation. A prior atomic commit removes this
        // exact generation. Treating its absence as an acknowledgement makes
        // a response-lost retry a no-op instead of authoring a duplicate memo
        // event after relaunch.
        let durableDrafts = try await persistence.loadMemoDrafts(planID: draft.planID)
        guard durableDrafts.contains(where: {
            $0.id == draft.id && $0.generation == draft.generation && $0 == draft
        }) else {
            memoDraftsByPlanID[draft.planID] = durableDrafts
            memoDraftsLoadedPlanIDs.insert(draft.planID)
            return false
        }

        // A draft that knows its base moves its change through what friends
        // wrote since (design §9.8); an older draft replaces the text.
        let mutation: SharedPlanDurableMutation?
        if let baseText = draft.baseText {
            let current = try await document(for: draft.planID).memo(for: draft.circle) ?? ""
            mutation = SharedPlanMemoMerge.rebase(
                base: baseText,
                draft: draft.text,
                current: current
            ).map {
                .spliceMemo(
                    circle: draft.circle,
                    index: $0.index,
                    deleteCount: $0.deleteCount,
                    text: $0.text
                )
            }
        } else {
            mutation = .replaceMemo(draft.text, circle: draft.circle)
        }
        var result = false
        if let mutation {
            result = try await mutateDocumentWhileHoldingContentAuthority(
                planID: draft.planID,
                now: now,
                acknowledgingMemoDraft: draft,
                mutation: mutation
            )
        }
        if !result {
            guard let snapshot = documentSnapshots[draft.planID] else {
                throw SharedPlanError.persistenceFailed
            }
            try await persistence.saveMemoMutation(
                plan: try plan(id: draft.planID),
                document: snapshot,
                acknowledging: draft
            )
        }
        memoDraftsByPlanID[draft.planID] = durableDrafts.filter {
            !($0.id == draft.id && $0.generation == draft.generation)
        }
        memoDraftsLoadedPlanIDs.insert(draft.planID)
        return result
    }

    func memo(circle key: SharedPlanCircleKey, planID: String) async throws -> String {
        let document = try await document(for: planID)
        return try await document.memo(for: key) ?? ""
    }

    func circleContent(
        circle key: SharedPlanCircleKey,
        planID: String
    ) async throws -> SharedPlanCircleContent? {
        let document = try await document(for: planID)
        return try await document.circleContent(for: key)
    }

    func editorProjectionUpdates(planID: String) -> AsyncStream<UInt64> {
        let continuationID = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            editorProjectionContinuations[planID, default: [:]][continuationID] = continuation
            continuation.yield(editorProjectionGenerations[planID] ?? 0)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.removeEditorProjectionContinuation(
                        planID: planID,
                        id: continuationID
                    )
                }
            }
        }
    }

    func editorProjection(planID: String) async throws -> SharedPlanEditorProjection {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        let generation = editorProjectionGenerations[planID] ?? 0
        return SharedPlanEditorProjection(
            generation: generation,
            snapshot: try await makeEditorSnapshotWhileHoldingAuthority(planID: planID)
        )
    }

    /// Produces one authority-consistent projection for the editor. Conflict
    /// paths are included even when their visible presence is removed, so the
    /// recovery UI never hides a branch that still needs an explicit choice.
    func editorSnapshot(planID: String) async throws -> SharedPlanEditorSnapshot {
        try await editorProjection(planID: planID).snapshot
    }

    private func makeEditorSnapshotWhileHoldingAuthority(
        planID: String
    ) async throws -> SharedPlanEditorSnapshot {
        let plan = try plan(id: planID)
        var durableSnapshot = documentSnapshots[planID]
        if durableSnapshot == nil {
            durableSnapshot = try await persistence.loadDocument(planID: planID)
        }
        if var snapshot = durableSnapshot {
            let normalizedLimit = Self.normalizedLocalEditLimit(
                snapshot.localEditLimit,
                pendingCount: snapshot.pendingOperationIDs.count
            )
            if normalizedLimit != snapshot.localEditLimit {
                snapshot = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: snapshot.syncIssue,
                    localEditLimit: normalizedLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: snapshot)
            }
            durableSnapshot = snapshot
            documentSnapshots[planID] = snapshot
            updateLocalEditLimit(planID: planID, snapshot: snapshot)
        }

        let usesRecoveryProjection = durableSnapshot.map {
            $0.syncIssue != nil
                || $0.localEditLimit != nil
                || $0.pendingOperationIDs.count
                    > SharedPlanAutomergeDocument.maximumUnacknowledgedOperations
        } ?? false
        let document: SharedPlanAutomergeDocument?
        if usesRecoveryProjection, let durableSnapshot {
            // A structurally valid branch may exceed a policy limit and still
            // needs an inspect/export surface. Never cache this relaxed reader:
            // mutation and transport admission continue through document(for:).
            document = recoveryProjectionDocument(
                from: durableSnapshot,
                matching: plan
            )
        } else {
            do {
                document = try await self.document(for: planID)
                durableSnapshot = documentSnapshots[planID]
            } catch {
                // document(for:) can discover a durable policy violation or
                // malformed retained branch and quarantine it before throwing.
                // The first editor load must immediately expose that retained
                // recovery state; requiring a second user-triggered load hides
                // the only safe export/discard path.
                guard let quarantined = documentSnapshots[planID],
                      quarantined.syncIssue != nil || quarantined.localEditLimit != nil
                else { throw error }
                durableSnapshot = quarantined
                updateLocalEditLimit(planID: planID, snapshot: quarantined)
                document = recoveryProjectionDocument(
                    from: quarantined,
                    matching: plan
                )
            }
        }
        let conflicts = try await document?.conflictInventory() ?? []
        var circleKeys = Set(plan.circleKeys)
        if let document {
            circleKeys.formUnion(try await document.circleKeys())
        }
        for conflict in conflicts {
            guard conflict.path.first == "circles",
                  conflict.path.count >= 2,
                  let wcID = Int(conflict.path[1]),
                  let key = SharedPlanCircleKey(comiketNo: plan.comiketNo, wcID: wcID)
            else { throw SharedPlanError.syncProtocolViolation }
            circleKeys.insert(key)
        }
        var circles: [SharedPlanCircleContent] = []
        for key in circleKeys.sorted(by: { $0.wcID < $1.wcID }) {
            if let content = try await document?.circleContent(for: key) {
                circles.append(content)
            }
        }
        let recovery = syncRecoveryDocument(planID: planID)
        let recoveryRebaseAvailable = recovery != nil
            && document != nil
            && durableSnapshot.map(Self.canRebaseRecoverySnapshot) == true
        if !memoDraftsLoadedPlanIDs.contains(planID) {
            memoDraftsByPlanID[planID] = try await persistence.loadMemoDrafts(planID: planID)
            memoDraftsLoadedPlanIDs.insert(planID)
        }
        return SharedPlanEditorSnapshot(
            plan: plan,
            replicaID: durableSnapshot?.replicaID,
            circles: circles,
            conflicts: conflicts,
            members: membersByPlanID[planID] ?? [],
            memoDrafts: memoDraftsByPlanID[planID] ?? [],
            syncStatus: syncStatuses[planID] ?? .idle,
            pendingOperationCount: durableSnapshot?.pendingOperationIDs.count ?? 0,
            localEditLimit: durableSnapshot?.localEditLimit,
            syncIssue: durableSnapshot?.syncIssue,
            recoveryDocument: recovery,
            recoveryRebaseAvailable: recoveryRebaseAvailable,
            permitsContentMutations: localEditLimits[planID] == nil
                && durableSnapshot?.syncIssue == nil
                && hasContentMutationAuthority(
                    planID: planID,
                    durableSnapshot: durableSnapshot
                )
        )
    }

    func circleParentResolutionInventory(
        planID: String,
        circle: SharedPlanCircleKey,
        selectedParentOperationID: UUID
    ) async throws -> SharedPlanParentResolutionInventory {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        _ = try editablePlan(id: planID, ownerOnly: false)
        return try await document(for: planID).circleParentResolutionInventory(
            circle,
            selectedParentOperationID: selectedParentOperationID
        )
    }

    func needParentResolutionInventory(
        planID: String,
        circle: SharedPlanCircleKey,
        needID: UUID,
        selectedParentOperationID: UUID
    ) async throws -> SharedPlanParentResolutionInventory {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        _ = try editablePlan(id: planID, ownerOnly: false)
        return try await document(for: planID).needParentResolutionInventory(
            needID,
            circle: circle,
            selectedParentOperationID: selectedParentOperationID
        )
    }

    @discardableResult
    func setPurchaseNeed(
        _ need: SharedPlanPurchaseNeed,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setPurchaseNeed(need, circle: key)
        )
    }

    @discardableResult
    func createPurchaseNeed(
        _ need: SharedPlanPurchaseNeed,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .createNeed(need, circle: key)
        )
    }

    @discardableResult
    func deletePurchaseNeed(
        _ needID: UUID,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .deleteNeed(needID, circle: key)
        )
    }

    @discardableResult
    func setWantedQuantity(
        _ quantity: Int,
        needID: UUID,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setWantedQuantity(quantity, needID: needID, circle: key)
        )
    }

    @discardableResult
    func setBuyerAllocation(
        _ quantity: Int,
        buyerUserID: String,
        needID: UUID,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            requiredActiveBuyerUserID: buyerUserID,
            mutation: .setBuyerAllocation(
                quantity,
                buyerUserID: buyerUserID,
                needID: needID,
                circle: key
            )
        )
    }

    @discardableResult
    func setFulfilledQuantity(
        _ quantity: Int,
        needID: UUID,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setFulfilledQuantity(quantity, needID: needID, circle: key)
        )
    }

    @discardableResult
    func setCommunication(
        _ value: SharedPlanJSONValue,
        field: String,
        circle key: SharedPlanCircleKey,
        planID: String,
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .setCommunication(value, key: field, circle: key)
        )
    }

    @discardableResult
    func resolveCircleParent(
        planID: String,
        circle: SharedPlanCircleKey,
        selectedParentOperationID: UUID,
        state: SharedPlanPresenceState,
        nestedResolutions: [SharedPlanNestedConflictResolution],
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .resolveCircleParent(
                circle: circle,
                selectedParentOperationID: selectedParentOperationID,
                state: state,
                nestedResolutions: nestedResolutions
            )
        )
    }

    @discardableResult
    func resolveNeedParent(
        planID: String,
        circle: SharedPlanCircleKey,
        needID: UUID,
        selectedParentOperationID: UUID,
        state: SharedPlanPresenceState,
        nestedResolutions: [SharedPlanNestedConflictResolution],
        now: Date = Date()
    ) async throws -> Bool {
        try await mutateDocument(
            planID: planID,
            now: now,
            mutation: .resolveNeedParent(
                needID: needID,
                circle: circle,
                selectedParentOperationID: selectedParentOperationID,
                state: state,
                nestedResolutions: nestedResolutions
            )
        )
    }

    /// Resolves a scalar, presence, or removal/edit conflict only when the
    /// selected candidate is still present in the current durable inventory.
    /// Parent conflicts use their dedicated exhaustive resolver APIs.
    @discardableResult
    func resolveDocumentConflict(
        planID: String,
        conflictID: String,
        selectedChangeHash: String,
        now: Date = Date()
    ) async throws -> Bool {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        let plan = try editablePlan(id: planID, ownerOnly: false)
        let document = try await document(for: planID)
        let inventory = try await document.conflictInventory()
        guard let conflict = inventory.first(where: { $0.id == conflictID }),
              conflict.kind != .parent,
              let candidate = conflict.candidates.first(where: {
                  $0.changeHash == selectedChangeHash
              })
        else { throw SharedPlanError.syncProtocolViolation }
        let mutation = try await durableMutation(
            resolving: conflict,
            with: candidate,
            plan: plan,
            document: document
        )
        return try await mutateDocumentWhileHoldingContentAuthority(
            planID: planID,
            now: now,
            mutation: mutation
        )
    }

    var currentActorUserID: String? { actorUserID() }

    func permitsContentMutations(planID: String) -> Bool {
        localEditLimits[planID] == nil
            && documentSnapshots[planID]?.syncIssue == nil
            && hasContentMutationAuthority(
                planID: planID,
                durableSnapshot: documentSnapshots[planID]
            )
    }

    private func hasContentMutationAuthority(
        planID: String,
        durableSnapshot: SharedPlanDocumentSnapshot?
    ) -> Bool {
        if allowsUnconnectedContentMutations { return true }
        switch syncStatuses[planID] ?? .idle {
        case .connected(let mutationsEnabled, _),
             .synchronized(let mutationsEnabled, _):
            // A current server decision always wins over an older offline
            // lease, including while its durable revocation is being saved.
            return mutationsEnabled
        case .quarantined:
            return false
        case .idle, .connecting, .reconnecting:
            return durableSnapshot?.offlineMutationAuthority == true
        }
    }

    func localEditLimit(planID: String) -> SharedPlanLocalEditLimit? {
        localEditLimits[planID]
    }

    func activePlans(comiketNo: Int) -> [SharedPlan] {
        plans.filter { $0.comiketNo == comiketNo && $0.lifecycle == .active }
    }

    func hasPendingChanges(planID: String) -> Bool {
        pendingRESTWrites.contains { $0.planID == planID }
            || quarantinedRESTWrites.contains { $0.planID == planID }
            || documentSnapshots[planID]?.pendingOperationIDs.isEmpty == false
    }

    var recoveryDocuments: [SharedPlanRecoveryDocument] {
        let visiblePlanIDs = Set(plans.map(\.id))
        let orphanedSnapshotIDs = Set(documentSnapshots.values.compactMap { snapshot in
            let hasRecoveryState = snapshot.syncIssue != nil
                || snapshot.localEditLimit != nil
            let isOrphaned = !visiblePlanIDs.contains(snapshot.planID)
            return (hasRecoveryState || (isOrphaned && !snapshot.pendingOperationIDs.isEmpty))
                ? snapshot.planID
                : nil
        })
        let quarantinedIDs = Set(quarantinedRESTWrites.compactMap { write in
            !visiblePlanIDs.contains(write.planID) ? write.planID : nil
        })
        let currentRecoveries: [SharedPlanRecoveryDocument] = orphanedSnapshotIDs
            .union(quarantinedIDs)
            .compactMap {
            planID in
            let snapshot = documentSnapshots[planID]
            let intents = quarantinedRESTWrites.filter { $0.planID == planID }
            guard let export = Self.recoveryExport(snapshot: snapshot, intents: intents) else {
                return nil
            }
            return SharedPlanRecoveryDocument(
                planID: planID,
                pendingOperationCount: snapshot?.pendingOperationIDs.count ?? 0,
                metadataIntentCount: intents.count,
                exportText: export
            )
        }
        let archivedRecoveryDocuments: [SharedPlanRecoveryDocument] = archivedRecoveries.compactMap {
            recoveryID, recovery -> SharedPlanRecoveryDocument? in
            guard let export = Self.recoveryExport(
                snapshot: recovery.snapshot,
                intents: recovery.metadataIntents
            ) else {
                return nil
            }
            return SharedPlanRecoveryDocument(
                id: "archived-\(recoveryID.uuidString.lowercased())",
                planID: recovery.snapshot.planID,
                pendingOperationCount: recovery.snapshot.pendingOperationIDs.count,
                metadataIntentCount: recovery.metadataIntents.count,
                exportText: export
            )
        }
        return (currentRecoveries + archivedRecoveryDocuments).sorted {
            if $0.planID != $1.planID { return $0.planID < $1.planID }
            return $0.id < $1.id
        }
    }

    func syncRecoveryDocument(planID: String) -> SharedPlanRecoveryDocument? {
        guard let snapshot = documentSnapshots[planID],
              snapshot.syncIssue != nil || snapshot.localEditLimit != nil,
              let export = Self.recoveryExport(snapshot: snapshot, intents: [])
        else { return nil }
        return SharedPlanRecoveryDocument(
            planID: planID,
            pendingOperationCount: snapshot.pendingOperationIDs.count,
            metadataIntentCount: 0,
            exportText: export
        )
    }

    /// Explicitly discards a quarantined local content branch. Production
    /// documents are never bootstrap-replaced during ordinary reconnect; this
    /// path exists only behind a destructive user confirmation.
    func discardUnsyncedContentAndRebootstrap(planID: String) async throws {
        do {
            try await discardBranch(planID: planID)
            syncDiagnostics.repaired(planID: planID, action: .discard)
        } catch {
            reportSyncError(error, stage: .discard, planID: planID)
            throw error
        }
    }

    private func discardBranch(planID: String) async throws {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard durableStorageAvailable, actorUserID() != nil else {
            throw SharedPlanError.persistenceFailed
        }
        var plan = try plan(id: planID)
        guard let currentSnapshot = documentSnapshots[planID],
              (currentSnapshot.syncIssue.map(Self.canRebuildContent(after:)) == true
                || currentSnapshot.localEditLimit != nil)
        else { throw SharedPlanError.syncProtocolViolation }
        // The discarded branch's actor never continues: its unsent changes
        // can share sequence numbers with new ones.
        let rebuilt = try await serverBootstrapDocument(for: plan, retaining: nil)
        plan.circleKeys = try await rebuilt.circleKeys()
        plan.updatedAt = Date()
        let snapshot = await rebuilt.snapshot(pendingOperationIDs: [])
        try await persistence.saveDiscardedContentRebootstrap(
            plan,
            document: snapshot,
            discardingMemoDraftReplicaID: currentSnapshot.replicaID
        )
        await detachSyncCoordinator(planID: planID)
        documents[planID] = rebuilt
        documentSnapshots[planID] = snapshot
        memoDraftsByPlanID[planID]?.removeAll {
            $0.replicaID == currentSnapshot.replicaID
        }
        memoDraftsByPlanID[planID] = memoDraftsByPlanID[planID] ?? []
        memoDraftsLoadedPlanIDs.insert(planID)
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
        upsert(plan)
        resumeSyncAfterRecovery(planID: planID)
    }

    /// Rebuilds a quarantined branch from the server's exact root and the
    /// immutable semantic-operation ledger. A redundant or no-longer-valid
    /// operation aborts the whole rebase and leaves the original exportable
    /// document untouched.
    func rebaseUnsyncedContent(planID: String, now: Date = Date()) async throws {
        do {
            try await rebuildBranch(planID: planID, now: now)
            syncDiagnostics.repaired(planID: planID, action: .rebase)
        } catch {
            reportSyncError(error, stage: .rebase, planID: planID)
            throw error
        }
    }

    private func rebuildBranch(planID: String, now: Date) async throws {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard durableStorageAvailable, actorUserID() != nil else {
            throw SharedPlanError.persistenceFailed
        }
        var plan = try plan(id: planID)
        guard let existingSnapshot = documentSnapshots[planID],
              (existingSnapshot.syncIssue.map(Self.canRebuildContent(after:)) == true
                || existingSnapshot.localEditLimit != nil)
        else { throw SharedPlanError.syncProtocolViolation }
        let existing = try recoveryDocument(from: existingSnapshot, matching: plan)
        let rebuilt = try await serverBootstrapDocument(
            for: plan,
            retaining: existingSnapshot
        )
        let serverOperationIDs = await rebuilt.semanticOperationIDs()
        let remainingOperationIDs = existingSnapshot.pendingOperationIDs.filter {
            !serverOperationIDs.contains($0)
        }
        guard remainingOperationIDs.count
                <= SharedPlanAutomergeDocument.maximumUnacknowledgedOperations
        else {
            throw SharedPlanError.planSyncBacklogLimit(
                maximum: SharedPlanAutomergeDocument.maximumUnacknowledgedOperations,
                received: remainingOperationIDs.count
            )
        }
        let records = Dictionary(
            uniqueKeysWithValues: try await existing.operationRecords().map { ($0.id, $0) }
        )
        // Replaying a rejected edit directly on newer server heads would
        // turn concurrent assignments into silent overwrites and move memo
        // offsets. Rebuild the local branch, then merge the live server copy.
        let requiresHistory: Bool
        if case .rejectedLocalChanges = existingSnapshot.syncIssue {
            requiresHistory = true
        } else {
            // Memo offsets also need their original text during compaction
            // and backlog recovery. Never apply them to an unrelated base.
            requiresHistory = remainingOperationIDs.contains { records[$0]?.type == .circleMemoSplice }
        }
        var replay: SharedPlanAutomergeDocument?
        var replayedHashes = Set<String>()
        var previousHash: String?
        let serverHeads = await rebuilt.heads()
        for operationID in remainingOperationIDs {
            guard let record = records[operationID] else {
                throw SharedPlanError.syncProtocolViolation
            }
            if requiresHistory {
                guard rebuilt.replicaID == existingSnapshot.replicaID,
                      record.actorUserID == actorUserID() else { throw SharedPlanError.revisionConflict }
                let dependencies = try await existing.dependencies(of: record)
                if let replay {
                    // A later edit may have seen a peer update between two
                    // pending writes. Bring in just those additional heads.
                    guard let previousHash, dependencies.contains(previousHash) else {
                        throw SharedPlanError.revisionConflict
                    }
                    let peerHeads = dependencies.filter { !replayedHashes.contains($0) }
                    if replay === rebuilt {
                        try await rebuilt.requireKnownChanges(peerHeads)
                    } else if !peerHeads.isEmpty {
                        try await replay.merge(rebuilt.history(at: peerHeads))
                    }
                } else if Set(serverHeads).isSubset(of: dependencies) {
                    // A returning actor may also list an older dependency.
                    // All of them must exist before we reuse this scratch copy.
                    try await rebuilt.requireKnownChanges(dependencies)
                    replay = rebuilt
                } else {
                    replay = try SharedPlanAutomergeDocument(
                        data: await rebuilt.history(at: dependencies),
                        replicaID: rebuilt.replicaID,
                        membershipGeneration: rebuilt.membershipGeneration
                    )
                }
                guard let hash = record.changeHash else { throw SharedPlanError.syncProtocolViolation }
                replayedHashes.insert(hash)
                previousHash = hash
            }
            let mutation = try record.durableMutation(comiketNo: plan.comiketNo)
            let applied = try await (replay ?? rebuilt).applyRebasedMutation(
                mutation,
                operationID: operationID,
                actorUserID: record.actorUserID,
                authoredAt: now
            )
            guard applied else { throw SharedPlanError.syncProtocolViolation }
        }
        if let replay, replay !== rebuilt { try await rebuilt.merge(replay.save()) }
        plan.circleKeys = try await rebuilt.circleKeys()
        plan.updatedAt = now
        let snapshot = await rebuilt.snapshot(
            pendingOperationIDs: remainingOperationIDs,
            localEditLimit: Self.normalizedLocalEditLimit(
                nil,
                pendingCount: remainingOperationIDs.count
            )
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: snapshot,
            removingWriteID: nil
        )
        await detachSyncCoordinator(planID: planID)
        documents[planID] = rebuilt
        documentSnapshots[planID] = snapshot
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
        upsert(plan)
        resumeSyncAfterRecovery(planID: planID)
    }

    func discardRecoveryDocument(planID: String) async throws {
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        guard !plans.contains(where: { $0.id == planID }),
              (documentSnapshots[planID] != nil
                || quarantinedRESTWrites.contains(where: { $0.planID == planID }))
        else { throw SharedPlanError.planNotFound }
        let writes = quarantinedRESTWrites.filter { $0.planID == planID }
        try await persistence.removePlan(id: planID)
        documentSnapshots[planID] = nil
        documents[planID] = nil
        quarantinedRESTWrites.removeAll { $0.planID == planID }
        pendingRESTWrites.removeAll { $0.planID == planID }
        for write in writes { restWriteIssues[write.id] = nil }
    }

    func discardRecoveryDocument(id: String) async throws {
        let prefix = "archived-"
        if id.hasPrefix(prefix),
           let recoveryID = UUID(uuidString: String(id.dropFirst(prefix.count))),
           archivedRecoveries[recoveryID] != nil
        {
            try await persistence.removeArchivedRecoveryDocument(id: recoveryID)
            archivedRecoveries[recoveryID] = nil
            return
        }
        try await discardRecoveryDocument(planID: id)
    }

    /// Explicit recovery for a revision conflict. Quarantined intents are
    /// never silently rebased because the request may have committed before a
    /// lost response. Discard is user-driven and leaves unrelated outbox work
    /// eligible to continue.
    func discardQuarantinedMetadataChanges(planID: String) async throws {
        let selectedWrites = quarantinedRESTWrites.filter {
            $0.planID == planID && $0.quarantineReason == .revisionConflict
        }
        guard !selectedWrites.isEmpty else { return }
        AppTrack.userIntent(
            .sharedPlanMetadataDiscarded,
            data: [
                "change_count": selectedWrites.count,
            ]
        )
        let selectedIDs = Set(selectedWrites.map(\.id))
        let observedGeneration = authorityOperationGeneration
        let fetchedPlan = try await authoritativePlan(id: planID)
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let writes = quarantinedRESTWrites.filter {
            selectedIDs.contains($0.id)
                && $0.planID == planID
                && $0.quarantineReason == .revisionConflict
        }
        guard !writes.isEmpty else { return }
        let currentPlan = try await revalidatedAuthorityPlan(
            id: planID,
            fetchedPlan: fetchedPlan,
            observedGeneration: observedGeneration
        )
        let ids = Set(writes.map(\.id))
        let reconciled = Self.applyingMetadataIntents(
            pendingRESTWrites.filter { $0.planID == planID },
            to: currentPlan
        )
        try await persistence.replaceQuarantinedRESTWrites(
            removing: ids,
            with: [],
            plan: reconciled
        )
        for write in writes { restWriteIssues[write.id] = nil }
        quarantinedRESTWrites.removeAll { ids.contains($0.id) }
        upsert(reconciled)
    }

    func retryQuarantinedMetadataChanges(planID: String, now: Date = Date()) async throws {
        let selected = quarantinedRESTWrites
            .filter { $0.planID == planID && $0.quarantineReason == .revisionConflict }
            .sorted(by: Self.writeOrder)
        guard !selected.isEmpty else { return }
        AppTrack.userIntent(
            .sharedPlanMetadataRetry,
            data: [
                "change_count": selected.count,
            ]
        )
        let selectedIDs = Set(selected.map(\.id))
        let observedGeneration = authorityOperationGeneration
        let fetchedPlan = try await authoritativePlan(id: planID)
        await acquireAuthorityOperation()
        defer { releaseAuthorityOperation() }
        let quarantined = quarantinedRESTWrites
            .filter {
                selectedIDs.contains($0.id)
                    && $0.planID == planID
                    && $0.quarantineReason == .revisionConflict
            }
            .sorted(by: Self.writeOrder)
        guard !quarantined.isEmpty else { return }
        let currentPlan = try await revalidatedAuthorityPlan(
            id: planID,
            fetchedPlan: fetchedPlan,
            observedGeneration: observedGeneration
        )
        let pending = quarantined.enumerated().map { index, write in
            SharedPlanRESTWrite(
                id: UUID(),
                planID: write.planID,
                kind: write.kind,
                baseRevision: currentPlan.revision,
                name: write.name,
                comiketNo: write.comiketNo,
                inviteToken: nil,
                targetUserID: write.targetUserID,
                invitationID: write.invitationID,
                expiresAt: write.expiresAt,
                createdAt: now.addingTimeInterval(Double(index) / 1_000)
            )
        }
        let optimistic = Self.applyingMetadataIntents(pending, to: currentPlan)
        let oldIDs = Set(quarantined.map(\.id))
        try await persistence.replaceQuarantinedRESTWrites(
            removing: oldIDs,
            with: pending,
            plan: optimistic
        )
        quarantinedRESTWrites.removeAll { oldIDs.contains($0.id) }
        for write in quarantined { restWriteIssues[write.id] = nil }
        pendingRESTWrites.append(contentsOf: pending)
        pendingRESTWrites.sort(by: Self.writeOrder)
        upsert(optimistic)
        scheduleOutboxDrain()
    }

    func quarantinedChanges(planID: String) -> [SharedPlanRESTWrite] {
        quarantinedRESTWrites.filter { $0.planID == planID }.sorted(by: Self.writeOrder)
    }

    func discardQuarantinedWrite(id: UUID) async throws {
        guard let write = quarantinedRESTWrites.first(where: { $0.id == id }) else { return }
        AppTrack.userIntent(
            .sharedPlanMetadataDiscarded,
            data: [
                "change_count": 1,
            ]
        )
        if Self.isMetadataWrite(write.kind) {
            let observedGeneration = authorityOperationGeneration
            let fetchedPlan = try await authoritativePlan(id: write.planID)
            await acquireAuthorityOperation()
            defer { releaseAuthorityOperation() }
            guard quarantinedRESTWrites.contains(where: { $0.id == write.id }) else {
                return
            }
            let currentPlan = try await revalidatedAuthorityPlan(
                id: write.planID,
                fetchedPlan: fetchedPlan,
                observedGeneration: observedGeneration
            )
            let reconciled = Self.applyingMetadataIntents(
                pendingRESTWrites.filter { $0.planID == write.planID },
                to: currentPlan
            )
            try await persistence.replaceQuarantinedRESTWrites(
                removing: [write.id],
                with: [],
                plan: reconciled
            )
            quarantinedRESTWrites.removeAll { $0.id == write.id }
            restWriteIssues[write.id] = nil
            upsert(reconciled)
            return
        } else {
            try await persistence.removeRESTWrite(id: write.id)
        }
        quarantinedRESTWrites.removeAll { $0.id == write.id }
        restWriteIssues[write.id] = nil
        if write.kind == .acceptInvitation {
            try? await inviteCapabilityVault.remove(requestID: write.id)
        }
    }

    private func pendingOperationCount(planID: String, bindingID: UUID) -> Int {
        guard syncCoordinatorBindings[planID] == bindingID else { return 0 }
        return documentSnapshots[planID]?.pendingOperationIDs.count ?? 0
    }

    private func reportBoundFailure(_ failure: SharedPlanSyncFailure, planID: String, bindingID: UUID) {
        guard syncCoordinatorBindings[planID] == bindingID else { return }
        reportSyncFailure(failure, planID: planID)
    }

    private func updateSyncStatus(
        _ status: SharedPlanSyncConnectionStatus,
        planID: String,
        bindingID: UUID
    ) async {
        guard syncCoordinatorBindings[planID] == bindingID else { return }
        if syncStatuses[planID] != status {
            switch status {
            case .synchronized(true, 0): Telemetry.shared.record(.sync, .success, [.pending: 0])
            case .quarantined: Telemetry.shared.record(.sync, .quarantined)
            default: break
            }
        }
        syncStatuses[planID] = status
        updateBackgroundUploadTime()
        if case .synchronized(true, 0) = status {
            syncDiagnostics.synchronized(
                planID: planID, snapshot: documentSnapshots[planID], board: boardSources[planID]
            )
        }
        if case .synchronized = status {
            // The server answered a frame of the current replica.
            unconfirmedRotatedReplicaIDs[planID] = nil
        }
        let advertisedAuthority: Bool?
        switch status {
        case .connected(let mutationsEnabled, _),
             .synchronized(let mutationsEnabled, _):
            advertisedAuthority = mutationsEnabled
        default:
            advertisedAuthority = nil
        }
        guard let advertisedAuthority,
              documentSnapshots[planID]?.offlineMutationAuthority != advertisedAuthority
        else { return }

        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard syncCoordinatorBindings[planID] == bindingID,
              let plan = plans.first(where: { $0.id == planID }),
              let document = documents[planID],
              let current = documentSnapshots[planID],
              current.offlineMutationAuthority != advertisedAuthority
        else { return }

        await document.setOfflineMutationAuthority(advertisedAuthority)
        let updated = await document.snapshot(
            pendingOperationIDs: current.pendingOperationIDs,
            syncIssue: current.syncIssue,
            localEditLimit: current.localEditLimit
        )
        do {
            try await persistence.saveMutation(plan: plan, document: updated)
            documentSnapshots[planID] = updated
        } catch {
            reportSyncError(error, stage: .persist, planID: planID)
            await document.setOfflineMutationAuthority(current.offlineMutationAuthority)
            durableStorageAvailable = false
            issueMessage = error.localizedDescription
            syncStatuses[planID] = .quarantined(.unavailable(error.localizedDescription))
        }
    }

    private func generateSyncFrame(
        _ session: SharedPlanSyncSession,
        planID: String,
        bindingID: UUID
    ) async throws -> SharedPlanClientSyncFrame? {
        await acquireContentOperation()
        defer { releaseContentOperation() }
        guard syncCoordinatorBindings[planID] == bindingID else {
            throw CancellationError()
        }
        guard !isClearingUserData, actorUserID() != nil else {
            throw SharedPlanError.profileRequired
        }
        let pending = documentSnapshots[planID]?.pendingOperationIDs ?? []
        return try await session.nextOutboundFrame(pendingOperationIDs: pending)
    }

    private func receiveSyncFrame(
        _ frame: SharedPlanServerSyncFrame,
        session: SharedPlanSyncSession,
        planID: String,
        bindingID: UUID
    ) async throws -> Bool {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard syncCoordinatorBindings[planID] == bindingID else {
            throw CancellationError()
        }
        guard !isClearingUserData, actorUserID() != nil else {
            throw SharedPlanError.profileRequired
        }

        var currentPlan = try plan(id: planID)
        let document = try await self.document(for: planID)
        let currentSnapshot = documentSnapshots[planID]
        let pending = currentSnapshot?.pendingOperationIDs ?? []
        let issue = currentSnapshot?.syncIssue
        let localEditLimit = currentSnapshot?.localEditLimit
        currentPlan.updatedAt = Date()
        let applied = try await session.receiveServerFrame(
            frame,
            pendingOperationIDs: pending,
            syncIssue: issue,
            localEditLimit: localEditLimit
        ) { [persistence, currentPlan] snapshot, circleKeys in
            var plan = currentPlan
            plan.circleKeys = circleKeys
            try await persistence.saveMutation(plan: plan, document: snapshot)
        }
        guard applied else { return false }

        // Clearing a deferred receipt writes both records again. Capture
        // the merged circle index so this save cannot undo the first one.
        currentPlan.circleKeys = try await document.circleKeys()
        let acknowledged = try await session.resolveDeferredAcknowledgements {
            [persistence, currentPlan] operationIDs in
            guard !operationIDs.isEmpty else { return }
            let remaining = pending.filter { !operationIDs.contains($0) }
            let remainingLocalEditLimit = Self.localEditLimit(
                afterAcknowledging: localEditLimit,
                remainingPendingCount: remaining.count
            )
            let snapshot = await document.snapshot(
                pendingOperationIDs: remaining,
                syncIssue: issue,
                localEditLimit: remainingLocalEditLimit
            )
            try await persistence.saveMutation(plan: currentPlan, document: snapshot)
        }
        let remaining = pending.filter { !acknowledged.contains($0) }
        let remainingLocalEditLimit = Self.localEditLimit(
            afterAcknowledging: localEditLimit,
            remainingPendingCount: remaining.count
        )

        documentSnapshots[planID] = await document.snapshot(
            pendingOperationIDs: remaining,
            syncIssue: issue,
            localEditLimit: remainingLocalEditLimit
        )
        updateLocalEditLimit(planID: planID, snapshot: documentSnapshots[planID])
        upsert(currentPlan)
        return true
    }

    private func receiveSyncAcknowledgement(
        _ acknowledgement: SharedPlanSyncAcknowledgement,
        session: SharedPlanSyncSession,
        planID: String,
        bindingID: UUID
    ) async throws -> Set<UUID> {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        guard syncCoordinatorBindings[planID] == bindingID else {
            throw CancellationError()
        }
        guard !isClearingUserData, actorUserID() != nil else {
            throw SharedPlanError.profileRequired
        }
        let currentPlan = try plan(id: planID)
        let document = try await self.document(for: planID)
        let currentSnapshot = documentSnapshots[planID]
        let pending = currentSnapshot?.pendingOperationIDs ?? []
        let issue = currentSnapshot?.syncIssue
        let localEditLimit = currentSnapshot?.localEditLimit

        let acknowledged = try await session.receiveAcknowledgement(
            acknowledgement
        ) { [persistence] operationIDs in
            let remaining = pending.filter { !operationIDs.contains($0) }
            let remainingLocalEditLimit = Self.localEditLimit(
                afterAcknowledging: localEditLimit,
                remainingPendingCount: remaining.count
            )
            let snapshot = await document.snapshot(
                pendingOperationIDs: remaining,
                syncIssue: issue,
                localEditLimit: remainingLocalEditLimit
            )
            try await persistence.saveMutation(plan: currentPlan, document: snapshot)
        }
        guard !acknowledged.isEmpty else { return [] }
        let remaining = pending.filter { !acknowledged.contains($0) }
        let remainingLocalEditLimit = Self.localEditLimit(
            afterAcknowledging: localEditLimit,
            remainingPendingCount: remaining.count
        )
        documentSnapshots[planID] = await document.snapshot(
            pendingOperationIDs: remaining,
            syncIssue: issue,
            localEditLimit: remainingLocalEditLimit
        )
        updateLocalEditLimit(planID: planID, snapshot: documentSnapshots[planID])
        return acknowledged
    }

    private func handleSyncError(
        _ error: SharedPlanSyncErrorFrame,
        planID: String,
        bindingID: UUID
    ) async -> SharedPlanSyncIssue? {
        guard syncCoordinatorBindings[planID] == bindingID else { return nil }
        let issue: SharedPlanSyncIssue?
        switch error.code {
        case "invalid_plan_operation":
            issue = .rejectedLocalChanges(
                supportCode: Self.safeSyncSupportCode(error.details?.supportCode)
            )
        case "plan_compaction_required":
            issue = .serverCompactionRequired
        case "plan_sync_backlog_limit":
            issue = .backlogLimit(
                maximum: error.details?.maximumNewOperationsPerSyncFrame
                    ?? SharedPlanAutomergeDocument.maximumUnacknowledgedOperations,
                received: error.details?.receivedChanges
                    ?? pendingOperationCount(planID: planID, bindingID: bindingID)
            )
        case "membership_revoked", "plan_membership_required":
            issue = .membershipRevoked
        case SharedPlanSyncErrorFrame.unregisteredPlanActorCode:
            return await replaceRejectedReplica(planID: planID, bindingID: bindingID)
        case "role_changed", "owner_required", "plan_archived":
            issue = .roleChanged
        default:
            issue = error.retryable ? nil : .unavailable(error.message)
        }
        guard let issue else { return nil }
        do {
            try await recordSyncIssue(
                issue,
                planID: planID,
                expectedSyncBindingID: bindingID
            )
        } catch {
            reportSyncError(error, stage: .persist, planID: planID)
            issueMessage = error.localizedDescription
        }
        return issue
    }

    /// Replaces a replica that the server does not accept in the member's
    /// current membership generation, or that the hello showed to be from an
    /// earlier generation. Its unsynced edits can be from a time when the
    /// member was removed, so they are never uploaded: the old snapshot is
    /// archived for export, and sync continues with a new replica ID and the
    /// generation of a new bootstrap. The rejected replica ID is never used
    /// again. Returns the issue that now blocks sync, or nil after a rotation.
    private func replaceRejectedReplica(
        planID: String,
        bindingID: UUID
    ) async -> SharedPlanSyncIssue? {
        guard syncCoordinatorBindings[planID] == bindingID,
              let rejectedReplicaID = documentSnapshots[planID]?.replicaID
        else { return nil }
        rejectedReplicaIDs.insert(rejectedReplicaID)
        if unconfirmedRotatedReplicaIDs[planID] == rejectedReplicaID {
            // The replica from the last rotation was rejected too. Another
            // rotation would not help, so stop until the user rebuilds it.
            unconfirmedRotatedReplicaIDs[planID] = nil
            let issue = SharedPlanSyncIssue.unavailable(
                String(localized: "Cannot connect to the Shared Plan.")
            )
            do {
                try await recordSyncIssue(
                    issue,
                    planID: planID,
                    expectedSyncBindingID: bindingID,
                    revokingOfflineAuthority: true
                )
            } catch {
                issueMessage = error.localizedDescription
            }
            return issue
        }
        // Fail closed before any other step: the replica loses its offline
        // authority and is marked revoked in one transaction. Its stored
        // generation stays the generation of its own bootstrap; a hello's
        // generation is never copied into it, because the next session would
        // then present the new generation and the server would bind the old
        // replica. If the new bootstrap cannot be fetched now, the durable
        // revocation keeps the replica from syncing, and the reinstatement
        // rebuild of the next refresh() replaces it.
        do {
            try await recordSyncIssue(
                .membershipRevoked,
                planID: planID,
                expectedSyncBindingID: bindingID,
                revokingOfflineAuthority: true
            )
        } catch {
            issueMessage = error.localizedDescription
            return .membershipRevoked
        }

        await acquireAuthorityOperation()
        await acquireContentOperation()
        var startsFreshSync = false
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
            if startsFreshSync {
                Task { @MainActor [weak self] in
                    await self?.startSyncSession(planID: planID)
                }
            }
        }
        guard durableStorageAvailable,
              !isClearingUserData,
              actorUserID() != nil,
              syncCoordinatorBindings[planID] == bindingID,
              let plan = plans.first(where: { $0.id == planID }),
              let rejected = documentSnapshots[planID],
              rejected.replicaID == rejectedReplicaID,
              rejected.syncIssue == .membershipRevoked
        else { return .membershipRevoked }

        let rebuilt: SharedPlanAutomergeDocument
        var rotatedPlan = plan
        let retainedDrafts: [SharedPlanMemoDraft]
        do {
            let bootstrap = try await remote.fetchSyncBootstrap(planID: planID)
            rebuilt = try await validatedBootstrapDocument(
                bootstrap,
                for: plan,
                replicaID: UUID()
            )
            rotatedPlan.circleKeys = try await rebuilt.circleKeys()
            rotatedPlan.updatedAt = Date()
            retainedDrafts = try await persistence.loadMemoDrafts(planID: planID)
                .filter { $0.replicaID == rejectedReplicaID }
        } catch {
            reportSyncError(error, stage: .rotate, planID: planID)
            return .membershipRevoked
        }
        guard rebuilt.replicaID != rejectedReplicaID else { return .membershipRevoked }
        let freshSnapshot = await rebuilt.snapshot(pendingOperationIDs: [])
        // An archive is useful only when the rejected replica holds unsynced
        // edits or memo drafts.
        let recovery = rejected.pendingOperationIDs.isEmpty && retainedDrafts.isEmpty
            ? nil
            : ArchivedSharedPlanRecovery(id: UUID(), snapshot: rejected)
        do {
            if let recovery {
                try await persistence.replaceReinstatedPlan(
                    rotatedPlan,
                    document: freshSnapshot,
                    retaining: recovery
                )
            } else {
                try await persistence.saveBootstrappedPlan(
                    rotatedPlan,
                    document: freshSnapshot,
                    removingWriteID: nil
                )
            }
        } catch {
            reportSyncError(error, stage: .persist, planID: planID)
            durableStorageAvailable = false
            issueMessage = error.localizedDescription
            return .membershipRevoked
        }
        // The session of the rejected replica ends before the store installs
        // the new document. This call runs inside that session's task, so it
        // comes after the durable writes, which its cancellation must not
        // interrupt.
        startsFreshSync = await detachSyncCoordinator(planID: planID)
        if let recovery { archivedRecoveries[recovery.id] = recovery }
        documents[planID] = rebuilt
        documentSnapshots[planID] = freshSnapshot
        syncDiagnostics.repaired(planID: planID, action: .rotate)
        unconfirmedRotatedReplicaIDs[planID] = rebuilt.replicaID
        syncStatuses[planID] = .idle
        updateLocalEditLimit(planID: planID, snapshot: freshSnapshot)
        upsert(rotatedPlan)
        return nil
    }

    /// Saves `issue` on the plan's current replica. With
    /// `revokingOfflineAuthority`, the same transaction also removes the
    /// replica's offline mutation authority.
    func recordSyncIssue(
        _ issue: SharedPlanSyncIssue,
        planID: String,
        expectedSyncBindingID: UUID? = nil,
        revokingOfflineAuthority: Bool = false
    ) async throws {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        if let expectedSyncBindingID,
           syncCoordinatorBindings[planID] != expectedSyncBindingID
        {
            throw CancellationError()
        }
        var plan = try plan(id: planID)
        let document = try await document(for: planID)
        let pending = documentSnapshots[planID]?.pendingOperationIDs ?? []
        let localEditLimit = documentSnapshots[planID]?.localEditLimit
        if revokingOfflineAuthority {
            // Fail closed in memory too, even if the save below fails.
            await document.setOfflineMutationAuthority(false)
        }
        let snapshot = await document.snapshot(
            pendingOperationIDs: pending,
            syncIssue: issue,
            localEditLimit: localEditLimit
        )
        plan.updatedAt = Date()
        try await persistence.saveMutation(plan: plan, document: snapshot)
        documentSnapshots[planID] = snapshot
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
        upsert(plan)
    }

    func acknowledgeOperations(_ ids: Set<UUID>, planID: String) async throws {
        guard !ids.isEmpty else { return }
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        let plan = try plan(id: planID)
        let document = try await document(for: planID)
        let pending = (documentSnapshots[planID]?.pendingOperationIDs ?? [])
            .filter { !ids.contains($0) }
        let issue = documentSnapshots[planID]?.syncIssue
        let localEditLimit = Self.localEditLimit(
            afterAcknowledging: documentSnapshots[planID]?.localEditLimit,
            remainingPendingCount: pending.count
        )
        let snapshot = await document.snapshot(
            pendingOperationIDs: pending,
            syncIssue: issue,
            localEditLimit: localEditLimit
        )
        try await persistence.saveMutation(plan: plan, document: snapshot)
        documentSnapshots[planID] = snapshot
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
    }

    func documentForSync(planID: String) async throws -> SharedPlanAutomergeDocument {
        try await document(for: planID)
    }

    private func durableMutation(
        resolving conflict: SharedPlanDocumentConflict,
        with candidate: SharedPlanConflictCandidate,
        plan: SharedPlan,
        document: SharedPlanAutomergeDocument
    ) async throws -> SharedPlanDurableMutation {
        let path = conflict.path
        guard path.first == "circles",
              path.count >= 3,
              let wcID = Int(path[1]),
              let circle = SharedPlanCircleKey(comiketNo: plan.comiketNo, wcID: wcID)
        else { throw SharedPlanError.syncProtocolViolation }

        if path == ["circles", String(wcID), "presence"] {
            return .setCirclePresence(
                circle,
                try Self.selectedPresenceState(candidate.value)
            )
        }

        if path.count == 5,
           path[2] == "needs",
           path[4] == "presence",
           let needID = UUID(uuidString: path[3]),
           path[3] == needID.uuidString.lowercased()
        {
            switch try Self.selectedPresenceState(candidate.value) {
            case .active:
                guard var need = try await document.purchaseNeed(
                    id: needID,
                    circleKey: circle
                ) else { throw SharedPlanError.syncProtocolViolation }
                // Keeping a removed want only restores presence. Omitting
                // details also works when its requester has since left.
                need.itemName = ""
                need.unitPrice = nil
                return .createNeed(need, circle: circle)
            case .removed:
                return .deleteNeed(needID, circle: circle)
            }
        }

        guard conflict.kind == .scalar else {
            throw SharedPlanError.syncProtocolViolation
        }
        if path.count == 5,
           path[2] == "needs",
           let needID = UUID(uuidString: path[3]),
           path[3] == needID.uuidString.lowercased()
        {
            switch path[4] {
            case "wantedQuantity":
                guard let quantity = candidate.value.integerValue.flatMap(Int.init(exactly:))
                else { throw SharedPlanError.syncProtocolViolation }
                return .setWantedQuantity(quantity, needID: needID, circle: circle)
            case "fulfilledQuantity":
                guard let quantity = candidate.value.integerValue.flatMap(Int.init(exactly:))
                else { throw SharedPlanError.syncProtocolViolation }
                return .setFulfilledQuantity(quantity, needID: needID, circle: circle)
            default:
                break
            }
        }
        if path.count == 6,
           path[2] == "needs",
           path[4] == "buyerAllocations",
           let needID = UUID(uuidString: path[3]),
           path[3] == needID.uuidString.lowercased(),
           !path[5].isEmpty,
           let quantity = candidate.value.integerValue.flatMap(Int.init(exactly:))
        {
            return .setBuyerAllocation(
                quantity,
                buyerUserID: path[5],
                needID: needID,
                circle: circle
            )
        }
        if path.count == 4,
           path[2] == "communicationState",
           !path[3].isEmpty
        {
            return .setCommunication(candidate.value, key: path[3], circle: circle)
        }
        throw SharedPlanError.syncProtocolViolation
    }

    private static func selectedPresenceState(
        _ value: SharedPlanJSONValue
    ) throws -> SharedPlanPresenceState {
        let raw: String?
        switch value {
        case .string(let state):
            raw = state
        case .object(let fields):
            raw = fields["state"]?.stringValue
        default:
            raw = nil
        }
        guard let raw, let state = SharedPlanPresenceState(rawValue: raw) else {
            throw SharedPlanError.syncProtocolViolation
        }
        return state
    }

    private func mutateDocument(
        planID: String,
        now: Date,
        requiredActiveBuyerUserID: String? = nil,
        acknowledgingMemoDraft: SharedPlanMemoDraft? = nil,
        mutation: SharedPlanDurableMutation
    ) async throws -> Bool {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }
        do {
            let changed = try await mutateDocumentWhileHoldingContentAuthority(
                planID: planID,
                now: now,
                requiredActiveBuyerUserID: requiredActiveBuyerUserID,
                acknowledgingMemoDraft: acknowledgingMemoDraft,
                mutation: mutation
            )
            if changed { Telemetry.shared.record(.edit, .queued) }
            return changed
        } catch {
            Telemetry.shared.record(.edit, .failure(error))
            throw error
        }
    }

    /// The server requires an active requester for any named create,
    /// including a rename. A presence-only restore may retain a former member.
    private func validateRequester(
        of mutation: SharedPlanDurableMutation,
        planID: String,
        actor: String,
        document: SharedPlanAutomergeDocument
    ) async throws {
        switch mutation {
        case let .createNeed(need, key), let .setPurchaseNeed(need, key):
            let requester = need.requesterUserID
            if requester == actor { return }
            if allocationMemberAuthorityPlanIDs.contains(planID),
               membersByPlanID[planID]?.contains(where: {
                   $0.userID == requester && $0.membershipStatus == .active
               }) == true { return }
            guard need.itemName.isEmpty,
                  try await document.purchaseNeed(id: need.id, circleKey: key)?.requesterUserID == requester
            else { throw SharedPlanError.insufficientRole }
        default:
            break
        }
    }

    private func mutateDocumentWhileHoldingContentAuthority(
        planID: String,
        now: Date,
        requiredActiveBuyerUserID: String? = nil,
        acknowledgingMemoDraft: SharedPlanMemoDraft? = nil,
        mutation: SharedPlanDurableMutation
    ) async throws -> Bool {
        var plan = try editablePlan(id: planID, ownerOnly: false)
        // You are a member of a plan you hold content authority for, so a
        // claim naming you needs no member list (§8.1: offline after a cold
        // launch). The content check below still applies.
        if let requiredActiveBuyerUserID, requiredActiveBuyerUserID != actorUserID() {
            guard allocationMemberAuthorityPlanIDs.contains(planID),
                  membersByPlanID[planID]?.contains(where: {
                      $0.userID == requiredActiveBuyerUserID
                          && $0.membershipStatus == .active
                  }) == true
            else { throw SharedPlanError.insufficientRole }
        }
        let legalPlanBeforeMutation = plan
        if let limit = localEditLimits[planID] {
            throw Self.error(for: limit)
        }
        if let issue = documentSnapshots[planID]?.syncIssue {
            throw Self.error(for: issue)
        }
        // A healthy document stays lazy across launch. Load its persisted
        // replica-bound offline authority before deciding whether a
        // disconnected edit is admissible.
        let document = try await document(for: planID)
        guard hasContentMutationAuthority(
            planID: planID,
            durableSnapshot: documentSnapshots[planID]
        )
        else {
            throw SharedPlanError.documentLimit(
                String(localized: "You can't edit this plan yet. Try again later.")
            )
        }
        guard let userID = actorUserID() else { throw SharedPlanError.profileRequired }
        try await validateRequester(of: mutation, planID: planID, actor: userID, document: document)
        if let acknowledgingMemoDraft {
            guard acknowledgingMemoDraft.planID == planID,
                  acknowledgingMemoDraft.replicaID == documentSnapshots[planID]?.replicaID,
                  acknowledgingMemoDraft.circle.comiketNo == plan.comiketNo
            else { throw SharedPlanError.membershipRevoked }
        }
        if let issue = documentSnapshots[planID]?.syncIssue {
            throw Self.error(for: issue)
        }
        let operationID = UUID()
        var pending = documentSnapshots[planID]?.pendingOperationIDs ?? []
        pending.append(operationID)
        plan.updatedAt = now
        let basePlan = plan
        let result: SharedPlanDurableMutationResult
        do {
            guard let mutationResult = try await document.performDurableMutation(
                mutation,
                operationID: operationID,
                actorUserID: userID,
                authoredAt: now,
                pendingOperationIDs: pending,
                persist: { [persistence] snapshot, circleKeys in
                    var persistedPlan = basePlan
                    persistedPlan.circleKeys = circleKeys
                    if let acknowledgingMemoDraft {
                        try await persistence.saveMemoMutation(
                            plan: persistedPlan,
                            document: snapshot,
                            acknowledging: acknowledgingMemoDraft
                        )
                    } else {
                        try await persistence.saveMutation(
                            plan: persistedPlan,
                            document: snapshot
                        )
                    }
                }
            ) else { return false }
            result = mutationResult
        } catch SharedPlanError.planCompactionRequired {
            let legalPending = Array(pending.dropLast())
            let snapshot = await document.snapshot(
                pendingOperationIDs: legalPending,
                syncIssue: documentSnapshots[planID]?.syncIssue,
                localEditLimit: .compactionRequired
            )
            try await persistence.saveMutation(
                plan: legalPlanBeforeMutation,
                document: snapshot
            )
            documentSnapshots[planID] = snapshot
            updateLocalEditLimit(planID: planID, snapshot: snapshot)
            throw SharedPlanError.planCompactionRequired
        } catch SharedPlanError.planSyncBacklogLimit(let maximum, let received) {
            let legalPending = Array(pending.dropLast())
            let limit = SharedPlanLocalEditLimit.syncBacklog(
                maximum: maximum,
                pending: legalPending.count
            )
            let snapshot = await document.snapshot(
                pendingOperationIDs: legalPending,
                syncIssue: documentSnapshots[planID]?.syncIssue,
                localEditLimit: limit
            )
            try await persistence.saveMutation(
                plan: legalPlanBeforeMutation,
                document: snapshot
            )
            documentSnapshots[planID] = snapshot
            updateLocalEditLimit(planID: planID, snapshot: snapshot)
            throw SharedPlanError.planSyncBacklogLimit(
                maximum: maximum,
                received: received
            )
        }

        plan.circleKeys = result.circleKeys
        let snapshot = result.snapshot
        documentSnapshots[planID] = snapshot
        // The app can already be in the background: the notes are saved when
        // it goes there.
        updateBackgroundUploadTime()
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
        upsert(plan)
        if let coordinator = syncCoordinators[planID] {
            Task { await coordinator.localChangesAvailable() }
        }
        return true
    }

    // MARK: Board and batches

    /// The outcome of a batch (design §3.4).
    struct BatchOutcome: Equatable, Sendable {
        /// How many of the batch's operations ran before it stopped.
        let completedCount: Int
        /// What Undo takes back: exactly the operations that ran. Nil when
        /// none of them can be taken back.
        let undo: SharedPlanUndoRecord?
        /// What stopped the batch part way; nil when every operation ran.
        let failure: SharedPlanError?
    }

    /// Loads the plan's document if it is not open yet and publishes its
    /// board source.
    func loadBoard(planID: String) async {
        guard (try? await document(for: planID)) != nil else { return }
        await refreshBoardSource(planID: planID)
    }

    /// The plan's board as `me` sees it, derived synchronously from the
    /// published source and member list. Nil until `loadBoard` ran.
    func board(
        planID: String,
        me: String?,
        places: [Int: SharedPlanBoardPlace] = [:]
    ) -> SharedPlanBoard? {
        guard let source = boardSources[planID] else { return nil }
        let builder = boardBuilders[planID] ?? SharedPlanBoardBuilder()
        boardBuilders[planID] = builder
        return builder.build(
            source: source,
            members: membersByPlanID[planID] ?? [],
            me: me,
            places: places
        )
    }

    /// Runs one verb's writes (design §3.4, §9.3). Every operation is
    /// validated before the first commit: the plan is editable, every named
    /// buyer is an active member, every circle is active and not being
    /// combined, the circle's communication fields fit, and the batch fits
    /// the local edit budget. Each operation is then its own Automerge
    /// change, the document is persisted once, and the open socket sends
    /// them in one sync round.
    @discardableResult
    func perform(
        _ writes: SharedPlanWritePlan,
        planID: String,
        now: Date = Date()
    ) async throws -> BatchOutcome {
        let (completed, failure) = try await performBatch(
            writes.mutations,
            planID: planID,
            now: now
        )
        return outcome(for: writes, completed: completed, failure: failure)
    }

    enum MenuItemResult {
        case existing(SharedPlanItemReference)
        case added(BatchOutcome)
    }

    /// The published board may still be catching up with a previous tap.
    /// Match against the document under the same locks as the write, just
    /// like Undo, so a second add cannot pass the check before we commit.
    func addMenuItem(
        _ item: SharedPlanMenuItem,
        at key: SharedPlanCircleKey,
        planID: String,
        me: String
    ) async throws -> MenuItemResult {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }

        guard actorUserID() == me else { throw SharedPlanError.profileRequired }
        let document = try await document(for: planID)
        let source = try await document.boardSource()
        let retained = source.circles.contains { $0.key == key }
            ? nil : try await document.retainedCircle(for: key)
        // Include a removed circle for matching only. Reactivation brings
        // its wants back, so it can itself satisfy the tap.
        let lookup = retained.map {
            SharedPlanBoardSource(
                planID: source.planID, comiketNo: source.comiketNo, heads: source.heads,
                circles: [$0], ledger: source.ledger, conflicts: source.conflicts
            )
        } ?? source
        let board = SharedPlanBoard.make(source: lookup, members: membersByPlanID[planID] ?? [], me: me)
        let circle = board.circle(key.wcID)
        if retained == nil, let reference = item.existing(in: circle, me: me) {
            return .existing(reference)
        }
        let writes = try item.writes(at: key, circle: circle, me: me, retained: retained)
        let (completed, failure) = try await performLockedBatch(writes.mutations, planID: planID, now: Date())
        return .added(outcome(for: writes, completed: completed, failure: failure))
    }

    /// Re-read under the same locks as Undo. Two quick taps can arrive
    /// before the published board reflects the first one. Each needs its
    /// own previous values, including any newly disputed buyer counts.
    func performItemEdit(
        wcID: Int,
        itemHash: String,
        planID: String,
        now: Date = Date(),
        plan: (SharedPlanBoard.Item, SharedPlanBoard.Circle, SharedPlanBoard) throws -> SharedPlanWritePlan
    ) async throws -> BatchOutcome {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }

        let source = try await document(for: planID).boardSource()
        let board = SharedPlanBoard.make(
            source: source, members: membersByPlanID[planID] ?? [], me: actorUserID()
        )
        guard let circle = board.circle(wcID), let item = board.item(wcID: wcID, hash: itemHash) else {
            throw SharedPlanError.planNotFound
        }
        let writes = try plan(item, circle, board)
        let (completed, failure) = try await performLockedBatch(writes.mutations, planID: planID, now: now)
        return outcome(for: writes, completed: completed, failure: failure)
    }

    private func outcome(
        for writes: SharedPlanWritePlan, completed: Int, failure: SharedPlanError?
    ) -> BatchOutcome {
        // An action with nothing to take back, such as an answer to a
        // disagreement, offers no Undo.
        let undo = writes.undoRecord(committed: completed)
        return BatchOutcome(
            completedCount: completed,
            undo: undo.entries.isEmpty ? nil : undo,
            failure: failure
        )
    }

    /// Plans and runs the Undo of `record` against the current board.
    /// Returns whether a later change by someone else was left alone.
    @discardableResult
    func undo(
        _ record: SharedPlanUndoRecord,
        planID: String,
        me: String?,
        now: Date = Date()
    ) async throws -> Bool {
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }

        let source = try await document(for: planID).boardSource()
        let board = SharedPlanBoard.make(
            source: source, members: membersByPlanID[planID] ?? [], me: me
        )
        let undo = SharedPlanWritePlanner.undo(record, board: board)
        let (_, failure) = try await performLockedBatch(undo.mutations, planID: planID, now: now)
        if let failure { throw failure }
        return undo.keptLaterChanges
    }

    private func performBatch(
        _ mutations: [SharedPlanDurableMutation],
        planID: String,
        now: Date
    ) async throws -> (completed: Int, failure: SharedPlanError?) {
        guard !mutations.isEmpty else { return (0, nil) }
        await acquireAuthorityOperation()
        await acquireContentOperation()
        defer {
            releaseContentOperation()
            releaseAuthorityOperation()
        }

        return try await performLockedBatch(mutations, planID: planID, now: now)
    }

    /// Keep the board read and its inverse writes under the same locks.
    private func performLockedBatch(
        _ mutations: [SharedPlanDurableMutation],
        planID: String,
        now: Date
    ) async throws -> (completed: Int, failure: SharedPlanError?) {
        guard !mutations.isEmpty else { return (0, nil) }
        var plan = try editablePlan(id: planID, ownerOnly: false)
        let legalPlanBeforeBatch = plan
        if let limit = localEditLimits[planID] { throw Self.error(for: limit) }
        if let issue = documentSnapshots[planID]?.syncIssue { throw Self.error(for: issue) }
        let document = try await document(for: planID)
        guard hasContentMutationAuthority(
            planID: planID,
            durableSnapshot: documentSnapshots[planID]
        ) else {
            throw SharedPlanError.documentLimit(
                String(localized: "You can't edit this plan yet. Try again later.")
            )
        }
        guard let userID = actorUserID() else { throw SharedPlanError.profileRequired }

        // Claims naming you need no member list: holding content authority
        // already makes you a member (§8.1).
        let buyers = Set(mutations.compactMap(\.namedBuyerUserID)).subtracting([userID])
        if !buyers.isEmpty {
            let members = membersByPlanID[planID] ?? []
            guard allocationMemberAuthorityPlanIDs.contains(planID),
                  buyers.allSatisfy({ buyer in
                      members.contains { $0.userID == buyer && $0.membershipStatus == .active }
                  })
            else { throw SharedPlanError.insufficientRole }
        }
        let source = try await document.boardSource()
        var newFields: [Int: Set<String>] = [:]
        // A circle an earlier operation of this batch adds (§5.9: the circle
        // and its first want in one batch).
        var addedInBatch: Set<SharedPlanCircleKey> = []
        for mutation in mutations {
            try await validateRequester(of: mutation, planID: planID, actor: userID, document: document)
            let key = mutation.circleKey
            switch mutation {
            case .setCirclePresence(_, .active):
                addedInBatch.insert(key)
                continue
            case .setCirclePresence(_, .removed):
                addedInBatch.remove(key)
                continue
            case .resolveCircleParent, .resolveNeedParent:
                // Adding, removing and combining circles have their own checks.
                continue
            default:
                break
            }
            let circle = source.circles.first { $0.key == key }
            if addedInBatch.contains(key) {
                guard (circle?.rootOperationIDs.count ?? 0) <= 1 else {
                    throw SharedPlanError.planNotFound
                }
            } else {
                guard let circle,
                      circle.presence == .present,
                      circle.rootOperationIDs.count <= 1
                else { throw SharedPlanError.planNotFound }
            }
            if case let .setCommunication(_, field, _) = mutation,
               circle?.communication[field] == nil
            {
                newFields[key.wcID, default: []].insert(field)
            }
        }
        for (wcID, fields) in newFields {
            let existing = source.circles.first { $0.key.wcID == wcID }?.communication.count ?? 0
            guard existing + fields.count <= Self.maximumCommunicationFields else {
                throw SharedPlanError.documentLimit(String(localized: "The plan data is too large."))
            }
        }
        let pending = documentSnapshots[planID]?.pendingOperationIDs ?? []
        let maximum = SharedPlanAutomergeDocument.maximumUnacknowledgedOperations
        guard pending.count + mutations.count <= maximum else {
            throw SharedPlanError.planSyncBacklogLimit(
                maximum: maximum,
                received: pending.count + mutations.count
            )
        }

        plan.updatedAt = now
        let basePlan = plan
        let result: SharedPlanDurableBatchResult?
        do {
            result = try await document.performDurableBatch(
                mutations.map { ($0, UUID()) },
                actorUserID: userID,
                authoredAt: now,
                pendingOperationIDs: pending,
                persist: { [persistence] snapshot, circleKeys in
                    var persistedPlan = basePlan
                    persistedPlan.circleKeys = circleKeys
                    try await persistence.saveMutation(plan: persistedPlan, document: snapshot)
                }
            )
        } catch let error as SharedPlanError {
            try await recordLocalEditLimit(
                for: error,
                planID: planID,
                plan: legalPlanBeforeBatch,
                document: document,
                pendingOperationIDs: pending
            )
            throw error
        }
        guard let result else { return (mutations.count, nil) }

        plan.circleKeys = result.circleKeys
        documentSnapshots[planID] = result.snapshot
        // The app can already be in the background.
        updateBackgroundUploadTime()
        updateLocalEditLimit(planID: planID, snapshot: result.snapshot)
        upsert(plan)
        if let coordinator = syncCoordinators[planID] {
            Task { await coordinator.localChangesAvailable() }
        }
        if let failure = result.failure {
            try await recordLocalEditLimit(
                for: failure,
                planID: planID,
                plan: plan,
                document: document,
                pendingOperationIDs: result.snapshot.pendingOperationIDs
            )
        }
        return (result.completedCount, result.failure)
    }

    /// The server's hard limit on fields in one circle's communication state.
    static let maximumCommunicationFields = 64

    /// A batch that ran into the compaction or backlog limit records it on
    /// the plan, as a single edit does.
    private func recordLocalEditLimit(
        for error: SharedPlanError,
        planID: String,
        plan: SharedPlan,
        document: SharedPlanAutomergeDocument,
        pendingOperationIDs: [UUID]
    ) async throws {
        let limit: SharedPlanLocalEditLimit
        switch error {
        case .planCompactionRequired:
            limit = .compactionRequired
        case .planSyncBacklogLimit(let maximum, _):
            limit = .syncBacklog(maximum: maximum, pending: pendingOperationIDs.count)
        default:
            return
        }
        let snapshot = await document.snapshot(
            pendingOperationIDs: pendingOperationIDs,
            syncIssue: documentSnapshots[planID]?.syncIssue,
            localEditLimit: limit
        )
        try await persistence.saveMutation(plan: plan, document: snapshot)
        documentSnapshots[planID] = snapshot
        updateLocalEditLimit(planID: planID, snapshot: snapshot)
    }

    private func refreshLoadedBoardSources(for planIDs: Set<String>) {
        for planID in planIDs {
            guard documents[planID] != nil || boardSources[planID] != nil else { continue }
            Task { await self.refreshBoardSource(planID: planID) }
        }
    }

    private func refreshBoardSource(planID: String) async {
        let request = (boardSourceRequests[planID] ?? 0) &+ 1
        boardSourceRequests[planID] = request
        guard let document = documents[planID], documentSnapshots[planID] != nil else {
            boardSources[planID] = nil
            boardBuilders[planID] = nil
            return
        }
        // The notes editor takes its initial generation from this cache
        // the moment a circle appears, including on an offline cold launch.
        if !memoDraftsLoadedPlanIDs.contains(planID) {
            let drafts = try? await persistence.loadMemoDrafts(planID: planID)
            guard boardSourceRequests[planID] == request, documents[planID] === document else { return }
            if let drafts, memoDraftsLoadedPlanIDs.insert(planID).inserted {
                memoDraftsByPlanID[planID] = drafts
            } else if drafts == nil {
                issueMessage = SharedPlanError.persistenceFailed.localizedDescription
            }
        }
        guard let source = try? await document.boardSource(),
              boardSourceRequests[planID] == request,
              documents[planID] === document
        else { return }
        if boardSources[planID] != source {
            boardSources[planID] = source
            examineConflicts(planID: planID)
        }
    }

    /// Hands the plan's open automatic cases to the resolver and sends the
    /// settlements it asks for (§9.4).
    private func examineConflicts(planID: String) {
        guard let source = boardSources[planID],
              let plan = plans.first(where: { $0.id == planID })
        else { return }
        let isInSync: Bool = if case .synchronized = syncStatuses[planID] { true } else { false }
        let settlements = automaticResolver.examine(planID: planID, .init(
            comiketNo: plan.comiketNo,
            resolutions: SharedPlanBoard.automaticResolutions(in: source),
            isInSync: isInSync,
            canWrite: plan.lifecycle == .active
                && plan.role != .viewer
                && permitsContentMutations(planID: planID)
        ))
        for settlement in settlements {
            Task { try? await self.settle(settlement, planID: planID) }
        }
    }

    /// Sends one settlement, the same explicit operation a person's answer
    /// would send.
    func settle(
        _ settlement: SharedPlanAutomaticResolver.Settlement,
        planID: String
    ) async throws {
        switch settlement {
        case let .selectCandidate(conflictID, changeHash):
            try await resolveDocumentConflict(
                planID: planID,
                conflictID: conflictID,
                selectedChangeHash: changeHash
            )
        case let .combineCircle(circle, keeping):
            try await resolveCircleParent(
                planID: planID,
                circle: circle,
                selectedParentOperationID: keeping,
                state: .active,
                nestedResolutions: []
            )
        case let .combineNeed(circle, needID, keeping):
            try await resolveNeedParent(
                planID: planID,
                circle: circle,
                needID: needID,
                selectedParentOperationID: keeping,
                state: .active,
                nestedResolutions: []
            )
        }
    }

    private func document(for planID: String) async throws -> SharedPlanAutomergeDocument {
        do {
            return try await openDocument(for: planID)
        } catch {
            reportSyncError(error, stage: .bootstrap, planID: planID)
            throw error
        }
    }

    private func openDocument(for planID: String) async throws -> SharedPlanAutomergeDocument {
        if let document = documents[planID] { return document }
        let plan = try plan(id: planID)
        let document: SharedPlanAutomergeDocument
        if var snapshot = try await persistence.loadDocument(planID: planID) {
            // The persisted snapshot is the authority for this plan's local
            // membership generation. Different plans intentionally need not
            // share one replica/actor identity.
            let replicaID = snapshot.replicaID
            if snapshot.pendingOperationIDs.count
                > SharedPlanAutomergeDocument.maximumUnacknowledgedOperations
            {
                let issue = SharedPlanSyncIssue.backlogLimit(
                    maximum: SharedPlanAutomergeDocument.maximumUnacknowledgedOperations,
                    received: snapshot.pendingOperationIDs.count
                )
                let quarantined = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: issue,
                    localEditLimit: snapshot.localEditLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: quarantined)
                documentSnapshots[planID] = quarantined
                throw Self.error(for: issue)
            }
            do {
                document = try SharedPlanAutomergeDocument(
                    data: snapshot.document,
                    replicaID: replicaID,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
            } catch SharedPlanError.documentLimit {
                let quarantined = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: .compactionRequired,
                    localEditLimit: snapshot.localEditLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: quarantined)
                documentSnapshots[planID] = quarantined
                throw SharedPlanError.planCompactionRequired
            } catch {
                let issue = SharedPlanSyncIssue.unavailable(
                    String(localized: "Cannot load the Shared Plan data.")
                )
                let quarantined = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: issue,
                    localEditLimit: snapshot.localEditLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: quarantined)
                documentSnapshots[planID] = quarantined
                throw Self.error(for: issue)
            }
            guard document.planID == plan.id, document.comiketNo == plan.comiketNo else {
                let issue = SharedPlanSyncIssue.unavailable(
                    String(localized: "Cannot open the saved plan.")
                )
                let quarantined = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: issue,
                    localEditLimit: snapshot.localEditLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: quarantined)
                documentSnapshots[planID] = quarantined
                throw Self.error(for: issue)
            }
            let normalizedLimit = Self.normalizedLocalEditLimit(
                snapshot.localEditLimit,
                pendingCount: snapshot.pendingOperationIDs.count
            )
            if normalizedLimit != snapshot.localEditLimit {
                snapshot = SharedPlanDocumentSnapshot(
                    planID: snapshot.planID,
                    replicaID: snapshot.replicaID,
                    actorID: snapshot.actorID,
                    document: snapshot.document,
                    pendingOperationIDs: snapshot.pendingOperationIDs,
                    syncIssue: snapshot.syncIssue,
                    localEditLimit: normalizedLimit,
                    offlineMutationAuthority: snapshot.offlineMutationAuthority,
                    membershipGeneration: snapshot.membershipGeneration
                )
                try await persistence.saveMutation(plan: plan, document: snapshot)
            }
            documentSnapshots[planID] = snapshot
            updateLocalEditLimit(planID: planID, snapshot: snapshot)
        } else {
            let replicaID = UUID()
            let bootstrap = try await remote.fetchSyncBootstrap(planID: planID)
            document = try await validatedBootstrapDocument(
                bootstrap,
                for: plan,
                replicaID: replicaID
            )
            let snapshot = await document.snapshot(pendingOperationIDs: [])
            try await persistence.saveBootstrappedPlan(
                plan,
                document: snapshot,
                removingWriteID: nil
            )
            documentSnapshots[planID] = snapshot
            updateLocalEditLimit(planID: planID, snapshot: snapshot)
        }
        documents[planID] = document
        return document
    }

    /// Decodes a retained branch for explicit inspection/rebase only. Policy
    /// overflow is permitted so the user can recover legal structure, while
    /// the hard saved-document, circle, operation, schema, and provenance
    /// bounds remain enforced by SharedPlanAutomergeDocument.
    private func retainedDocument(
        from snapshot: SharedPlanDocumentSnapshot,
        matching plan: SharedPlan,
        allowingPolicyLimitOverflow: Bool
    ) throws -> SharedPlanAutomergeDocument {
        guard snapshot.planID == plan.id else {
            throw SharedPlanError.syncProtocolViolation
        }
        let document = try SharedPlanAutomergeDocument(
            data: snapshot.document,
            replicaID: snapshot.replicaID,
            allowingPolicyLimitOverflow: allowingPolicyLimitOverflow,
            offlineMutationAuthority: snapshot.offlineMutationAuthority,
            membershipGeneration: snapshot.membershipGeneration
        )
        guard document.planID == plan.id, document.comiketNo == plan.comiketNo else {
            throw SharedPlanError.syncProtocolViolation
        }
        return document
    }

    private func recoveryDocument(
        from snapshot: SharedPlanDocumentSnapshot,
        matching plan: SharedPlan
    ) throws -> SharedPlanAutomergeDocument {
        try retainedDocument(
            from: snapshot,
            matching: plan,
            allowingPolicyLimitOverflow: true
        )
    }

    /// `.unavailable` is also used for malformed retained bytes. Never relax
    /// policy validation for that state: a standard decode may still project a
    /// valid branch carrying a non-document availability issue, while malformed
    /// bytes remain opaque and discard-only.
    private func recoveryProjectionDocument(
        from snapshot: SharedPlanDocumentSnapshot,
        matching plan: SharedPlan
    ) -> SharedPlanAutomergeDocument? {
        if case .unavailable = snapshot.syncIssue {
            return try? retainedDocument(
                from: snapshot,
                matching: plan,
                allowingPolicyLimitOverflow: false
            )
        }
        return try? recoveryDocument(from: snapshot, matching: plan)
    }

    /// A persisted rejection prevents creating a coordinator on launch. The
    /// screen or foreground hold still needs sync once the repair commits.
    private func resumeSyncAfterRecovery(planID: String) {
        syncStatuses[planID] = .idle
        Task { @MainActor [weak self] in
            guard let self, self.explicitSyncPlanIDs.contains(planID)
                || (self.syncHoldCounts[planID] ?? 0) > 0 else { return }
            await self.startSyncSession(planID: planID)
        }
    }

    /// A coordinator owns a session that is permanently bound to one document
    /// actor. Replacing the document must first fence and stop that session;
    /// ordinary mutations of the same actor wake it with localChangesAvailable.
    @discardableResult
    private func detachSyncCoordinator(planID: String) async -> Bool {
        syncCoordinatorBindings[planID] = nil
        guard let coordinator = syncCoordinators.removeValue(forKey: planID) else {
            return false
        }
        updateBackgroundUploadTime()
        await coordinator.stop()
        syncStatuses[planID] = .idle
        return true
    }

    /// Builds a document from a new server bootstrap. It keeps the replica of
    /// `retainedSnapshot` only when that replica can continue in the
    /// bootstrap's membership generation: the server has not rejected it, and
    /// it has no generation (legacy) or the same one. A replica's generation
    /// never changes, so any other case gets a new replica ID.
    private func serverBootstrapDocument(
        for plan: SharedPlan,
        retaining retainedSnapshot: SharedPlanDocumentSnapshot?
    ) async throws -> SharedPlanAutomergeDocument {
        let bootstrap = try await remote.fetchSyncBootstrap(planID: plan.id)
        let replicaID: UUID
        if let retainedSnapshot,
           !rejectedReplicaIDs.contains(retainedSnapshot.replicaID),
           retainedSnapshot.membershipGeneration == nil
            || retainedSnapshot.membershipGeneration == bootstrap.membershipGeneration
        {
            replicaID = retainedSnapshot.replicaID
        } else {
            replicaID = UUID()
        }
        return try await validatedBootstrapDocument(
            bootstrap,
            for: plan,
            replicaID: replicaID
        )
    }

    private func validatedBootstrapDocument(
        _ bootstrap: SharedPlanSyncBootstrap,
        for plan: SharedPlan,
        replicaID: UUID
    ) async throws -> SharedPlanAutomergeDocument {
        guard bootstrap.v == 1,
              let bytes = Data(base64URLString: bootstrap.document),
              !bootstrap.heads.isEmpty,
              Set(bootstrap.heads).count == bootstrap.heads.count,
              bootstrap.heads.allSatisfy(Self.isCanonicalChangeHash),
              bootstrap.membershipGeneration.map({
                  // The server accepts 1 through 2^53 - 1 in the header.
                  (1...9_007_199_254_740_991).contains($0)
              }) ?? true
        else { throw SharedPlanError.persistenceFailed }
        // The generation is fixed with the replica here, so every bootstrap
        // path (create, join, first open, rebuild, rotation) stores it in the
        // same transaction as the replica ID and the offline authority.
        let document = try SharedPlanAutomergeDocument(
            data: bytes,
            replicaID: replicaID,
            membershipGeneration: bootstrap.membershipGeneration
        )
        let actualHeads = await document.heads()
        guard document.planID == plan.id,
              document.comiketNo == plan.comiketNo,
              Set(actualHeads) == Set(bootstrap.heads)
        else { throw SharedPlanError.persistenceFailed }
        return document
    }

    private static func isCanonicalChangeHash(_ value: String) -> Bool {
        value.utf8.count == 64
            && value == value.lowercased()
            && value.unicodeScalars.allSatisfy {
                (48...57).contains($0.value) || (97...102).contains($0.value)
            }
    }

    private static func canRebuildContent(after issue: SharedPlanSyncIssue) -> Bool {
        switch issue {
        case .compactionRequired, .serverCompactionRequired, .backlogLimit,
             .unavailable, .rejectedLocalChanges:
            true
        case .membershipRevoked, .roleChanged, .conflict:
            false
        }
    }

    private static func safeSyncSupportCode(_ value: String?) -> String? {
        guard let value,
              value.range(of: #"^SP-[A-Z]{2}-[0-9]{3}$"#, options: .regularExpression) != nil
        else { return nil }
        return value
    }

    private static func canRebaseRecoverySnapshot(
        _ snapshot: SharedPlanDocumentSnapshot
    ) -> Bool {
        if snapshot.localEditLimit != nil { return true }
        return snapshot.syncIssue.map(canRebuildContent(after:)) == true
    }

    private func editablePlan(
        id: String,
        ownerOnly: Bool,
        allowArchived: Bool = false
    ) throws -> SharedPlan {
        let plan = try accessiblePlan(id: id, allowArchived: allowArchived)
        if quarantinedRESTWrites.contains(where: {
            $0.planID == id && Self.blocksPlanEditing($0)
        }) {
            throw SharedPlanError.revisionConflict
        }
        guard !ownerOnly || plan.role == .owner else { throw SharedPlanError.insufficientRole }
        return plan
    }

    private func accessiblePlan(
        id: String,
        allowArchived: Bool
    ) throws -> SharedPlan {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        let plan = try plan(id: id)
        if documentSnapshots[id]?.syncIssue == .membershipRevoked {
            throw SharedPlanError.membershipRevoked
        }
        guard [.owner, .editor].contains(plan.role) else {
            throw SharedPlanError.insufficientRole
        }
        guard allowArchived || plan.lifecycle == .active else {
            throw SharedPlanError.insufficientRole
        }
        return plan
    }

    private func memberVisiblePlan(
        id: String,
        allowArchived: Bool
    ) throws -> SharedPlan {
        guard durableStorageAvailable else { throw SharedPlanError.persistenceFailed }
        guard actorUserID() != nil else { throw SharedPlanError.profileRequired }
        let plan = try plan(id: id)
        if documentSnapshots[id]?.syncIssue == .membershipRevoked {
            throw SharedPlanError.membershipRevoked
        }
        guard allowArchived || plan.lifecycle == .active else {
            throw SharedPlanError.insufficientRole
        }
        return plan
    }

    private func plan(id: String) throws -> SharedPlan {
        guard let plan = plans.first(where: { $0.id == id }) else {
            throw SharedPlanError.planNotFound
        }
        return plan
    }

    private func upsert(_ plan: SharedPlan) {
        if let index = plans.firstIndex(where: { $0.id == plan.id }) {
            plans[index] = plan
        } else {
            plans.append(plan)
        }
        plans.sort(by: Self.planOrder)
    }

    nonisolated private static func changedPlanIDs<Value: Equatable>(
        from oldValues: [String: Value],
        to newValues: [String: Value]
    ) -> Set<String> {
        let candidates = Set(oldValues.keys).union(newValues.keys)
        return candidates.filter { oldValues[$0] != newValues[$0] }
    }

    private func publishEditorProjectionChanges(for planIDs: Set<String>) {
        for planID in planIDs where Self.isCanonicalUUIDString(planID) {
            let generation = (editorProjectionGenerations[planID] ?? 0) &+ 1
            editorProjectionGenerations[planID] = generation
            if let continuations = editorProjectionContinuations[planID] {
                for continuation in continuations.values {
                    continuation.yield(generation)
                }
            }
        }
    }

    private func removeEditorProjectionContinuation(planID: String, id: UUID) {
        editorProjectionContinuations[planID]?[id] = nil
        if editorProjectionContinuations[planID]?.isEmpty == true {
            editorProjectionContinuations[planID] = nil
        }
    }

    private static func planOrder(_ lhs: SharedPlan, _ rhs: SharedPlan) -> Bool {
        if lhs.lifecycle != rhs.lifecycle { return lhs.lifecycle == .active }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id < rhs.id
    }

    private func completePendingCreate(_ write: SharedPlanRESTWrite) async throws -> SharedPlan {
        guard write.kind == .create,
              let name = write.name,
              let comiketNo = write.comiketNo
        else { throw SharedPlanError.persistenceFailed }
        let result = try await remote.createPlan(
            requestID: write.id,
            name: name,
            comiketNo: comiketNo
        )
        try validateReceipt(result.receipt, for: write)
        let plan = result.plan
        // The receipt proves the immutable creation outcome. The returned
        // resource is current state and may already be archived/transferred
        // when a response-loss retry is replayed.
        guard plan.comiketNo == comiketNo,
              plan.revision >= result.receipt.resultRevision
        else {
            throw SharedPlanError.persistenceFailed
        }
        guard let bootstrap = result.syncBootstrap else {
            throw SharedPlanError.persistenceFailed
        }
        let replicaID = UUID()
        let document = try await validatedBootstrapDocument(
            bootstrap,
            for: plan,
            replicaID: replicaID
        )
        let snapshot = await document.snapshot(pendingOperationIDs: [])
        try await persistence.saveBootstrappedPlan(
            plan,
            document: snapshot,
            removingWriteID: write.id
        )
        pendingRESTWrites.removeAll { $0.id == write.id }
        documents[plan.id] = document
        documentSnapshots[plan.id] = snapshot
        upsert(plan)
        return plan
    }

    private func acknowledgeMetadataWrite(
        _ write: SharedPlanRESTWrite,
        result: SharedPlanMutationResult
    ) async throws {
        try validateReceipt(result.receipt, for: write)
        let remotePlan = result.plan
        guard remotePlan.id == write.planID,
              remotePlan.revision >= result.receipt.resultRevision
        else { throw SharedPlanError.persistenceFailed }
        let remaining = pendingRESTWrites.filter { $0.id != write.id }
        let rebased = remaining.map { candidate in
            guard candidate.planID == write.planID,
                  Self.isMetadataWrite(candidate.kind)
            else { return candidate }
            // These entries are later in the ordered outbox and have never
            // been sent. Rebinding their payload to the acknowledged revision
            // is therefore compatible with requestId + payload binding.
            return candidate.rebased(to: remotePlan.revision)
        }
        var reconciled = remotePlan
        reconciled.circleKeys = plans.first(where: { $0.id == remotePlan.id })?.circleKeys ?? []
        reconciled = Self.applyingMetadataIntents(
            rebased.filter { $0.planID == remotePlan.id },
            to: reconciled
        )
        try await persistence.saveAcknowledgedPlan(
            reconciled,
            removingWriteID: write.id,
            rebasedWrites: rebased.filter { $0.planID == write.planID }
        )
        pendingRESTWrites = rebased
        upsert(reconciled)
    }

    private func acknowledgeCreatedInvitation(
        _ write: SharedPlanRESTWrite,
        result: SharedPlanCreatedInvitation
    ) async throws {
        _ = advanceInvitationCollectionGeneration(planID: write.planID)
        try validateCreatedInvitation(result, for: write)
        guard let currentPlan = plans.first(where: { $0.id == write.planID }) else {
            throw SharedPlanError.persistenceFailed
        }
        let remaining = pendingRESTWrites.filter { $0.id != write.id }
        let acknowledgedRevision = max(
            currentPlan.revision,
            result.receipt.resultRevision
        )
        let rebased = remaining.map { candidate in
            guard candidate.planID == write.planID,
                  Self.isMetadataWrite(candidate.kind)
            else { return candidate }
            return candidate.rebased(to: acknowledgedRevision)
        }
        var reconciled = currentPlan
        reconciled.revision = acknowledgedRevision
        reconciled.updatedAt = max(reconciled.updatedAt, write.createdAt)
        reconciled = Self.applyingMetadataIntents(
            rebased.filter { $0.planID == write.planID },
            to: reconciled
        )
        try await persistence.saveAcknowledgedPlan(
            reconciled,
            removingWriteID: write.id,
            rebasedWrites: rebased.filter { $0.planID == write.planID }
        )
        pendingRESTWrites = rebased
        upsert(reconciled)
        invitationNextCursorByPlanID[write.planID] = nil
        if let creator = actorUserID(), Self.isPublicUserID(creator) {
            let invitation = SharedPlanInvitation(
                invitationID: result.invitationID,
                createdByUserID: creator,
                currentUserCanRevoke: true,
                expiresAt: result.expiresAt,
                revokedAt: nil,
                createdAt: write.createdAt
            )
            invitationsByPlanID[write.planID] = Self.mergingInvitations(
                invitationsByPlanID[write.planID] ?? [],
                [invitation]
            )
        }
    }

    private func validateCreatedInvitation(
        _ result: SharedPlanCreatedInvitation,
        for write: SharedPlanRESTWrite
    ) throws {
        try validateReceipt(result.receipt, for: write)
        guard Self.isStructurallyValidCreatedInvitation(result),
              result.requestID == write.id,
              result.planID == write.planID,
              result.expiresAt == write.expiresAt
        else { throw SharedPlanError.persistenceFailed }
    }

    private func refreshMembersAfterMutation(planID: String) async {
        allocationMemberAuthorityPlanIDs.remove(planID)
        // The mutation receipt has no member resource. Discard any pre-write
        // projection before awaiting the authoritative page so a lost-response
        // replay cannot synthesize a state that an inverse mutation superseded.
        let generation = advanceMemberCollectionGeneration(planID: planID)
        membersByPlanID[planID] = nil
        memberNextCursorByPlanID[planID] = nil
        do {
            let page = try await remote.fetchMembers(
                planID: planID,
                limit: 50,
                cursor: nil
            )
            guard memberCollectionGenerations[planID] == generation else { return }
            membersByPlanID[planID] = page.items
            memberNextCursorByPlanID[planID] = page.nextCursor
        } catch {
            issueMessage = error.localizedDescription
        }
    }

    private func advanceMemberCollectionGeneration(planID: String) -> UInt64 {
        let generation = (memberCollectionGenerations[planID] ?? 0) &+ 1
        memberCollectionGenerations[planID] = generation
        return generation
    }

    private func advanceInvitationCollectionGeneration(planID: String) -> UInt64 {
        let generation = (invitationCollectionGenerations[planID] ?? 0) &+ 1
        invitationCollectionGenerations[planID] = generation
        return generation
    }

    private func invalidateCollectionRequests() {
        notificationCollectionGeneration &+= 1
        memberCollectionGenerations = memberCollectionGenerations.mapValues { $0 &+ 1 }
        invitationCollectionGenerations = invitationCollectionGenerations.mapValues { $0 &+ 1 }
    }

    private func validateReceipt(
        _ receipt: SharedPlanMutationReceipt,
        for write: SharedPlanRESTWrite
    ) throws {
        guard receipt.requestID == write.id else {
            throw SharedPlanError.persistenceFailed
        }
        switch write.kind {
        case .create, .acceptInvitation:
            guard receipt.resultStatus == .active else {
                throw SharedPlanError.persistenceFailed
            }
        case .archive:
            guard let baseRevision = write.baseRevision,
                  receipt.resultRevision == baseRevision + 1,
                  receipt.resultStatus == .archived
            else { throw SharedPlanError.persistenceFailed }
        case .rename, .reopen,
             .revokeMember, .reinstateMember, .transferOwnership,
             .createInvitation, .revokeInvitation:
            guard let baseRevision = write.baseRevision,
                  receipt.resultRevision == baseRevision + 1,
                  receipt.resultStatus == .active
            else { throw SharedPlanError.persistenceFailed }
        }
    }

    private func scheduleOutboxDrain() {
        guard automaticallySchedulesOutboxDrain else { return }
        Task { @MainActor [weak self] in
            await self?.drainRESTOutbox()
        }
    }

    private func scheduleNotificationReadDrain() {
        Task { @MainActor [weak self] in
            await self?.drainNotificationReadOutbox()
        }
    }

    #if DEBUG
    func authorityOperationWaiterCountForTesting() -> Int {
        authorityOperationWaiters.count
    }
    #endif

    private func acquireAuthorityOperation() async {
        guard authorityOperationIsActive else {
            authorityOperationIsActive = true
            return
        }
        await withCheckedContinuation { continuation in
            authorityOperationWaiters.append(continuation)
        }
    }

    private func releaseAuthorityOperation() {
        authorityOperationGeneration &+= 1
        guard !authorityOperationWaiters.isEmpty else {
            authorityOperationIsActive = false
            return
        }
        let continuation = authorityOperationWaiters.removeFirst()
        continuation.resume()
    }

    private func revalidatedAuthorityPlan(
        id: String,
        fetchedPlan: SharedPlan,
        observedGeneration: UInt64
    ) async throws -> SharedPlan {
        guard authorityOperationGeneration != observedGeneration else {
            return fetchedPlan
        }
        return try await authoritativePlan(id: id)
    }

    private func acquireContentOperation() async {
        guard contentOperationIsActive else {
            contentOperationIsActive = true
            return
        }
        await withCheckedContinuation { continuation in
            contentOperationWaiters.append(continuation)
        }
    }

    private func releaseContentOperation() {
        guard !contentOperationWaiters.isEmpty else {
            contentOperationIsActive = false
            return
        }
        let continuation = contentOperationWaiters.removeFirst()
        continuation.resume()
    }

    private static func error(for issue: SharedPlanSyncIssue) -> SharedPlanError {
        switch issue {
        case .membershipRevoked: .membershipRevoked
        case .roleChanged: .insufficientRole
        case .compactionRequired, .serverCompactionRequired:
            .planCompactionRequired
        case .backlogLimit(let maximum, let received):
            .planSyncBacklogLimit(maximum: maximum, received: received)
        case .conflict: .revisionConflict
        case .unavailable(let message): .documentLimit(message)
        case .rejectedLocalChanges(let supportCode):
            .documentLimit(
                supportCode.map {
                    String(localized: "Sharing paused. Your edits are saved on this device. Support code: \($0)", table: "SharedPlans", comment: "Rejected plan edit, with support code")
                } ?? String(localized: "The server couldn’t verify a change. Your edits are still on this device.", table: "SharedPlans", comment: "Why plan editing paused after a rejected change")
            )
        }
    }

    private static func error(for limit: SharedPlanLocalEditLimit) -> SharedPlanError {
        switch limit {
        case .compactionRequired:
            .planCompactionRequired
        case .syncBacklog(let maximum, let pending):
            .planSyncBacklogLimit(maximum: maximum, received: pending + 1)
        }
    }

    private static func permitsSync(_ issue: SharedPlanSyncIssue?) -> Bool {
        switch issue {
        case nil:
            true
        case .membershipRevoked, .roleChanged, .conflict, .unavailable,
             .rejectedLocalChanges, .compactionRequired,
             .serverCompactionRequired, .backlogLimit:
            false
        }
    }

    nonisolated private static func normalizedLocalEditLimit(
        _ limit: SharedPlanLocalEditLimit?,
        pendingCount: Int
    ) -> SharedPlanLocalEditLimit? {
        switch limit {
        case .compactionRequired:
            .compactionRequired
        case .syncBacklog(let maximum, _):
            pendingCount >= maximum
                ? .syncBacklog(maximum: maximum, pending: pendingCount)
                : nil
        case nil:
            pendingCount >= SharedPlanAutomergeDocument.maximumUnacknowledgedOperations
                ? .syncBacklog(
                    maximum: SharedPlanAutomergeDocument.maximumUnacknowledgedOperations,
                    pending: pendingCount
                )
                : nil
        }
    }

    nonisolated private static func localEditLimit(
        afterAcknowledging limit: SharedPlanLocalEditLimit?,
        remainingPendingCount: Int
    ) -> SharedPlanLocalEditLimit? {
        normalizedLocalEditLimit(limit, pendingCount: remainingPendingCount)
    }

    private func updateLocalEditLimit(
        planID: String,
        snapshot: SharedPlanDocumentSnapshot?
    ) {
        let limit = snapshot?.localEditLimit
        guard localEditLimits[planID] != limit else { return }
        localEditLimits[planID] = limit
        switch limit {
        case .compactionRequired:
            reportSyncError(SharedPlanError.planCompactionRequired, stage: .local, planID: planID)
        case .syncBacklog(let maximum, let pending):
            reportSyncError(
                SharedPlanError.planSyncBacklogLimit(maximum: maximum, received: pending),
                stage: .local, planID: planID
            )
        case nil: break
        }
    }

    private func scheduleTransientOutboxRetry() {
        guard outboxRetryTask == nil, !pendingRESTWrites.isEmpty, !isClearingUserData else {
            return
        }
        let seconds = min(60, 1 << min(outboxRetryAttempt, 5))
        outboxRetryAttempt += 1
        outboxRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.outboxRetryTask = nil
            await self.drainRESTOutbox()
        }
    }

    private func scheduleNotificationReadRetry() {
        guard notificationReadRetryTask == nil,
              !notificationReadQueue.isEmpty,
              !isClearingUserData
        else { return }
        let seconds = min(60, 1 << min(notificationReadRetryAttempt, 5))
        notificationReadRetryAttempt += 1
        notificationReadRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.notificationReadRetryTask = nil
            await self.drainNotificationReadOutbox()
        }
    }

    private func bootstrapAcceptedPlan(
        _ plan: SharedPlan,
        removing write: SharedPlanRESTWrite
    ) async throws {
        let bootstrap = try await remote.fetchSyncBootstrap(planID: plan.id)
        let replicaID = UUID()
        let document = try await validatedBootstrapDocument(
            bootstrap,
            for: plan,
            replicaID: replicaID
        )
        let snapshot = await document.snapshot(pendingOperationIDs: [])
        try await persistence.saveBootstrappedPlan(
            plan,
            document: snapshot,
            removingWriteID: write.id
        )
        pendingRESTWrites.removeAll { $0.id == write.id }
        documents[plan.id] = document
        documentSnapshots[plan.id] = snapshot
        upsert(plan)
        do {
            try await inviteCapabilityVault.remove(requestID: write.id)
        } catch {
            issueMessage = SharedPlanError.persistenceFailed.localizedDescription
        }
    }

    private static func merged(
        remote: [SharedPlan],
        local: [SharedPlan],
        pendingWrites: [SharedPlanRESTWrite]
    ) -> [SharedPlan] {
        let localByID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        var byID: [String: SharedPlan] = [:]
        for var plan in remote {
            if let cached = localByID[plan.id] {
                plan.circleKeys = cached.circleKeys
            }
            byID[plan.id] = applyingMetadataIntents(
                pendingWrites.filter { $0.planID == plan.id },
                to: plan
            )
        }
        return byID.values.sorted(by: planOrder)
    }

    private func quarantineRevisionConflict(
        startingWith write: SharedPlanRESTWrite,
        currentRevision: Int?,
        currentPlan: SharedPlan?
    ) async throws {
        let affected = pendingRESTWrites.filter { candidate in
            candidate.planID == write.planID && Self.isMetadataWrite(candidate.kind)
        }.map {
            $0.quarantined(for: .revisionConflict, currentRevision: currentRevision)
        }
        guard !affected.isEmpty else { return }
        var authoritativePlan = currentPlan
        if var remotePlan = authoritativePlan {
            guard remotePlan.id == write.planID else {
                throw SharedPlanError.persistenceFailed
            }
            remotePlan.circleKeys = plans.first(where: { $0.id == write.planID })?.circleKeys ?? []
            authoritativePlan = remotePlan
        }
        try await persistence.saveQuarantinedRESTWrites(
            affected,
            currentPlan: authoritativePlan
        )
        let affectedIDs = Set(affected.map(\.id))
        pendingRESTWrites.removeAll { affectedIDs.contains($0.id) }
        quarantinedRESTWrites = Self.mergingQuarantinedWrites(
            quarantinedRESTWrites,
            affected
        )
        for affectedWrite in affected {
            restWriteIssues[affectedWrite.id] = Self.issueMessage(for: affectedWrite)
        }
        if let authoritativePlan { upsert(authoritativePlan) }
    }

    private func quarantineTerminalFailure(
        _ write: SharedPlanRESTWrite,
        error: CominaviServiceError
    ) async throws {
        let code: String
        let message: String
        let status: Int
        switch error {
        case .server(let value, let detail, let httpStatus):
            code = value
            message = detail
            status = httpStatus
        case .planOwnerRequired(let value, let detail):
            code = value
            message = detail
            status = 403
        case .invitationTokenAlreadyReturned(let detail, _):
            code = "invitation_token_already_returned"
            message = detail
            status = 409
        default:
            throw SharedPlanError.persistenceFailed
        }
        let candidates: [SharedPlanRESTWrite]
        if Self.isMetadataWrite(write.kind) {
            candidates = pendingRESTWrites.filter {
                $0.planID == write.planID && Self.isMetadataWrite($0.kind)
            }
        } else {
            candidates = [write]
        }
        let fetchedPlans: [SharedPlan]?
        if Self.isMetadataWrite(write.kind) {
            fetchedPlans = try? await remote.fetchPlans()
        } else {
            fetchedPlans = nil
        }
        let currentPlan = fetchedPlans?.first(where: { $0.id == write.planID })
        let quarantineReason: SharedPlanRESTWriteQuarantineReason =
            status == 404 && currentPlan == nil ? .membershipRevoked : .terminalFailure
        let lostInvitationID: String?
        if case .invitationTokenAlreadyReturned(_, let invitationID) = error {
            lostInvitationID = invitationID
        } else {
            lostInvitationID = nil
        }
        let quarantined = candidates.map { candidate in
            let normalized: SharedPlanRESTWrite
            if candidate.id == write.id, let lostInvitationID {
                normalized = candidate.recordingInvitationID(lostInvitationID)
            } else {
                normalized = candidate
            }
            return normalized.quarantined(
                for: quarantineReason,
                code: code,
                message: message
            )
        }
        if quarantineReason == .membershipRevoked {
            let visiblePlans = plans.filter { $0.id != write.planID }
            // Remove authority in memory before any fallible recovery I/O.
            plans = visiblePlans
            do {
                let existing: SharedPlanDocumentSnapshot?
                if let loaded = documentSnapshots[write.planID] {
                    existing = loaded
                } else {
                    existing = try await persistence.loadDocument(planID: write.planID)
                }
                let recovery = existing.map {
                    SharedPlanDocumentSnapshot(
                        planID: $0.planID,
                        replicaID: $0.replicaID,
                        actorID: $0.actorID,
                        document: $0.document,
                        pendingOperationIDs: $0.pendingOperationIDs,
                        syncIssue: .membershipRevoked,
                        localEditLimit: $0.localEditLimit,
                        offlineMutationAuthority: $0.offlineMutationAuthority,
                        membershipGeneration: $0.membershipGeneration
                    )
                }
                try await persistence.reconcileCachedPlans(
                    visiblePlans,
                    quarantinedWrites: quarantined,
                    recoveryDocuments: recovery.map { [$0] } ?? []
                )
                if let recovery { documentSnapshots[write.planID] = recovery }
            } catch {
                durableStorageAvailable = false
                throw error
            }
        } else {
            var authoritative = currentPlan
            if var plan = authoritative {
                plan.circleKeys = plans.first(where: { $0.id == write.planID })?.circleKeys ?? []
                authoritative = plan
            }
            try await persistence.saveQuarantinedRESTWrites(
                quarantined,
                currentPlan: authoritative
            )
            if let authoritative { upsert(authoritative) }
        }
        let ids = Set(quarantined.map(\.id))
        pendingRESTWrites.removeAll { ids.contains($0.id) }
        quarantinedRESTWrites = Self.mergingQuarantinedWrites(
            quarantinedRESTWrites,
            quarantined
        )
        for quarantinedWrite in quarantined {
            restWriteIssues[quarantinedWrite.id] = Self.issueMessage(for: quarantinedWrite)
        }
    }

    private static func mergingQuarantinedWrites(
        _ existing: [SharedPlanRESTWrite],
        _ incoming: [SharedPlanRESTWrite]
    ) -> [SharedPlanRESTWrite] {
        var byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for write in incoming { byID[write.id] = write }
        return byID.values.sorted(by: writeOrder)
    }

    /// What a screen says about a write that was set aside. The stored
    /// `quarantineMessage` is the service's English, or this device's text
    /// in the language of the day it was stored, so the stored code picks
    /// the text. Not private: the tests read it.
    static func issueMessage(for write: SharedPlanRESTWrite) -> String {
        switch write.quarantineReason {
        case .membershipRevoked:
            SharedPlanError.membershipRevoked.localizedDescription
        case .revisionConflict:
            SharedPlanError.revisionConflict.localizedDescription
        case .terminalFailure:
            switch write.quarantineCode {
            case "invite_capability_missing"?:
                // This device lost its copy of the link; no service said so.
                String(localized: "Open the invitation link again.")
            case "invitation_token_already_returned"?:
                SharedPlanError.invitationTokenAlreadyReturned(
                    invitationID: write.invitationID ?? ""
                ).localizedDescription
            case let code?:
                CominaviServiceError.localizedDescription(forServiceCode: code)
            case nil:
                SharedPlanError.persistenceFailed.localizedDescription
            }
        case nil:
            ""
        }
    }

    private func discardInvitationWrite(_ write: SharedPlanRESTWrite) async throws {
        try await persistence.removeRESTWrite(id: write.id)
        pendingRESTWrites.removeAll { $0.id == write.id }
        try await inviteCapabilityVault.remove(requestID: write.id)
    }

    /// Removes the request of a Join that the service accepted. A protected
    /// copy of the link that cannot be removed does not undo the Join, as
    /// in `bootstrapAcceptedPlan`.
    private func discardAcceptedInvitationWrite(_ write: SharedPlanRESTWrite) async throws {
        try await persistence.removeRESTWrite(id: write.id)
        pendingRESTWrites.removeAll { $0.id == write.id }
        do {
            try await inviteCapabilityVault.remove(requestID: write.id)
        } catch {
            issueMessage = SharedPlanError.persistenceFailed.localizedDescription
        }
    }

    private func authoritativePlan(id: String) async throws -> SharedPlan {
        guard var remotePlan = try await remote.fetchPlans().first(where: { $0.id == id }) else {
            throw SharedPlanError.membershipRevoked
        }
        remotePlan.circleKeys = plans.first(where: { $0.id == id })?.circleKeys ?? []
        return remotePlan
    }

    private static func isTerminalInvitationError(_ error: CominaviServiceError) -> Bool {
        switch error {
        case .server(_, _, let status):
            [400, 403, 404, 409, 410, 422].contains(status)
        case .revisionConflict:
            true
        case .favoriteMutationRejected:
            false
        case .planOwnerRequired, .invitationTokenAlreadyReturned:
            true
        case .notLoggedIn, .authenticationStorageUnavailable,
             .logoutPending, .accountDeletionPending,
             .circlemsCredentialTransferPending, .invalidResponse:
            false
        }
    }

    private static func isTerminalRESTError(_ error: CominaviServiceError) -> Bool {
        switch error {
        case .server(_, _, let status):
            [400, 403, 404, 409, 422].contains(status)
        case .planOwnerRequired, .invitationTokenAlreadyReturned:
            true
        default:
            false
        }
    }

    private static func isTransientRESTError(_ error: CominaviServiceError) -> Bool {
        guard case .server(_, _, let status) = error else { return false }
        return status == 429 || status >= 500
    }

    private static func isTerminalNotificationReadError(
        _ error: CominaviServiceError
    ) -> Bool {
        guard case .server(_, _, let status) = error else { return false }
        return [400, 404, 409, 422].contains(status)
    }

    private static func applyingMetadataIntents(
        _ writes: [SharedPlanRESTWrite],
        to plan: SharedPlan
    ) -> SharedPlan {
        var result = plan
        for write in writes.sorted(by: writeOrder) {
            switch write.kind {
            case .rename:
                if let name = write.name { result.name = name }
            case .archive:
                result.lifecycle = .archived
            case .reopen:
                result.lifecycle = .active
            case .create, .acceptInvitation:
                break
            case .revokeMember, .reinstateMember, .transferOwnership,
                 .createInvitation, .revokeInvitation:
                break
            }
            result.updatedAt = max(result.updatedAt, write.createdAt)
        }
        return result
    }

    private static func isMetadataWrite(_ kind: SharedPlanRESTWriteKind) -> Bool {
        switch kind {
        case .rename, .archive, .reopen,
             .revokeMember, .reinstateMember, .transferOwnership,
             .createInvitation, .revokeInvitation:
            true
        case .create, .acceptInvitation:
            false
        }
    }

    private static func blocksPlanEditing(_ write: SharedPlanRESTWrite) -> Bool {
        switch write.kind {
        case .rename, .archive, .reopen:
            true
        case .create, .acceptInvitation, .revokeMember, .reinstateMember,
             .transferOwnership, .createInvitation, .revokeInvitation:
            false
        }
    }

    private static func mergingMembers(
        _ existing: [SharedPlanMember],
        _ incoming: [SharedPlanMember]
    ) -> [SharedPlanMember] {
        var result = existing
        for member in incoming {
            if let index = result.firstIndex(where: { $0.userID == member.userID }) {
                result[index] = member
            } else {
                result.append(member)
            }
        }
        return result
    }

    private static func mergingInvitations(
        _ existing: [SharedPlanInvitation],
        _ incoming: [SharedPlanInvitation]
    ) -> [SharedPlanInvitation] {
        var result = existing
        for invitation in incoming {
            if let index = result.firstIndex(where: {
                $0.invitationID == invitation.invitationID
            }) {
                result[index] = invitation
            } else {
                result.append(invitation)
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.invitationID > rhs.invitationID
        }
    }

    private static func mergingNotifications(
        _ existing: [SharedPlanNotificationItem],
        _ incoming: [SharedPlanNotificationItem]
    ) -> [SharedPlanNotificationItem] {
        var result = existing
        for notification in incoming {
            if let index = result.firstIndex(where: { $0.id == notification.id }) {
                var merged = notification
                merged.readAt = notification.readAt ?? result[index].readAt
                result[index] = merged
            } else {
                result.append(notification)
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id > rhs.id
        }
    }

    private static func isCanonicalNotificationID(_ value: String) -> Bool {
        value.utf8.count == 64
            && value == value.lowercased()
            && value.allSatisfy(\.isHexDigit)
    }

    private static func isPublicUserID(_ value: String) -> Bool {
        value.count == 32
            && value == value.lowercased()
            && value.allSatisfy(\.isHexDigit)
    }

    private static func isStructurallyValidCreatedInvitation(
        _ invitation: SharedPlanCreatedInvitation
    ) -> Bool {
        isCanonicalUUIDString(invitation.planID)
            && isCanonicalUUIDString(invitation.invitationID)
            && invitation.receipt.requestID == invitation.requestID
            && invitation.receipt.resultRevision > 0
            && invitation.receipt.resultStatus == .active
            && SharedPlanInvitationLink.isValid(token: invitation.token)
            && invitation.canonicalURL == SharedPlanInvitationLink.canonicalURL(
                token: invitation.token
            )
            && invitation.fallbackURL == SharedPlanInvitationLink.fallbackURL(
                token: invitation.token
            )
    }

    private static func isCanonicalUUIDString(_ value: String) -> Bool {
        guard let uuid = UUID(uuidString: value) else { return false }
        return value == uuid.uuidString.lowercased()
    }

    private struct RecoveryExport: Encodable {
        let v: Int
        let planID: String
        let replicaID: String?
        let actorID: String?
        let automergeSave: String?
        let automergeSaveByteCount: Int?
        let automergeSaveOmittedForSafety: Bool
        let pendingOperationIDs: [String]
        let syncIssue: SharedPlanSyncIssue?
        let localEditLimit: SharedPlanLocalEditLimit?
        let metadataIntents: [SharedPlanRESTWrite]
    }

    private static func recoveryExport(
        snapshot: SharedPlanDocumentSnapshot?,
        intents: [SharedPlanRESTWrite]
    ) -> String? {
        guard let planID = snapshot?.planID ?? intents.first?.planID else { return nil }
        let retainedBytesAreBounded = snapshot.map {
            $0.document.count <= SharedPlanAutomergeDocument.maximumSavedDocumentBytes
        } ?? false
        let value = RecoveryExport(
            v: 1,
            planID: planID,
            replicaID: snapshot?.replicaID.uuidString.lowercased(),
            actorID: snapshot?.actorID.lowercased(),
            automergeSave: retainedBytesAreBounded
                ? snapshot?.document.base64URLEncodedString
                : nil,
            automergeSaveByteCount: snapshot?.document.count,
            automergeSaveOmittedForSafety: snapshot != nil && !retainedBytesAreBounded,
            pendingOperationIDs: (snapshot?.pendingOperationIDs ?? []).map {
                $0.uuidString.lowercased()
            },
            syncIssue: snapshot?.syncIssue,
            localEditLimit: snapshot?.localEditLimit,
            metadataIntents: intents.sorted(by: writeOrder)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeOrder(
        _ lhs: SharedPlanRESTWrite,
        _ rhs: SharedPlanRESTWrite
    ) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString.lowercased() < rhs.id.uuidString.lowercased()
    }
}
