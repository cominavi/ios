import Foundation
import GRDB
import XCTest
@testable import ComiNavi

/// A replica keeps the membership generation of the bootstrap that created
/// it, presents it on every sync connection, and is replaced (never retried)
/// when the server or the hello shows that the generation is not current.
@MainActor
final class SharedPlanReplicaGenerationTests: XCTestCase {
    private let circle = SharedPlanCircleKey(comiketNo: 108, wcID: 8_101)!

    // MARK: - Persistence

    func testFirstOpenStoresBootstrapGenerationWithReplicaAndReloadKeepsIt() async throws {
        let plan = makePlan()
        let path = try temporaryDatabasePath()
        let persistence = try SQLiteSharedPlanPersistence(path: path)
        try await persistence.savePlan(plan, write: nil)
        let server = try serverDocument(for: plan)
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 4)
        )
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            actorUserID: { "user-1" }
        )
        await store.load()

        _ = try await store.documentForSync(planID: plan.id)

        let snapshot = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertEqual(snapshot.membershipGeneration, 4)
        XCTAssertFalse(snapshot.offlineMutationAuthority)
        let reloaded = try await SQLiteSharedPlanPersistence(path: path)
            .loadDocument(planID: plan.id)
        XCTAssertEqual(reloaded?.replicaID, snapshot.replicaID)
        XCTAssertEqual(reloaded?.membershipGeneration, 4)
    }

    func testRebuildKeepsReplicaOnlyInSameGenerationAndDiscardAlwaysRotates() async throws {
        let plan = makePlan()
        let path = try temporaryDatabasePath()
        let persistence = try SQLiteSharedPlanPersistence(path: path)
        try await persistence.savePlan(plan, write: nil)
        let server = try serverDocument(for: plan)
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 4)
        )
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            allowsUnconnectedContentMutations: true,
            actorUserID: { "user-1" }
        )
        await store.load()
        _ = try await store.documentForSync(planID: plan.id)
        let original = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertEqual(original.membershipGeneration, 4)

        _ = try await store.addCircle(circle, to: plan.id)
        try await store.recordSyncIssue(.compactionRequired, planID: plan.id)
        try await store.rebaseUnsyncedContent(planID: plan.id)
        let sameGeneration = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertEqual(sameGeneration.replicaID, original.replicaID)
        XCTAssertEqual(sameGeneration.membershipGeneration, 4)

        await remote.setBootstrap(try await bootstrap(from: server, generation: 5))
        try await store.recordSyncIssue(.compactionRequired, planID: plan.id)
        try await store.rebaseUnsyncedContent(planID: plan.id)
        let laterGeneration = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertNotEqual(laterGeneration.replicaID, original.replicaID)
        XCTAssertEqual(laterGeneration.membershipGeneration, 5)
        XCTAssertEqual(laterGeneration.pendingOperationIDs.count, 1)

        try await store.recordSyncIssue(.compactionRequired, planID: plan.id)
        try await store.discardUnsyncedContentAndRebootstrap(planID: plan.id)
        let discarded = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertFalse(
            [original.replicaID, laterGeneration.replicaID].contains(discarded.replicaID),
            "A discarded branch's replica never continues"
        )
        XCTAssertEqual(discarded.membershipGeneration, 5)

        let reloaded = try await SQLiteSharedPlanPersistence(path: path)
            .loadDocument(planID: plan.id)
        XCTAssertEqual(reloaded?.replicaID, discarded.replicaID)
        XCTAssertEqual(reloaded?.membershipGeneration, 5)
    }

    func testLegacyRowsFromBeforeTheMigrationLoadWithNoGeneration() async throws {
        let plan = makePlan()
        let path = try temporaryDatabasePath()
        let server = try serverDocument(for: plan)
        let legacy = try SharedPlanAutomergeDocument(
            data: await server.save(),
            replicaID: UUID(),
            offlineMutationAuthority: true
        )
        let legacySnapshot = await legacy.snapshot(pendingOperationIDs: [])
        do {
            let current = try SQLiteSharedPlanPersistence(path: path)
            try await current.saveBootstrappedPlan(
                plan,
                document: legacySnapshot,
                removingWriteID: nil
            )
            try await current.saveRecoveryDocument(legacySnapshot)
            // Close before another connection opens the file. Left to
            // deinit, the last connection can close (and checkpoint the WAL)
            // while the next open reads the schema, which then fails at
            // once with "database is locked".
            try await current.close()
        }
        // Rewind the file to the v7 schema: no generation column, and the
        // v8 migration not applied yet.
        do {
            let queue = try DatabaseQueue(path: path)
            try await queue.write { database in
                try database.execute(sql: """
                ALTER TABLE sharedPlanDocument DROP COLUMN membershipGeneration;
                ALTER TABLE sharedPlanArchivedRecovery DROP COLUMN membershipGeneration;
                DELETE FROM grdb_migrations
                WHERE identifier = 'persist-shared-plan-membership-generation-v8';
                """)
            }
            let columns = try await queue.read { database in
                try database.columns(in: "sharedPlanDocument").map(\.name)
            }
            XCTAssertFalse(columns.contains("membershipGeneration"))
            try queue.close()
        }

        let migrated = try SQLiteSharedPlanPersistence(path: path)
        let loaded = try await migrated.loadDocument(planID: plan.id)
        XCTAssertEqual(loaded?.replicaID, legacySnapshot.replicaID)
        XCTAssertEqual(loaded?.offlineMutationAuthority, true)
        XCTAssertNotNil(loaded)
        XCTAssertNil(loaded?.membershipGeneration)
    }

    // MARK: - Presented generation

    func testSyncUpgradePresentsStoredGenerationAndLegacyReplicaPresentsNone() async throws {
        for generation in [Int64(9), nil] {
            let plan = makePlan()
            let server = try serverDocument(for: plan)
            let persistence = InMemorySharedPlanPersistence()
            let replica = try SharedPlanAutomergeDocument(
                data: await server.save(),
                replicaID: UUID(),
                membershipGeneration: generation
            )
            try await persistence.saveBootstrappedPlan(
                plan,
                document: await replica.snapshot(pendingOperationIDs: []),
                removingWriteID: nil
            )
            let socket = GenerationScriptedSocket()
            await socket.enqueue(try hello(planID: plan.id, generation: generation))
            let connector = GenerationRecordingConnector(sockets: [socket])
            let store = SharedPlanStore(
                persistence: persistence,
                syncRequestAuthorizer: GenerationTestAuthorizer(),
                syncConnector: connector,
                actorUserID: { "user-1" }
            )
            await store.load()

            await store.startSync(planID: plan.id)
            _ = await socket.waitForSentFrame(count: 1)

            let headers = await connector.presentedGenerations()
            XCTAssertEqual(headers, [generation.map { String($0) }])
            await store.stopSync(planID: plan.id)
        }
    }

    // MARK: - Rotation

    func testHelloFromLaterGenerationRotatesBeforeAnyFrameAndArchivesEdits() async throws {
        let plan = makePlan()
        let path = try temporaryDatabasePath()
        let persistence = try SQLiteSharedPlanPersistence(path: path)
        let server = try serverDocument(for: plan)
        let staleReplicaID = UUID()
        let stale = try SharedPlanAutomergeDocument(
            data: await server.save(),
            replicaID: staleReplicaID,
            offlineMutationAuthority: true,
            membershipGeneration: 3
        )
        let offlineOperationID = UUID()
        _ = try await stale.addCircle(
            circle,
            operationID: offlineOperationID,
            actorUserID: "user-1",
            authoredAt: Date(timeIntervalSince1970: 1)
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await stale.snapshot(pendingOperationIDs: [offlineOperationID]),
            removingWriteID: nil
        )
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 5)
        )
        let staleSocket = GenerationScriptedSocket()
        let freshSocket = GenerationScriptedSocket()
        await staleSocket.enqueue(try hello(planID: plan.id, generation: 5))
        await freshSocket.enqueue(try hello(planID: plan.id, generation: 5))
        let connector = GenerationRecordingConnector(sockets: [staleSocket, freshSocket])
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()
        _ = try await store.documentForSync(planID: plan.id)
        XCTAssertTrue(
            store.permitsContentMutations(planID: plan.id),
            "The stale replica holds an offline lease before it reconnects"
        )

        await store.startSync(planID: plan.id)
        await connector.waitForConnection(count: 2)
        let freshFrames = await freshSocket.waitForSentFrame(count: 1)

        let staleFrameCount = await staleSocket.sentFrameCount
        XCTAssertEqual(staleFrameCount, 0, "No frame leaves the stale replica")
        let fresh = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertNotEqual(fresh.replicaID, staleReplicaID)
        XCTAssertEqual(fresh.membershipGeneration, 5)
        XCTAssertEqual(fresh.pendingOperationIDs, [])
        XCTAssertFalse(store.plans.first?.circleKeys.contains(circle) ?? true)
        for data in freshFrames {
            let frame = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: data)
            XCTAssertEqual(frame.replicaID, fresh.replicaID)
        }
        let headers = await connector.presentedGenerations()
        XCTAssertEqual(headers, ["3", "5"])

        let archived = try XCTUnwrap(store.archivedRecoveries.values.first)
        XCTAssertEqual(archived.snapshot.replicaID, staleReplicaID)
        XCTAssertEqual(archived.snapshot.pendingOperationIDs, [offlineOperationID])
        XCTAssertEqual(archived.snapshot.membershipGeneration, 3)
        XCTAssertFalse(archived.snapshot.offlineMutationAuthority)
        let export = try XCTUnwrap(
            store.recoveryDocuments.first { $0.id.hasPrefix("archived-") }
        )
        XCTAssertEqual(export.pendingOperationCount, 1)
        XCTAssertTrue(export.exportText.contains(staleReplicaID.uuidString.lowercased()))
        XCTAssertTrue(export.exportText.contains(offlineOperationID.uuidString.lowercased()))

        await store.stopSync(planID: plan.id)
        let reloaded = try SQLiteSharedPlanPersistence(path: path)
        let reloadedDocument = try await reloaded.loadDocument(planID: plan.id)
        XCTAssertEqual(reloadedDocument?.replicaID, fresh.replicaID)
        XCTAssertEqual(reloadedDocument?.membershipGeneration, 5)
        let reloadedArchives = try await reloaded.loadArchivedRecoveryDocuments()
        XCTAssertEqual(reloadedArchives.map(\.snapshot.replicaID), [staleReplicaID])
        XCTAssertEqual(reloadedArchives.first?.snapshot.membershipGeneration, 3)
    }

    func testLostSessionRenegotiatesWithoutQuarantiningPendingOperations() async throws {
        let plan = makePlan()
        let persistence = InMemorySharedPlanPersistence()
        let document = try serverDocument(for: plan)
        let pending = UUID()
        try await document.addCircle(circle, operationID: pending, actorUserID: "user-1", authoredAt: Date())
        try await persistence.saveBootstrappedPlan(
            plan, document: await document.snapshot(pendingOperationIDs: [pending]), removingWriteID: nil
        )
        let codes = [
            "sync_session_missing", "sync_sequence_violation",
            "sync_authority_changed", "sync_temporarily_unavailable",
        ]
        let sockets = (0...codes.count).map { _ in GenerationScriptedSocket() }
        for socket in sockets { await socket.enqueue(try hello(planID: plan.id, generation: nil)) }
        let store = SharedPlanStore(
            persistence: persistence, syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: GenerationRecordingConnector(sockets: sockets), actorUserID: { "user-1" }
        )
        await store.load()
        await store.startSync(planID: plan.id)
        var frames: [SharedPlanClientSyncFrame] = []
        for (index, socket) in sockets.enumerated() {
            let sent = await socket.waitForSentFrame(count: 1)
            let frame = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: sent[0])
            frames.append(frame)
            XCTAssertEqual(frame.seq, 1)
            XCTAssertEqual(frame.replicaID, document.replicaID)
            if index < codes.count {
                await socket.enqueue(try JSONEncoder().encode(SharedPlanSyncErrorFrame(
                    v: 1, type: "error", code: codes[index],
                    message: "Start a new session.", retryable: true, details: nil
                )))
            }
        }
        XCTAssertEqual(Set(frames.map(\.sessionID)).count, codes.count + 1)
        XCTAssertEqual(Set(frames.map(\.frameID)).count, codes.count + 1)
        let saved = try await persistence.loadDocument(planID: plan.id)
        XCTAssertNil(saved?.syncIssue)
        XCTAssertEqual(saved?.pendingOperationIDs, [pending])
        await store.stopSync(planID: plan.id)
    }

    func testRefreshResumesAnOpenPlanWithOnlyTheReinstatedReplica() async throws {
        try await verifyResumedReplica(after: .membershipRevoked)
        try await verifyResumedReplica(after: .roleChanged)
        try await verifyResumedReplica(after: .roleChanged, live: true)
    }

    func testRefreshKeepsTheOriginalBranchWhileAccessIsReadOnly() async throws {
        let cases: [(Bool, SharedPlanSyncIssue)] = [
            (false, .roleChanged), (true, .roleChanged),
            (false, .membershipRevoked), (true, .membershipRevoked),
        ]
        for (archived, issue) in cases {
            var plan = makePlan()
            if archived { plan.lifecycle = .archived } else { plan.role = .viewer }
            let persistence = InMemorySharedPlanPersistence()
            let server = try serverDocument(for: plan)
            try await persistence.saveBootstrappedPlan(
                plan, document: await server.snapshot(pendingOperationIDs: [], syncIssue: issue),
                removingWriteID: nil
            )
            let remote = GenerationRemoteStub(
                plan: plan, bootstrap: try await bootstrap(from: server, generation: 5)
            )
            let store = SharedPlanStore(persistence: persistence, remote: remote, actorUserID: { "user-1" })
            await store.load()
            await store.refresh()
            let fetches = await remote.bootstrapFetchCount
            XCTAssertEqual(fetches, 0)
            XCTAssertEqual(store.documentSnapshots[plan.id]?.syncIssue, issue)
            XCTAssertTrue(store.archivedRecoveries.isEmpty)
        }
    }

    private func verifyResumedReplica(after issue: SharedPlanSyncIssue, live: Bool = false) async throws {
        let plan = makePlan()
        let persistence = InMemorySharedPlanPersistence()
        let server = try serverDocument(for: plan)
        let old = try SharedPlanAutomergeDocument(
            data: await server.save(), replicaID: UUID(), membershipGeneration: 3
        )
        let pending = UUID()
        try await old.addCircle(circle, operationID: pending, actorUserID: "user-1", authoredAt: Date())
        try await persistence.saveBootstrappedPlan(
            plan, document: await old.snapshot(pendingOperationIDs: [pending], syncIssue: live ? nil : issue),
            removingWriteID: nil
        )
        let remote = GenerationRemoteStub(
            plan: plan, bootstrap: try await bootstrap(from: server, generation: 5)
        )
        let socket = GenerationScriptedSocket()
        await socket.enqueue(try hello(planID: plan.id, generation: 5))
        let initial = GenerationScriptedSocket()
        await initial.enqueue(try hello(planID: plan.id, generation: 3))
        let connector = GenerationRecordingConnector(sockets: live ? [initial, socket] : [socket])
        let store = SharedPlanStore(
            persistence: persistence, remote: remote, syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: connector, actorUserID: { "user-1" }
        )
        await store.load()
        await store.startSync(planID: plan.id)
        if live {
            _ = await initial.waitForSentFrame(count: 1)
            await initial.enqueue(try JSONEncoder().encode(SharedPlanSyncErrorFrame(
                v: 1, type: "error", code: "role_changed",
                message: "Reload the plan.", retryable: false, details: nil
            )))
            await waitUntil(store, planID: plan.id) {
                store.syncStatuses[plan.id] == .quarantined(issue)
            }
        }
        XCTAssertEqual(store.syncStatuses[plan.id], .quarantined(issue))
        await store.refresh()
        let sent = await socket.waitForSentFrame(count: 1)
        let generations = await connector.presentedGenerations()
        XCTAssertEqual(generations, live ? ["3", "5"] : ["5"])
        let frame = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: sent[0])
        XCTAssertEqual(frame.replicaID, store.documentSnapshots[plan.id]?.replicaID)
        XCTAssertEqual(store.archivedRecoveries.values.first?.snapshot.pendingOperationIDs, [pending])
        XCTAssertEqual(store.documentSnapshots[plan.id]?.pendingOperationIDs, [])
        XCTAssertNotEqual(store.documentSnapshots[plan.id]?.replicaID, old.replicaID)
        await store.stopSync(planID: plan.id)
    }

    func testHelloMismatchRevokesOfflineAuthorityAndKeepsStoredGeneration() async throws {
        let plan = makePlan()
        let path = try temporaryDatabasePath()
        let persistence = try SQLiteSharedPlanPersistence(path: path)
        let server = try serverDocument(for: plan)
        let staleReplicaID = UUID()
        let stale = try SharedPlanAutomergeDocument(
            data: await server.save(),
            replicaID: staleReplicaID,
            offlineMutationAuthority: true,
            membershipGeneration: 3
        )
        let offlineOperationID = UUID()
        _ = try await stale.addCircle(
            circle,
            operationID: offlineOperationID,
            actorUserID: "user-1",
            authoredAt: Date(timeIntervalSince1970: 1)
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await stale.snapshot(pendingOperationIDs: [offlineOperationID]),
            removingWriteID: nil
        )
        // The new bootstrap is not available, so the stale replica stays the
        // plan's replica after the mismatch.
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 5),
            failsBootstrap: true
        )
        let socket = GenerationScriptedSocket()
        await socket.enqueue(try hello(planID: plan.id, generation: 5))
        let connector = GenerationRecordingConnector(sockets: [socket])
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()

        await store.startSync(planID: plan.id)
        await waitUntil(store, planID: plan.id) {
            store.syncStatuses[plan.id] == .quarantined(.membershipRevoked)
        }

        let fetches = await remote.bootstrapFetchCount
        XCTAssertEqual(fetches, 1)
        let frames = await socket.sentFrameCount
        XCTAssertEqual(frames, 0)
        XCTAssertFalse(store.permitsContentMutations(planID: plan.id))
        let current = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertEqual(current.replicaID, staleReplicaID)
        XCTAssertFalse(current.offlineMutationAuthority)
        XCTAssertEqual(current.membershipGeneration, 3)
        XCTAssertEqual(current.syncIssue, .membershipRevoked)
        XCTAssertEqual(current.pendingOperationIDs, [offlineOperationID])
        await store.stopSync(planID: plan.id)

        let reloaded = try await SQLiteSharedPlanPersistence(path: path)
            .loadDocument(planID: plan.id)
        XCTAssertEqual(reloaded?.replicaID, staleReplicaID)
        XCTAssertEqual(reloaded?.offlineMutationAuthority, false)
        XCTAssertEqual(
            reloaded?.membershipGeneration,
            3,
            "A hello's generation is never copied into the replica"
        )
        XCTAssertEqual(reloaded?.syncIssue, .membershipRevoked)

        let relaunched = SharedPlanStore(persistence: persistence, actorUserID: { "user-1" })
        await relaunched.load()
        XCTAssertFalse(relaunched.permitsContentMutations(planID: plan.id))
    }

    func testHelloDecodesWithAndWithoutMembershipGeneration() throws {
        let planID = "11111111-1111-4111-8111-111111111111"
        let sessionID = "22222222-2222-4222-8222-222222222222"
        let legacy = try JSONDecoder().decode(SharedPlanSyncHello.self, from: Data("""
        {"v":1,"type":"hello","planID":"\(planID)","sessionID":"\(sessionID)",\
        "nextClientSeq":1,"nextServerSeq":1,"mutationsEnabled":true}
        """.utf8))
        XCTAssertNil(legacy.membershipGeneration)
        let current = try JSONDecoder().decode(SharedPlanSyncHello.self, from: Data("""
        {"v":1,"type":"hello","planID":"\(planID)","sessionID":"\(sessionID)",\
        "nextClientSeq":1,"nextServerSeq":1,"mutationsEnabled":true,\
        "membershipGeneration":7}
        """.utf8))
        XCTAssertEqual(current.membershipGeneration, 7)
    }

    func testUnregisteredActorArchivesEditsAndNeverReusesTheReplica() async throws {
        let plan = makePlan()
        let persistence = InMemorySharedPlanPersistence()
        let server = try serverDocument(for: plan)
        let legacyReplicaID = UUID()
        let legacy = try SharedPlanAutomergeDocument(
            data: await server.save(),
            replicaID: legacyReplicaID,
            offlineMutationAuthority: true
        )
        let offlineOperationID = UUID()
        _ = try await legacy.addCircle(
            circle,
            operationID: offlineOperationID,
            actorUserID: "user-1",
            authoredAt: Date(timeIntervalSince1970: 1)
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await legacy.snapshot(pendingOperationIDs: [offlineOperationID]),
            removingWriteID: nil
        )
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 6)
        )
        let legacySocket = GenerationScriptedSocket()
        let freshSocket = GenerationScriptedSocket()
        await legacySocket.enqueue(try hello(planID: plan.id, generation: 6))
        await freshSocket.enqueue(try hello(planID: plan.id, generation: 6))
        let connector = GenerationRecordingConnector(sockets: [legacySocket, freshSocket])
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()

        await store.startSync(planID: plan.id)
        let legacyFrames = await legacySocket.waitForSentFrame(count: 1)
        await legacySocket.enqueue(try unregisteredActorError())
        await connector.waitForConnection(count: 2)
        let freshFrames = await freshSocket.waitForSentFrame(count: 1)

        let fresh = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertNotEqual(fresh.replicaID, legacyReplicaID)
        XCTAssertEqual(fresh.membershipGeneration, 6)
        XCTAssertNil(fresh.syncIssue)
        let legacyFrame = try JSONDecoder().decode(
            SharedPlanClientSyncFrame.self,
            from: try XCTUnwrap(legacyFrames.first)
        )
        XCTAssertEqual(legacyFrame.replicaID, legacyReplicaID)
        for data in freshFrames {
            let frame = try JSONDecoder().decode(SharedPlanClientSyncFrame.self, from: data)
            XCTAssertEqual(frame.replicaID, fresh.replicaID)
            XCTAssertNotEqual(frame.replicaID, legacyReplicaID)
        }
        let activeIdentity = await store.activeSyncDocumentIdentity(planID: plan.id)
        XCTAssertEqual(activeIdentity?.replicaID, fresh.replicaID)
        let headers = await connector.presentedGenerations()
        XCTAssertEqual(headers, [nil, "6"])

        let archived = try XCTUnwrap(store.archivedRecoveries.values.first)
        XCTAssertEqual(archived.snapshot.replicaID, legacyReplicaID)
        XCTAssertEqual(archived.snapshot.pendingOperationIDs, [offlineOperationID])
        let export = try XCTUnwrap(
            store.recoveryDocuments.first { $0.id.hasPrefix("archived-") }
        )
        XCTAssertTrue(export.exportText.contains(offlineOperationID.uuidString.lowercased()))
        let stored = try await persistence.loadDocument(planID: plan.id)
        XCTAssertEqual(stored?.replicaID, fresh.replicaID)
        let fetches = await remote.bootstrapFetchCount
        XCTAssertEqual(fetches, 1)

        await store.stopSync(planID: plan.id)
    }

    func testRotatedReplicaRejectedAgainStopsWithoutAnotherRotation() async throws {
        let plan = makePlan()
        let persistence = InMemorySharedPlanPersistence()
        let server = try serverDocument(for: plan)
        let legacyReplicaID = UUID()
        let legacy = try SharedPlanAutomergeDocument(
            data: await server.save(),
            replicaID: legacyReplicaID
        )
        try await persistence.saveBootstrappedPlan(
            plan,
            document: await legacy.snapshot(pendingOperationIDs: []),
            removingWriteID: nil
        )
        let remote = GenerationRemoteStub(
            plan: plan,
            bootstrap: try await bootstrap(from: server, generation: 6)
        )
        let legacySocket = GenerationScriptedSocket()
        let rotatedSocket = GenerationScriptedSocket()
        await legacySocket.enqueue(try hello(planID: plan.id, generation: 6))
        await rotatedSocket.enqueue(try hello(planID: plan.id, generation: 6))
        let connector = GenerationRecordingConnector(sockets: [legacySocket, rotatedSocket])
        let store = SharedPlanStore(
            persistence: persistence,
            remote: remote,
            syncRequestAuthorizer: GenerationTestAuthorizer(),
            syncConnector: connector,
            actorUserID: { "user-1" }
        )
        await store.load()

        await store.startSync(planID: plan.id)
        _ = await legacySocket.waitForSentFrame(count: 1)
        await legacySocket.enqueue(try unregisteredActorError())
        await connector.waitForConnection(count: 2)
        _ = await rotatedSocket.waitForSentFrame(count: 1)
        let rotatedReplicaID = try XCTUnwrap(store.documentSnapshots[plan.id]?.replicaID)
        XCTAssertNotEqual(rotatedReplicaID, legacyReplicaID)
        XCTAssertTrue(
            store.archivedRecoveries.isEmpty,
            "A replica without unsynced edits needs no archive"
        )

        await rotatedSocket.enqueue(try unregisteredActorError())
        await waitUntil(store, planID: plan.id) {
            if case .unavailable = store.documentSnapshots[plan.id]?.syncIssue { return true }
            return false
        }

        XCTAssertEqual(store.documentSnapshots[plan.id]?.replicaID, rotatedReplicaID)
        let connections = await connector.connectionCount
        XCTAssertEqual(connections, 2)
        let fetches = await remote.bootstrapFetchCount
        XCTAssertEqual(fetches, 1, "The guard stops a second rotation")
        XCTAssertFalse(store.permitsContentMutations(planID: plan.id))

        // A user rebuild must not continue either rejected replica.
        await store.stopSync(planID: plan.id)
        try await store.rebaseUnsyncedContent(planID: plan.id)
        let rebuilt = try XCTUnwrap(store.documentSnapshots[plan.id])
        XCTAssertFalse([legacyReplicaID, rotatedReplicaID].contains(rebuilt.replicaID))
        XCTAssertEqual(rebuilt.membershipGeneration, 6)
    }

    // MARK: - Helpers

    private func makePlan() -> SharedPlan {
        SharedPlan(
            id: UUID().uuidString.lowercased(),
            name: "世代テスト",
            comiketNo: 108,
            ownership: .owned,
            role: .owner,
            lifecycle: .active,
            revision: 1,
            circleKeys: [],
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }

    private func serverDocument(for plan: SharedPlan) throws -> SharedPlanAutomergeDocument {
        try SharedPlanAutomergeDocument(
            fixturePlanID: plan.id,
            comiketNo: plan.comiketNo,
            replicaID: UUID()
        )
    }

    private func bootstrap(
        from server: SharedPlanAutomergeDocument,
        generation: Int64?
    ) async throws -> SharedPlanSyncBootstrap {
        SharedPlanSyncBootstrap(
            v: 1,
            document: await server.save().base64URLEncodedString,
            heads: await server.heads(),
            membershipGeneration: generation
        )
    }

    private func hello(planID: String, generation: Int64?) throws -> Data {
        try JSONEncoder().encode(SharedPlanSyncHello(
            v: 1,
            type: "hello",
            planID: planID,
            sessionID: UUID(),
            nextClientSeq: 1,
            nextServerSeq: 1,
            mutationsEnabled: true,
            membershipGeneration: generation
        ))
    }

    private func unregisteredActorError() throws -> Data {
        try JSONEncoder().encode(SharedPlanSyncErrorFrame(
            v: 1,
            type: "error",
            code: "unregistered_plan_actor",
            message: "This editing session is no longer authorized.",
            retryable: false,
            details: nil
        ))
    }

    private func temporaryDatabasePath() throws -> String {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("shared-plans.sqlite").path
    }

    /// Waits for a store change that makes `condition` true. The store
    /// publishes every snapshot and status change for the plan.
    private func waitUntil(
        _ store: SharedPlanStore,
        planID: String,
        _ condition: @MainActor () -> Bool
    ) async {
        for await _ in store.editorProjectionUpdates(planID: planID) {
            if condition() { return }
        }
    }
}

private struct GenerationTestAuthorizer: SharedPlanSyncRequestAuthorizing {
    func sharedPlanSyncWebSocketRequest(planID: String) async throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(URL(
            string: "wss://cominavi.net/api/v2/plans/\(planID)/sync"
        )))
        request.setValue("Bearer test", forHTTPHeaderField: "Authorization")
        return request
    }
}

private actor GenerationRecordingConnector: SharedPlanSyncConnecting {
    private var sockets: [GenerationScriptedSocket]
    private var requests: [URLRequest] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    var connectionCount: Int { requests.count }

    init(sockets: [GenerationScriptedSocket]) {
        self.sockets = sockets
    }

    func connect(request: URLRequest) async throws -> any SharedPlanSyncSocket {
        guard !sockets.isEmpty else { throw URLError(.cannotConnectToHost) }
        requests.append(request)
        let ready = waiters.filter { requests.count >= $0.0 }
        waiters.removeAll { requests.count >= $0.0 }
        ready.forEach { $0.1.resume() }
        return sockets.removeFirst()
    }

    func presentedGenerations() -> [String?] {
        requests.map { $0.value(forHTTPHeaderField: "X-ComiNavi-Membership-Generation") }
    }

    func waitForConnection(count: Int) async {
        if requests.count >= count { return }
        await withCheckedContinuation { continuation in
            waiters.append((count, continuation))
        }
    }
}

private actor GenerationScriptedSocket: SharedPlanSyncSocket {
    private var receivedQueue: [Data] = []
    private var receiveWaiters: [CheckedContinuation<Data, Error>] = []
    private var sentFrames: [Data] = []
    private var sentWaiters: [(Int, CheckedContinuation<[Data], Never>)] = []
    private var isClosed = false

    var sentFrameCount: Int { sentFrames.count }

    func send(_ data: Data) async throws {
        guard !isClosed else { throw CancellationError() }
        sentFrames.append(data)
        let ready = sentWaiters.filter { sentFrames.count >= $0.0 }
        sentWaiters.removeAll { sentFrames.count >= $0.0 }
        for (_, waiter) in ready { waiter.resume(returning: sentFrames) }
    }

    func receive() async throws -> Data {
        if !receivedQueue.isEmpty { return receivedQueue.removeFirst() }
        guard !isClosed else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            receiveWaiters.append(continuation)
        }
    }

    func close() {
        isClosed = true
        let waiters = receiveWaiters
        receiveWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: CancellationError()) }
    }

    func enqueue(_ data: Data) {
        if let waiter = receiveWaiters.first {
            receiveWaiters.removeFirst()
            waiter.resume(returning: data)
        } else {
            receivedQueue.append(data)
        }
    }

    func waitForSentFrame(count: Int) async -> [Data] {
        if sentFrames.count >= count { return sentFrames }
        return await withCheckedContinuation { continuation in
            sentWaiters.append((count, continuation))
        }
    }
}

private actor GenerationRemoteStub: SharedPlanRemoteServicing {
    private let plan: SharedPlan
    private var bootstrap: SharedPlanSyncBootstrap
    private let failsBootstrap: Bool
    private(set) var bootstrapFetchCount = 0

    init(
        plan: SharedPlan,
        bootstrap: SharedPlanSyncBootstrap,
        failsBootstrap: Bool = false
    ) {
        self.plan = plan
        self.bootstrap = bootstrap
        self.failsBootstrap = failsBootstrap
    }

    func setBootstrap(_ value: SharedPlanSyncBootstrap) {
        bootstrap = value
    }

    func fetchPlans() async throws -> [SharedPlan] { [plan] }

    func fetchSyncBootstrap(planID: String) async throws -> SharedPlanSyncBootstrap {
        guard planID == plan.id else { throw SharedPlanError.planNotFound }
        bootstrapFetchCount += 1
        if failsBootstrap { throw URLError(.notConnectedToInternet) }
        return bootstrap
    }

    func createPlan(
        requestID: UUID,
        name: String,
        comiketNo: Int
    ) async throws -> SharedPlanMutationResult {
        throw SharedPlanError.syncProtocolViolation
    }

    func renamePlan(
        id: String,
        requestID: UUID,
        baseRevision: Int,
        name: String
    ) async throws -> SharedPlanMutationResult {
        throw SharedPlanError.syncProtocolViolation
    }

    func archivePlan(
        id: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        throw SharedPlanError.syncProtocolViolation
    }

    func reopenPlan(
        id: String,
        requestID: UUID,
        baseRevision: Int
    ) async throws -> SharedPlanMutationResult {
        throw SharedPlanError.syncProtocolViolation
    }

    func previewInvitation(token: String) async throws -> SharedPlanInvitationPreview {
        throw SharedPlanError.invalidInvite
    }

    func acceptInvitation(
        token: String,
        requestID: UUID
    ) async throws -> SharedPlanMutationResult {
        throw SharedPlanError.invalidInvite
    }
}
