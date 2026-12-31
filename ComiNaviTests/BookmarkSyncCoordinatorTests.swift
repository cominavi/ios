import XCTest

@testable import ComiNavi

final class BookmarkSyncCoordinatorTests: XCTestCase {
    func testUntouchedCanonicalFavoritesImportCirclemsColorsOnce() async throws {
        let localStore = InMemoryUserPlanStore()
        let service = IdempotentFavoriteService(initialRevision: 0)
        let circlemsImport = CirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(
                wcID: 9_902,
                updateID: 9_902,
                circleName: "Imported Circle",
                color: BookmarkColor.green.rawValue,
                memo: "buy new release"
            ),
        ])
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport
        )

        try await coordinator.sync()
        try await coordinator.sync()

        let stored = try await localStore.bookmark(
            eventNumber: 108,
            publicCircleID: 9_902
        )
        let importedPages = await circlemsImport.requestCount()
        let snapshot = await service.currentSnapshot()
        XCTAssertEqual(stored?.color, .green)
        XCTAssertEqual(stored?.memo, "buy new release")
        XCTAssertEqual(stored?.syncState, .synced)
        XCTAssertEqual(snapshot.favorites.map(\.color), [.green])
        XCTAssertEqual(importedPages, 1)
    }

    func testAutomaticDeltaImportFetchesNewCirclemsFavoritesWithoutResurrectingLocalRemovals() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("circlems-delta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("user-plan.sqlite").path
        let firstStore = try SQLiteUserPlanStore(path: path)
        let service = IdempotentFavoriteService(initialRevision: 0)
        let circlemsImport = MutableCirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(
                wcID: 9_902,
                updateID: 9_902,
                circleName: "Initial Circle",
                color: BookmarkColor.green.rawValue,
                memo: "first"
            ),
        ])
        let firstCoordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: firstStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport,
            minimumAutomaticCirclemsImportInterval: .zero
        )
        try await firstCoordinator.sync()
        let firstStored = try await firstStore.bookmark(eventNumber: 108, publicCircleID: 9_902)
        XCTAssertEqual(firstStored?.color, .green)

        // User un-stars 9_902 locally in ComiNavi and removes it from canonical snapshot.
        try await firstStore.remove(eventNumber: 108, publicCircleID: 9_902)
        await service.setFavorites([])

        // Relaunch SQLite store; WebCatalog still has 9_902 plus a brand-new favorite 9_903.
        await circlemsImport.setItems([
            CirclemsFavoriteImportItem(
                wcID: 9_902,
                updateID: 9_902,
                circleName: "Initial Circle",
                color: BookmarkColor.green.rawValue,
                memo: "first"
            ),
            CirclemsFavoriteImportItem(
                wcID: 9_903,
                updateID: 9_903,
                circleName: "New WebCatalog Circle",
                color: BookmarkColor.orange.rawValue,
                memo: "added on web"
            ),
        ])
        let relaunchedStore = try SQLiteUserPlanStore(path: path)
        let relaunchedCoordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: relaunchedStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport,
            minimumAutomaticCirclemsImportInterval: .zero
        )
        try await relaunchedCoordinator.sync()

        let removed = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 9_902)
        let newlyImported = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 9_903)
        let snapshot = await service.currentSnapshot()
        XCTAssertNil(removed)
        XCTAssertEqual(newlyImported?.color, .orange)
        XCTAssertEqual(newlyImported?.memo, "added on web")
        XCTAssertEqual(newlyImported?.syncState, .synced)
        XCTAssertEqual(snapshot.favorites.map(\.publicCircleID), [9_903])
    }

    func testExplicitImportBringsMissingCirclemsFavoritesAndRespectsLocalEdits() async throws {
        let localStore = InMemoryUserPlanStore()
        // Mark initial import completed and canonicalRevision > 0 to simulate an existing user.
        _ = try await localStore.completeInitialCirclemsFavoriteImport(
            eventNumber: 108,
            bookmarks: [],
            completedAt: Date()
        )
        try await localStore.upsert([
            fixtureBookmark(publicCircleID: 9_902, color: .red),
            fixtureBookmark(publicCircleID: 9_903, color: .memoOnly),
        ])
        // Mark 9_903 as synced memo-only.
        if var memo = try await localStore.bookmark(eventNumber: 108, publicCircleID: 9_903) {
            memo.memo = "keep local note"
            memo.syncState = .synced
            try await localStore.upsert(memo)
        }

        let service = IdempotentFavoriteService(initialRevision: 3)
        let circlemsImport = MutableCirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(wcID: 9_902, updateID: 9_902, circleName: "Existing", color: BookmarkColor.green.rawValue, memo: "web"),
            CirclemsFavoriteImportItem(wcID: 9_903, updateID: 9_903, circleName: "Memo Upgrade", color: BookmarkColor.yellow.rawValue, memo: "older web memo"),
            CirclemsFavoriteImportItem(wcID: 104, updateID: 104, circleName: "Pending Delete", color: BookmarkColor.purple.rawValue, memo: "del"),
            CirclemsFavoriteImportItem(wcID: 102, updateID: 102, circleName: "Missing", color: BookmarkColor.cyan.rawValue, memo: "new"),
        ])
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport,
            minimumAutomaticCirclemsImportInterval: .seconds(300)
        )

        // First automatic sync seeds the upgrade baseline without importing missing favorites.
        try await coordinator.sync()
        let baselineMissing = try await localStore.bookmark(eventNumber: 108, publicCircleID: 102)
        XCTAssertNil(baselineMissing)
        let countAfterBaseline = await circlemsImport.requestCount()
        XCTAssertEqual(countAfterBaseline, 1)

        // Subsequent automatic sync inside 300s is throttled.
        try await coordinator.sync()
        let countAfterThrottled = await circlemsImport.requestCount()
        XCTAssertEqual(countAfterThrottled, 1)

        // Queue an unsent pending deletion right before explicit import.
        var deleting = fixtureBookmark(publicCircleID: 104, color: .blue)
        deleting.syncState = .pendingDelete
        try await localStore.upsert(deleting)

        // Explicit import bypasses the interval, adds 102, upgrades memo-only 9_903 keeping note,
        // preserves existing favorite color on 9_902, and does not resurrect unsent pendingDelete 104.
        try await coordinator.sync(importingMissingCirclemsFavorites: true)
        let countAfterExplicit = await circlemsImport.requestCount()
        XCTAssertEqual(countAfterExplicit, 2)
        let existingFavorite = try await localStore.bookmark(eventNumber: 108, publicCircleID: 9_902)
        XCTAssertEqual(existingFavorite?.color, .red)
        let upgraded = try await localStore.bookmark(eventNumber: 108, publicCircleID: 9_903)
        XCTAssertEqual(upgraded?.color, .yellow)
        XCTAssertEqual(upgraded?.memo, "keep local note")
        XCTAssertEqual(upgraded?.syncState, .synced)
        let pendingDeleted = try await localStore.bookmark(eventNumber: 108, publicCircleID: 104)
        XCTAssertNil(pendingDeleted)
        let imported = try await localStore.bookmark(eventNumber: 108, publicCircleID: 102)
        XCTAssertEqual(imported?.color, .cyan)
        XCTAssertEqual(imported?.syncState, .synced)
    }

    func testExplicitImportQueuedDuringAutomaticSyncRunsTrailingExplicitPass() async throws {
        let localStore = InMemoryUserPlanStore()
        _ = try await localStore.completeInitialCirclemsFavoriteImport(
            eventNumber: 108,
            bookmarks: [],
            completedAt: Date()
        )
        let serviceSync = BlockingCominaviFavoriteSync()
        let circlemsImport = MutableCirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(wcID: 9_902, updateID: 9_902, circleName: "Web", color: BookmarkColor.green.rawValue, memo: "web"),
        ])
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: serviceSync,
            circlemsImport: circlemsImport,
            minimumAutomaticCirclemsImportInterval: .seconds(300)
        )

        let autoTask = Task { try await coordinator.sync() }
        await serviceSync.waitUntilFirstFetchStarts()
        let explicitTask = Task { try await coordinator.sync(importingMissingCirclemsFavorites: true) }
        await waitUntil {
            await coordinator.syncQueueSnapshot().requested == 2
        }
        await serviceSync.releaseFirstFetch()
        try await autoTask.value
        try await explicitTask.value

        let requests = await circlemsImport.requestCount()
        let imported = try await localStore.bookmark(eventNumber: 108, publicCircleID: 9_902)
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(imported?.color, .green)
        XCTAssertEqual(imported?.syncState, .synced)
    }

    func testExplicitImportSkipsSyncedLocalRemovalsAndSQLitePreservesLocalMemoAndStates() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("circlems-explicit-sqlite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("user-plan.sqlite").path
        let firstStore = try SQLiteUserPlanStore(path: path)
        let service = IdempotentFavoriteService(initialRevision: 1)
        let circlemsImport = MutableCirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(wcID: 9_902, updateID: 9_902, circleName: "Removed", color: BookmarkColor.green.rawValue, memo: "web"),
            CirclemsFavoriteImportItem(wcID: 102, updateID: 102, circleName: "Missing", color: BookmarkColor.orange.rawValue, memo: "new"),
        ])

        // Simulate user having previously removed 9_902 locally in ComiNavi.
        try await firstStore.upsert(fixtureBookmark(publicCircleID: 9_902, color: .green))
        try await firstStore.remove(eventNumber: 108, publicCircleID: 9_902)

        // Relaunch SQLite and trigger explicit import: 9_902 stays removed, 102 is imported.
        let relaunchedStore = try SQLiteUserPlanStore(path: path)
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: relaunchedStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport,
            minimumAutomaticCirclemsImportInterval: .seconds(300)
        )
        try await coordinator.sync(importingMissingCirclemsFavorites: true)

        let removed = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 9_902)
        let imported = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 102)
        XCTAssertNil(removed)
        XCTAssertEqual(imported?.color, .orange)
        XCTAssertEqual(imported?.syncState, .synced)

        // Verify SQLite mergeImportedCirclemsFavorites preserves local memo on .memoOnly upgrade
        // and leaves .quarantined rows untouched.
        var memoOnly = fixtureBookmark(publicCircleID: 9_903, color: .memoOnly)
        memoOnly.memo = "local note wins"
        memoOnly.syncState = .synced
        var quarantined = fixtureBookmark(publicCircleID: 104, color: .red)
        quarantined.syncState = .quarantined
        try await relaunchedStore.upsert([memoOnly, quarantined])

        var remoteUpgrade = fixtureBookmark(publicCircleID: 9_903, color: .yellow)
        remoteUpgrade.memo = "older circlems memo"
        remoteUpgrade.syncState = .pendingUpsert
        var remoteOverQuarantined = fixtureBookmark(publicCircleID: 104, color: .cyan)
        remoteOverQuarantined.syncState = .pendingUpsert

        let changed = try await relaunchedStore.mergeImportedCirclemsFavorites(
            eventNumber: 108,
            bookmarks: [remoteUpgrade, remoteOverQuarantined],
            seenPublicCircleIDs: [],
            markInitialCompleted: true,
            recordedAt: Date()
        )
        let upgradedSQLite = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 9_903)
        let quarantinedSQLite = try await relaunchedStore.bookmark(eventNumber: 108, publicCircleID: 104)
        XCTAssertEqual(changed, 1)
        XCTAssertEqual(upgradedSQLite?.color, .yellow)
        XCTAssertEqual(upgradedSQLite?.memo, "local note wins")
        XCTAssertEqual(upgradedSQLite?.syncState, .pendingUpsert)
        XCTAssertEqual(quarantinedSQLite?.color, .red)
        XCTAssertEqual(quarantinedSQLite?.syncState, .quarantined)
    }

    func testAutomaticImportBacksOffAfter429RateLimit() async throws {
        actor RateLimitedImportStub: CirclemsFavoriteImportServicing {
            private(set) var calls = 0
            func circlemsFavoriteImportPage(
                eventNumber: Int,
                cursor: String?
            ) async throws -> CirclemsFavoriteImportPage {
                calls += 1
                throw CominaviServiceError.server(code: "rate_limited", message: "429", status: 429)
            }
        }
        let store = InMemoryUserPlanStore()
        let service = IdempotentFavoriteService(initialRevision: 0)
        let importStub = RateLimitedImportStub()
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: store,
            serviceFavoriteSync: service,
            circlemsImport: importStub,
            minimumAutomaticCirclemsImportInterval: .seconds(300)
        )
        // Seed completion + baseline so throttling applies.
        _ = try await store.mergeImportedCirclemsFavorites(
            eventNumber: 108,
            bookmarks: [],
            seenPublicCircleIDs: [],
            markInitialCompleted: true,
            recordedAt: Date()
        )

        try await coordinator.sync()
        try await coordinator.sync()
        let calls = await importStub.calls
        XCTAssertEqual(calls, 1)
    }

    func testCirclemsMemoOnlyRowsRemainNotesInsteadOfGrayFavorites() async throws {
        let localStore = InMemoryUserPlanStore()
        let service = IdempotentFavoriteService(initialRevision: 0)
        let circlemsImport = CirclemsFavoriteImportStub(items: [
            CirclemsFavoriteImportItem(
                wcID: 9_902,
                updateID: 9_902,
                circleName: "Memo Circle",
                color: BookmarkColor.memoOnly.rawValue,
                memo: "check this later"
            ),
        ])
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: service,
            circlemsImport: circlemsImport
        )

        try await coordinator.sync()

        let stored = try await localStore.bookmark(
            eventNumber: 108,
            publicCircleID: 9_902
        )
        let snapshot = await service.currentSnapshot()
        XCTAssertEqual(stored?.color, .memoOnly)
        XCTAssertEqual(stored?.memo, "check this later")
        XCTAssertEqual(stored?.syncState, .synced)
        XCTAssertFalse(stored?.isFavorite ?? true)
        XCTAssertTrue(snapshot.favorites.isEmpty)
    }

    /// A sync that runs for an account that is no longer signed in keeps the
    /// unsent change and the stored request, which replaces every favorite of
    /// the account it reaches.
    func testASyncThatEndsForAnotherAccountKeepsWhatIsUnsent() async throws {
        let localStore = InMemoryUserPlanStore()
        let bookmark = fixtureBookmark()
        try await localStore.upsert(bookmark)
        let mutation = PendingCanonicalFavoriteMutation(
            eventNumber: 108,
            mutationID: UUID(),
            baseRevision: 1,
            favorites: []
        )
        try await localStore.savePendingCanonicalFavoriteMutation(mutation)
        let coordinator = makeCoordinator(store: localStore, service: OtherAccountFavoriteService())

        do {
            try await coordinator.sync()
            XCTFail("The sync must end")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }

        let storedMutation = try await localStore.pendingCanonicalFavoriteMutation(eventNumber: 108)
        let storedBookmark = try await localStore.bookmark(
            eventNumber: 108,
            publicCircleID: bookmark.publicCircleID
        )
        XCTAssertEqual(storedMutation, mutation)
        XCTAssertEqual(storedBookmark?.syncState, .pendingUpsert)
    }

    func testConcurrentRequestsCoalesceIntoOneTrailingReconciliation() async throws {
        let localStore = InMemoryUserPlanStore()
        let serviceSync = BlockingCominaviFavoriteSync()
        let circlemsMirror = RecordingFavoriteRemoteStore()
        let bookmark = fixtureBookmark()
        try await localStore.upsert(bookmark)

        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: serviceSync,
            circlemsMirror: circlemsMirror
        )

        let first = Task { try await coordinator.sync() }
        await serviceSync.waitUntilFirstFetchStarts()
        let trailing = (0..<7).map { _ in
            Task { try await coordinator.sync() }
        }
        await waitUntil {
            await coordinator.syncQueueSnapshot().requested == 8
        }

        await serviceSync.releaseFirstFetch()
        try await first.value
        for task in trailing {
            try await task.value
        }

        let snapshot = await coordinator.syncQueueSnapshot()
        XCTAssertEqual(snapshot.requested, 8)
        XCTAssertEqual(snapshot.completed, 8)
        XCTAssertFalse(snapshot.isRunning)
        let fetchCount = await serviceSync.fetchCount()
        let replacementCount = await serviceSync.replacementCount()
        let servicePublicCircleIDs = await serviceSync.lastPublicCircleIDs()
        let mirrorFetchCount = await circlemsMirror.fetchCount()
        let stored = try await localStore.bookmark(
            eventNumber: 108,
            publicCircleID: bookmark.publicCircleID
        )
        XCTAssertEqual(fetchCount, 2)
        XCTAssertEqual(replacementCount, 1)
        XCTAssertEqual(servicePublicCircleIDs, [bookmark.publicCircleID])
        XCTAssertGreaterThanOrEqual(mirrorFetchCount, 1)
        XCTAssertEqual(stored?.syncState, .synced)
    }

    func testLostResponseReplaysPersistedMutationBeforeRefetchInSameProcess() async throws {
        let store = InMemoryUserPlanStore()
        try await store.upsert(fixtureBookmark())
        let service = IdempotentFavoriteService(failAfterFirstCommit: true)
        let coordinator = makeCoordinator(store: store, service: service)

        do {
            try await coordinator.sync()
            XCTFail("Expected the committed response to be lost")
        } catch is URLError {
            // The exact committed request remains in the durable outbox seam.
        }
        let pending = try await store.pendingCanonicalFavoriteMutation(eventNumber: 108)
        XCTAssertNotNil(pending)
        await service.resetOperationLog()

        try await coordinator.sync()

        let requests = await service.requestedMutations()
        let operations = await service.operationLog()
        let commitCount = await service.commitCount()
        let remainingPending = try await store.pendingCanonicalFavoriteMutation(eventNumber: 108)
        XCTAssertEqual(commitCount, 1)
        XCTAssertEqual(Set(requests.map(\.mutationID)).count, 1)
        XCTAssertEqual(operations.first, "replace")
        XCTAssertNil(remainingPending)
    }

    func testLostResponseRelaunchRetriesSameSQLiteMutationIDAndCreatesOneEvent() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("favorite-outbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("user-plan.sqlite").path
        let firstStore = try SQLiteUserPlanStore(path: path)
        try await firstStore.upsert(fixtureBookmark())
        let service = IdempotentFavoriteService(failAfterFirstCommit: true)

        do {
            try await makeCoordinator(store: firstStore, service: service).sync()
            XCTFail("Expected the first response to be lost")
        } catch is URLError {
            // Expected.
        }
        let persistedValue = try await firstStore.pendingCanonicalFavoriteMutation(eventNumber: 108)
        let persisted = try XCTUnwrap(persistedValue)
        await service.resetOperationLog()

        let relaunchedStore = try SQLiteUserPlanStore(path: path)
        try await makeCoordinator(store: relaunchedStore, service: service).sync()

        let requests = await service.requestedMutations()
        let operations = await service.operationLog()
        let commitCount = await service.commitCount()
        XCTAssertEqual(commitCount, 1)
        XCTAssertTrue(requests.allSatisfy { $0.mutationID == persisted.mutationID })
        XCTAssertEqual(operations.first, "replace")
        let stored = try await relaunchedStore.bookmark(
            eventNumber: 108,
            publicCircleID: fixtureBookmark().publicCircleID
        )
        XCTAssertEqual(stored?.syncState, .synced)
    }

    func testRevisionConflictDurablyRebasesWithNewMutationID() async throws {
        let store = InMemoryUserPlanStore()
        try await store.upsert(fixtureBookmark())
        let service = IdempotentFavoriteService(conflictFirstMutation: true)

        try await makeCoordinator(store: store, service: service).sync()

        let requests = await service.requestedMutations()
        let commitCount = await service.commitCount()
        let remainingPending = try await store.pendingCanonicalFavoriteMutation(eventNumber: 108)
        XCTAssertEqual(requests.map(\.baseRevision), [1, 2])
        XCTAssertEqual(Set(requests.map(\.mutationID)).count, 2)
        XCTAssertEqual(commitCount, 1)
        XCTAssertNil(remainingPending)
    }

    func testCircleMirrorIsAdditiveAndNeverDeletesUnrelatedProviderFavorite() async throws {
        let localStore = InMemoryUserPlanStore()
        try await localStore.upsert(fixtureBookmark())
        let service = IdempotentFavoriteService()
        let unrelated = RemoteFavorite(
            publicCircleID: 123,
            updateID: 123,
            color: .green,
            memo: "provider-owned"
        )
        let mirror = RecordingFavoriteRemoteStore(initial: [unrelated])
        let coordinator = BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: localStore,
            serviceFavoriteSync: service,
            circlemsMirror: mirror
        )

        try await coordinator.sync()

        let remoteIDs = await mirror.publicCircleIDs()
        let deleteCount = await mirror.deleteCount()
        XCTAssertTrue(remoteIDs.contains(unrelated.publicCircleID))
        XCTAssertEqual(deleteCount, 0)
    }

    func testUnknownCircleIsDurablyQuarantinedAndLaterWritesRemainReachable() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("favorite-quarantine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("user-plan.sqlite").path
        let firstStore = try SQLiteUserPlanStore(path: path)
        let invalid = fixtureBookmark(publicCircleID: 9_902, color: .orange)
        let valid = fixtureBookmark(publicCircleID: 9_903, color: .green)
        try await firstStore.upsert([invalid, valid])
        let service = TerminalRejectingFavoriteService(invalidPublicCircleID: invalid.publicCircleID)

        try await makeCoordinator(store: firstStore, service: service).sync()

        let firstRequests = await service.requestedPublicCircleIDs()
        let firstPending = try await firstStore.pendingCanonicalFavoriteMutation(
            eventNumber: 108
        )
        let invalidStored = try await firstStore.bookmark(
            eventNumber: 108,
            publicCircleID: invalid.publicCircleID
        )
        let validStored = try await firstStore.bookmark(
            eventNumber: 108,
            publicCircleID: valid.publicCircleID
        )
        XCTAssertEqual(firstRequests, [[9_902, 9_903], [9_903]])
        XCTAssertNil(firstPending)
        XCTAssertEqual(invalidStored?.syncState, .quarantined)
        XCTAssertEqual(validStored?.syncState, .synced)

        let relaunchedStore = try SQLiteUserPlanStore(path: path)
        let persistedQuarantines = try await relaunchedStore
            .quarantinedCanonicalFavoriteMutations(eventNumber: 108)
        let quarantine = try XCTUnwrap(persistedQuarantines.first)
        XCTAssertEqual(quarantine.code, "unknown_circle")
        XCTAssertEqual(quarantine.affectedPublicCircleIDs, [invalid.publicCircleID])
        XCTAssertEqual(quarantine.mutation.favorites.map(\.publicCircleID), [9_902, 9_903])

        let later = fixtureBookmark(publicCircleID: 9_904, color: .blue)
        try await relaunchedStore.upsert(later)
        try await makeCoordinator(store: relaunchedStore, service: service).sync()
        let allRequests = await service.requestedPublicCircleIDs()
        let laterStored = try await relaunchedStore.bookmark(
            eventNumber: 108,
            publicCircleID: later.publicCircleID
        )
        XCTAssertEqual(allRequests.last, [9_903, 9_904])
        XCTAssertEqual(laterStored?.syncState, .synced)

        try await relaunchedStore.discardQuarantinedCanonicalFavoriteMutation(
            eventNumber: 108,
            mutationID: quarantine.mutation.mutationID
        )
        let remainingQuarantines = try await relaunchedStore
            .quarantinedCanonicalFavoriteMutations(eventNumber: 108)
        let discardedBookmark = try await relaunchedStore.bookmark(
            eventNumber: 108,
            publicCircleID: invalid.publicCircleID
        )
        XCTAssertTrue(remainingQuarantines.isEmpty)
        XCTAssertNil(discardedBookmark)
    }

    private func makeCoordinator(
        store: any UserPlanStoring,
        service: any CominaviFavoriteSyncing
    ) -> BookmarkSyncCoordinator {
        BookmarkSyncCoordinator(
            eventID: 3_248,
            eventNumber: 108,
            catalog: FixtureMapCatalog(),
            localStore: store,
            serviceFavoriteSync: service
        )
    }

    private func fixtureBookmark(
        publicCircleID: Int = 9_902,
        color: BookmarkColor = .orange
    ) -> MapBookmark {
        MapBookmark(
            eventNumber: 108,
            publicCircleID: publicCircleID,
            catalogCircleID: publicCircleID,
            updateID: publicCircleID,
            day: 1,
            mapID: 1,
            tableID: .init(blockID: 99, spaceNumber: 1),
            subspace: 0,
            color: color,
            memo: "offline first",
            modifiedAt: Date(),
            syncState: .pendingUpsert
        )
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @Sendable () async -> Bool
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return }
            await Task.yield()
        }
        XCTFail("Timed out waiting for the sync queue")
    }
}

/// What `CominaviAccountFavorites` answers when another account is signed in.
private struct OtherAccountFavoriteService: CominaviFavoriteSyncing {
    func favoriteSnapshot(eventNumber _: Int) async throws -> CominaviFavoriteSnapshot {
        throw CancellationError()
    }

    func replaceFavorites(
        eventNumber _: Int,
        baseRevision _: Int,
        mutationID _: UUID,
        favorites _: [CominaviFavorite]
    ) async throws -> CominaviFavoriteSnapshot {
        throw CancellationError()
    }
}

private actor TerminalRejectingFavoriteService: CominaviFavoriteSyncing {
    private let invalidPublicCircleID: Int
    private var snapshot = CominaviFavoriteSnapshot(
        eventNumber: 108,
        revision: 1,
        favorites: []
    )
    private var requests: [[Int]] = []

    init(invalidPublicCircleID: Int) {
        self.invalidPublicCircleID = invalidPublicCircleID
    }

    func favoriteSnapshot(eventNumber: Int) async throws -> CominaviFavoriteSnapshot {
        XCTAssertEqual(eventNumber, snapshot.eventNumber)
        return snapshot
    }

    func replaceFavorites(
        eventNumber: Int,
        baseRevision: Int,
        mutationID: UUID,
        favorites: [CominaviFavorite]
    ) async throws -> CominaviFavoriteSnapshot {
        let publicCircleIDs = favorites.map(\.publicCircleID).sorted()
        requests.append(publicCircleIDs)
        if publicCircleIDs.contains(invalidPublicCircleID) {
            throw CominaviServiceError.favoriteMutationRejected(
                code: "unknown_circle",
                message: "One or more favorites are not in the current service catalog.",
                invalidPublicCircleIDs: [invalidPublicCircleID]
            )
        }
        XCTAssertEqual(baseRevision, snapshot.revision)
        snapshot = CominaviFavoriteSnapshot(
            eventNumber: eventNumber,
            revision: snapshot.revision + 1,
            favorites: favorites
        )
        return snapshot
    }

    func requestedPublicCircleIDs() -> [[Int]] { requests }
}

private actor BlockingCominaviFavoriteSync: CominaviFavoriteSyncing {
    private var snapshot = CominaviFavoriteSnapshot(
        eventNumber: 108,
        revision: 1,
        favorites: []
    )
    private var fetches = 0
    private var replacements: [[CominaviFavorite]] = []
    private var firstFetchContinuation: CheckedContinuation<Void, Never>?

    func favoriteSnapshot(eventNumber: Int) async throws -> CominaviFavoriteSnapshot {
        XCTAssertEqual(eventNumber, 108)
        fetches += 1
        if fetches == 1 {
            await withCheckedContinuation { continuation in
                firstFetchContinuation = continuation
            }
        }
        return snapshot
    }

    func replaceFavorites(
        eventNumber: Int,
        baseRevision: Int,
        mutationID: UUID,
        favorites: [CominaviFavorite]
    ) async throws -> CominaviFavoriteSnapshot {
        XCTAssertEqual(eventNumber, 108)
        XCTAssertEqual(baseRevision, snapshot.revision)
        replacements.append(favorites)
        snapshot = CominaviFavoriteSnapshot(
            eventNumber: eventNumber,
            revision: snapshot.revision + 1,
            favorites: favorites
        )
        return snapshot
    }

    func waitUntilFirstFetchStarts() async {
        while fetches == 0 { await Task.yield() }
    }

    func releaseFirstFetch() {
        firstFetchContinuation?.resume()
        firstFetchContinuation = nil
    }

    func fetchCount() -> Int { fetches }
    func replacementCount() -> Int { replacements.count }
    func lastPublicCircleIDs() -> [Int] {
        replacements.last?.map(\.publicCircleID).sorted() ?? []
    }
}

private actor IdempotentFavoriteService: CominaviFavoriteSyncing {
    struct RequestedMutation: Equatable, Sendable {
        let mutationID: UUID
        let baseRevision: Int
        let favorites: [CominaviFavorite]
    }

    private var snapshot: CominaviFavoriteSnapshot
    private var receipts: [UUID: CominaviFavoriteSnapshot] = [:]
    private var requests: [RequestedMutation] = []
    private var operations: [String] = []
    private var commits = 0
    private var shouldLoseFirstResponse: Bool
    private var shouldConflictFirstMutation: Bool

    init(
        initialRevision: Int = 1,
        failAfterFirstCommit: Bool = false,
        conflictFirstMutation: Bool = false
    ) {
        snapshot = CominaviFavoriteSnapshot(
            eventNumber: 108,
            revision: initialRevision,
            favorites: []
        )
        shouldLoseFirstResponse = failAfterFirstCommit
        shouldConflictFirstMutation = conflictFirstMutation
    }

    func favoriteSnapshot(eventNumber: Int) async throws -> CominaviFavoriteSnapshot {
        operations.append("fetch")
        XCTAssertEqual(eventNumber, snapshot.eventNumber)
        return snapshot
    }

    func replaceFavorites(
        eventNumber: Int,
        baseRevision: Int,
        mutationID: UUID,
        favorites: [CominaviFavorite]
    ) async throws -> CominaviFavoriteSnapshot {
        operations.append("replace")
        requests.append(RequestedMutation(
            mutationID: mutationID,
            baseRevision: baseRevision,
            favorites: favorites
        ))
        if let receipt = receipts[mutationID] {
            return receipt
        }
        if shouldConflictFirstMutation {
            shouldConflictFirstMutation = false
            snapshot = CominaviFavoriteSnapshot(
                eventNumber: eventNumber,
                revision: snapshot.revision + 1,
                favorites: []
            )
            throw CominaviServiceError.revisionConflict(
                code: "favorite_revision_conflict",
                message: "Favorite revision changed.",
                currentRevision: snapshot.revision,
                currentPlan: nil
            )
        }
        guard baseRevision == snapshot.revision else {
            throw CominaviServiceError.revisionConflict(
                code: "favorite_revision_conflict",
                message: "Favorite revision changed.",
                currentRevision: snapshot.revision,
                currentPlan: nil
            )
        }
        snapshot = CominaviFavoriteSnapshot(
            eventNumber: eventNumber,
            revision: snapshot.revision + 1,
            favorites: favorites
        )
        receipts[mutationID] = snapshot
        commits += 1
        if shouldLoseFirstResponse {
            shouldLoseFirstResponse = false
            throw URLError(.networkConnectionLost)
        }
        return snapshot
    }

    func requestedMutations() -> [RequestedMutation] { requests }
    func operationLog() -> [String] { operations }
    func commitCount() -> Int { commits }
    func currentSnapshot() -> CominaviFavoriteSnapshot { snapshot }
    func setFavorites(_ favorites: [CominaviFavorite]) {
        snapshot = CominaviFavoriteSnapshot(
            eventNumber: snapshot.eventNumber,
            revision: snapshot.revision + 1,
            favorites: favorites
        )
    }
    func resetOperationLog() { operations = [] }
}

private actor MutableCirclemsFavoriteImportStub: CirclemsFavoriteImportServicing {
    private var items: [CirclemsFavoriteImportItem]
    private var requests = 0

    init(items: [CirclemsFavoriteImportItem]) {
        self.items = items
    }

    func setItems(_ items: [CirclemsFavoriteImportItem]) {
        self.items = items
    }

    func circlemsFavoriteImportPage(
        eventNumber: Int,
        cursor: String?
    ) async throws -> CirclemsFavoriteImportPage {
        XCTAssertEqual(eventNumber, 108)
        XCTAssertNil(cursor)
        requests += 1
        return CirclemsFavoriteImportPage(
            eventNumber: eventNumber,
            items: items,
            nextCursor: nil
        )
    }

    func requestCount() -> Int { requests }
}

private actor CirclemsFavoriteImportStub: CirclemsFavoriteImportServicing {
    private let items: [CirclemsFavoriteImportItem]
    private var requests = 0

    init(items: [CirclemsFavoriteImportItem]) {
        self.items = items
    }

    func circlemsFavoriteImportPage(
        eventNumber: Int,
        cursor: String?
    ) async throws -> CirclemsFavoriteImportPage {
        XCTAssertEqual(eventNumber, 108)
        XCTAssertNil(cursor)
        requests += 1
        return CirclemsFavoriteImportPage(
            eventNumber: eventNumber,
            items: items,
            nextCursor: nil
        )
    }

    func requestCount() -> Int { requests }
}

private actor RecordingFavoriteRemoteStore: FavoriteRemoteStoring {
    private var stored: [Int: RemoteFavorite] = [:]
    private var fetches = 0
    private var adds = 0
    private var deletes = 0

    init(initial: [RemoteFavorite] = []) {
        stored = Dictionary(uniqueKeysWithValues: initial.map { ($0.publicCircleID, $0) })
    }

    func favorites(eventID: Int) async throws -> [RemoteFavorite] {
        fetches += 1
        return Array(stored.values)
    }

    func add(_ bookmark: MapBookmark) async throws {
        adds += 1
        stored[bookmark.publicCircleID] = RemoteFavorite(
            publicCircleID: bookmark.publicCircleID,
            updateID: bookmark.updateID ?? bookmark.catalogCircleID,
            color: bookmark.color,
            memo: bookmark.memo
        )
    }

    func update(_ bookmark: MapBookmark) async throws {
        try await add(bookmark)
    }

    func delete(publicCircleID: Int) async throws {
        deletes += 1
        stored[publicCircleID] = nil
    }

    func fetchCount() -> Int { fetches }
    func addCount() -> Int { adds }
    func deleteCount() -> Int { deletes }
    func publicCircleIDs() -> Set<Int> { Set(stored.keys) }
}
