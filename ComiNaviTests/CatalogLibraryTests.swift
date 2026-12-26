import Foundation
import GRDB
import UIKit
import XCTest
@testable import ComiNavi

@MainActor
final class CatalogLibraryTests: XCTestCase {
    func testDirectCirclemsHeadersRejectMissingAccessTokenBeforeNetworking() throws {
        for accessToken in ["", " ", "\n\t"] {
            XCTAssertThrowsError(
                try CirclemsAPI.authenticatedHeaders(accessToken: accessToken)
            ) { error in
                XCTAssertEqual(
                    error as? CirclemsAPIAuthorizationError,
                    .accessTokenRequired
                )
            }
        }

        let headers = try CirclemsAPI.authenticatedHeaders(accessToken: "  provider-token  ")
        XCTAssertEqual(headers["Authorization"], "Bearer provider-token")
    }

    func testMissingDirectCirclemsTokenFallsBackToBackendCatalog() async throws {
        let circlemsRecorder = CatalogSourceInvocationRecorder()
        let cominaviRecorder = CatalogSourceInvocationRecorder()
        let sources: [CatalogDataMode: any CatalogSource] = [
            .circlems: CatalogSourceStub(
                mode: .circlems,
                behavior: .missingAccessToken,
                recorder: circlemsRecorder
            ),
            .cominavi: CatalogSourceStub(
                mode: .cominavi,
                behavior: .events([.init(id: 230, number: 108)]),
                recorder: cominaviRecorder
            ),
        ]
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            CatalogDataMode.circlems.rawValue,
            forKey: "CatalogLibrary.mode.\(AppEnvironment.current.storageNamespace)"
        )
        let library = CatalogLibrary(
            sources: sources,
            defaults: defaults,
            initialMode: .circlems
        )

        library.start()
        try await waitForFailure(in: library)

        XCTAssertEqual(library.mode, .cominavi)
        XCTAssertEqual(
            defaults.string(forKey: "CatalogLibrary.mode.\(AppEnvironment.current.storageNamespace)"),
            CatalogDataMode.cominavi.rawValue
        )
        let circlemsAvailableEventsCallCount = await circlemsRecorder.availableEventsCallCount
        let cominaviAvailableEventsCallCount = await cominaviRecorder.availableEventsCallCount
        let cominaviConfigurationEventIDs = await cominaviRecorder.configurationEventIDs
        XCTAssertEqual(circlemsAvailableEventsCallCount, 1)
        XCTAssertEqual(cominaviAvailableEventsCallCount, 1)
        XCTAssertEqual(cominaviConfigurationEventIDs, [230])
    }

    func testAuthenticatedUserEntersTheAppShellInEveryCatalogState() {
        XCTAssertEqual(
            EntryContentRoute.resolve(
                accountDeletionPending: false,
                shouldShowSignIn: false
            ),
            .app
        )
        XCTAssertEqual(
            EntryContentRoute.resolve(
                accountDeletionPending: false,
                shouldShowSignIn: true
            ),
            .signIn
        )
        XCTAssertEqual(
            EntryContentRoute.resolve(
                accountDeletionPending: true,
                shouldShowSignIn: true
            ),
            .accountDeletion
        )
    }

    func testReadinessProgressesClampInvalidTotalsAndOverflow() {
        let empty = Readiness.Progress(
            type: .main,
            totalBytes: 0,
            completedBytes: 0
        )
        let completedWithoutTotal = Readiness.Progress(
            type: .image,
            totalBytes: 0,
            completedBytes: 1
        )
        let overflowing = Readiness.Progress(
            type: .main,
            totalBytes: 100,
            completedBytes: 200
        )
        let half = Readiness.Progress(
            type: .image,
            totalBytes: 100,
            completedBytes: 50
        )

        XCTAssertEqual(empty.fractionCompleted, 0)
        XCTAssertEqual(completedWithoutTotal.fractionCompleted, 1)
        XCTAssertEqual(overflowing.fractionCompleted, 1)
        XCTAssertEqual(
            [empty, half].fractionCompleted,
            0.5
        )
    }

    func testStartRequestsPersistedSupportedEvent() async throws {
        let response = eventListResponse(
            events: [
                .init(eventID: 190, eventNumber: 104),
                .init(eventID: 230, eventNumber: 108),
            ],
            latestEventID: 230,
            latestEventNumber: 108
        )
        let service = CatalogServiceStub(eventListResponse: response)
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            190,
            forKey: "CatalogLibrary.selectedEventID.\(AppEnvironment.current.storageNamespace).circlems"
        )
        let library = CatalogLibrary(
            service: service,
            defaults: defaults,
            initialMode: .circlems
        )

        library.start()
        try await waitForFailure(in: library)

        let requestedEventIDs = await service.requestedEventIDs
        XCTAssertEqual(requestedEventIDs, [190])
        XCTAssertEqual(library.events.map(\.number), [108, 104])
        XCTAssertNil(library.dataSource)
    }

    func testSelectedDayPersistsPerEventAndFallsBackToAnAvailableDay() {
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let source = CatalogSourceStub(
            mode: .cominavi,
            behavior: .events([]),
            recorder: CatalogSourceInvocationRecorder()
        )
        let firstLibrary = CatalogLibrary(
            sources: [.cominavi: source],
            defaults: defaults,
            initialMode: .cominavi
        )

        firstLibrary.rememberSelectedDay(
            2,
            forEventNumber: 108,
            availableDayIndices: [1, 2]
        )

        let restoredLibrary = CatalogLibrary(
            sources: [.cominavi: source],
            defaults: defaults,
            initialMode: .cominavi
        )
        XCTAssertEqual(
            restoredLibrary.preferredDay(
                forEventNumber: 108,
                availableDayIndices: [1, 2]
            ),
            2
        )

        restoredLibrary.rememberSelectedDay(
            1,
            forEventNumber: 108,
            availableDayIndices: [1, 2]
        )
        let dayOneLibrary = CatalogLibrary(
            sources: [.cominavi: source],
            defaults: defaults,
            initialMode: .cominavi
        )
        XCTAssertEqual(
            dayOneLibrary.preferredDay(
                forEventNumber: 108,
                availableDayIndices: [1, 2]
            ),
            1
        )
        XCTAssertEqual(
            restoredLibrary.preferredDay(
                forEventNumber: 104,
                availableDayIndices: [1, 2]
            ),
            1,
            "A different Comiket should keep its own day selection"
        )
        XCTAssertEqual(
            restoredLibrary.preferredDay(
                forEventNumber: 108,
                availableDayIndices: [1]
            ),
            1,
            "An unavailable remembered day should fall back safely"
        )
    }

    func testFutureOnlyEventListFailsWithoutRequestingMetadata() async throws {
        let response = eventListResponse(
            events: [.init(eventID: 240, eventNumber: 109)],
            latestEventID: 230,
            latestEventNumber: 108
        )
        let service = CatalogServiceStub(eventListResponse: response)
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let library = CatalogLibrary(
            service: service,
            defaults: defaults,
            initialMode: .circlems
        )

        library.start()
        try await waitForFailure(in: library)

        let requestedEventIDs = await service.requestedEventIDs
        XCTAssertTrue(requestedEventIDs.isEmpty)
        XCTAssertTrue(library.events.isEmpty)
        XCTAssertEqual(
            library.errorMessage,
            "Circle.ms did not return any currently viewable Comiket catalogs."
        )
    }

    func testCatalogVerificationFailureRetriesWithFreshDownloadRecovery() async throws {
        let event = CatalogEvent(id: 108, number: 108)
        let recorder = CatalogRecoveryInvocationRecorder()
        let source = VerificationFailureCatalogSource(event: event, recorder: recorder)
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let library = CatalogLibrary(
            sources: [.cominavi: source],
            defaults: defaults,
            initialMode: .cominavi
        )

        library.start()
        try await waitForFailure(in: library)

        XCTAssertEqual(library.failureRecovery, .redownload)
        var standardConfigurationCount = await recorder.standardConfigurationCount
        var recoveryConfigurationCount = await recorder.recoveryConfigurationCount
        XCTAssertEqual(standardConfigurationCount, 1)
        XCTAssertEqual(recoveryConfigurationCount, 0)

        library.retry()
        try await waitForFailure(in: library)

        standardConfigurationCount = await recorder.standardConfigurationCount
        recoveryConfigurationCount = await recorder.recoveryConfigurationCount
        XCTAssertEqual(standardConfigurationCount, 1)
        XCTAssertEqual(recoveryConfigurationCount, 1)
    }

    func testCirclemsSourceUsesBundledCrawlDataAsOptionalEnrichment() async throws {
        let service = CatalogServiceStub(
            eventListResponse: eventListResponse(
                events: [.init(eventID: 232, eventNumber: 109)],
                latestEventID: 232,
                latestEventNumber: 109
            ),
            catalogBaseResponse: .init(
                response: .init(
                    url: .init(
                        textdbSqlite3UrlSsl: "https://example.com/main.sqlite",
                        imagedb1UrlSsl: "https://example.com/images.sqlite"
                    ),
                    md5: .init(
                        textdbSqlite3UrlSsl: "main-digest",
                        imagedb1UrlSsl: "image-digest"
                    ),
                    updatedate: "2026-12-26"
                ),
                status: "success"
            )
        )

        let configuration = try await CirclemsCatalogSource(service: service).configuration(
            for: .init(id: 232, number: 109)
        )

        let enrichment = try XCTUnwrap(configuration.enrichment)
        XCTAssertEqual(enrichment.resourceURL.lastPathComponent, "crawl-c109-shinagaki.json.xz")
        XCTAssertEqual(enrichment.ocrSearchResourceURL?.lastPathComponent, "crawl-c109-ocr-search.json.xz")
        XCTAssertFalse(enrichment.isRequired)
        XCTAssertTrue(configuration.allowsBookmarkSync)
        XCTAssertTrue(configuration.allowsRemoteMetadata)
        XCTAssertNil(configuration.tagCatalogPayloadSHA256)

        let index = try CatalogEnrichmentIndex(
            data: Data(contentsOf: enrichment.resourceURL)
        )
        // Guard against accidental truncation without pinning the test to one snapshot run.
        XCTAssertGreaterThanOrEqual(index.selectedPostCount, 7_000)
        XCTAssertGreaterThanOrEqual(index.mappedPublicCircleCount, 7_000)
        let store = CatalogEnrichmentStore(
            resourceURL: enrichment.resourceURL,
            ocrSearchResourceURL: enrichment.ocrSearchResourceURL
        )
        try await store.prepare()
        let ocrTexts = await store.ocrSearchTexts()
        XCTAssertGreaterThanOrEqual(ocrTexts.count, 5_000)
        let rawSampleDetails = try await store.details(circleID: 0, publicCircleID: 24_007_195)
        let sampleDetails = try XCTUnwrap(rawSampleDetails)
        XCTAssertTrue(sampleDetails.posts.allSatisfy { $0.provenance.isEmpty && $0.matchedCircleProvenance.isEmpty })
        XCTAssertTrue(sampleDetails.attendanceClaims.allSatisfy { $0.provenance.isEmpty && $0.matchedCircleProvenance.isEmpty })
    }

    func testDemoSourceReturnsDirectLocalDatabaseConfiguration() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cominavi-demo-source-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mainURL = directory.appendingPathComponent("demo-c104-main.sqlite")
        let imageURL = directory.appendingPathComponent("demo-c104-images.sqlite")
        try Data().write(to: mainURL)
        try Data().write(to: imageURL)

        let source = DemoCatalogSource(resourceDirectory: directory)
        let events = try await source.availableEvents()
        let configuration = try await source.configuration(for: try XCTUnwrap(events.first))

        XCTAssertEqual(events, [.init(id: 190, number: 104)])
        XCTAssertEqual(configuration.main.origin, .local(mainURL))
        XCTAssertEqual(configuration.image.origin, .local(imageURL))
        XCTAssertFalse(configuration.allowsBookmarkSync)
        XCTAssertNil(configuration.tagCatalogPayloadSHA256)
    }

    func testDemoSourceDownloadsImmutableReviewCatalog() async throws {
        let baseURL = try XCTUnwrap(URL(string: "https://example.com/review-demo/c104/v2"))
        let configuration = try await DemoCatalogSource(remoteBaseURL: baseURL)
            .configuration(for: DemoCatalogSource.c104)

        XCTAssertEqual(
            configuration.main.origin,
            .remote(baseURL.appendingPathComponent("main.sqlite.gz"))
        )
        XCTAssertEqual(
            configuration.image.origin,
            .remote(baseURL.appendingPathComponent("images.sqlite.gz"))
        )
        XCTAssertEqual(
            configuration.main.digest,
            "caf7b90c8afa825db4c432bf74d243f5"
        )
        XCTAssertEqual(
            configuration.image.digest,
            "4f346666881db2656b3b60b099440d95"
        )
    }

    func testDemoModeCanBeSelectedForAppReview() {
        let service = CatalogServiceStub(
            eventListResponse: eventListResponse(
                events: [.init(eventID: 190, eventNumber: 104)],
                latestEventID: 190,
                latestEventNumber: 104
            )
        )
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let library = CatalogLibrary(service: service, defaults: defaults, initialMode: .circlems)

        library.selectMode(.demo)

        XCTAssertEqual(library.mode, .demo)
        XCTAssertEqual(library.phase, .idle)
        XCTAssertNil(library.dataSource)
        XCTAssertEqual(
            defaults.string(forKey: "CatalogLibrary.mode.\(AppEnvironment.current.storageNamespace)"),
            CatalogDataMode.demo.rawValue
        )
    }

    func testBundledDemoCatalogFixtureOpensThroughCatalogDataSource() async throws {
        try? DirectoryManager.shared.removeCatalogDataFor(
            eventID: DemoCatalogSource.c104.id,
            comiketId: String(DemoCatalogSource.c104.number)
        )
        let configuration = try await bundledDemoCatalogSource()
            .configuration(for: DemoCatalogSource.c104)
        let dataSource = CirclemsDataSource(configuration: configuration)

        for _ in 0 ..< 300 {
            if dataSource.readiness == .ready { break }
            if case .error(let message) = dataSource.readiness {
                XCTFail("Demo catalog failed to open: \(message)")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        let circles = await dataSource.getCircles()
        let mapCatalog = try XCTUnwrap(dataSource.mapCatalog as? SQLiteMapCatalog)
        XCTAssertTrue(mapCatalog.mainDatabase is DatabaseQueue)
        XCTAssertTrue(mapCatalog.imageDatabase is DatabaseQueue)
        let imageIDs = try await mapCatalog.imageDatabase.read { database in
            Set(
                try Int.fetchAll(
                    database,
                    sql: "SELECT id FROM ComiketCircleImage WHERE cutImage IS NOT NULL"
                )
            )
        }
        XCTAssertFalse(circles.isEmpty)
        XCTAssertTrue(
            circles.allSatisfy { imageIDs.contains($0.id) },
            "Every circle in the bundled demo catalog must include its circle-cut image."
        )
        for circle in [circles.first, circles.dropFirst(circles.count / 2).first, circles.last]
            .compactMap({ $0 })
        {
            let imageData = await dataSource.getCircleImage(circleId: circle.id)
            let data = try XCTUnwrap(imageData)
            XCTAssertNotNil(
                UIImage(data: data),
                "Demo circle \(circle.id) must contain decodable image data."
            )
        }
        let day = try XCTUnwrap(dataSource.comiket.days.first)
        let hall = try XCTUnwrap(day.halls.first)
        let scene = try await dataSource.mapCatalog.scene(
            day: day.dayIndex,
            mapID: hall.externalMapId
        )
        let genrePlacements = try await dataSource.mapCatalog.genrePlacements(
            day: day.dayIndex,
            mapID: hall.externalMapId
        )
        let tableIDs = Set(scene.tables.map(\.id))
        XCTAssertFalse(genrePlacements.isEmpty)
        XCTAssertTrue(genrePlacements.allSatisfy { tableIDs.contains($0.tableID) })
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 24 {
                group.addTask {
                    _ = try await dataSource.mapCatalog.scene(
                        day: day.dayIndex,
                        mapID: hall.externalMapId
                    )
                }
            }
            try await group.waitForAll()
        }
        _ = try await dataSource.mapCatalog.circlePlacements(
            in: CatalogMapViewport(
                sceneID: scene.id,
                mapRect: CGRect(origin: .zero, size: scene.size),
                renderedScale: CatalogMapViewport.circleArtworkThreshold
            )
        )

        XCTAssertEqual(dataSource.readiness, .ready)
        XCTAssertEqual(dataSource.comiket.number, 104)
        XCTAssertEqual(circles.count, 23_857)
        XCTAssertNil(dataSource.bookmarkSyncCoordinator)
    }

    func testCatalogLibraryIncludesReviewDemoMode() {
        let library = CatalogLibrary(initialMode: .circlems)

        #if DEBUG || COMINAVI_STAGING
        let expectedModes: Set<CatalogDataMode> = [.cominavi, .circlems, .demo]
        #else
        let expectedModes: Set<CatalogDataMode> = [.cominavi, .demo]
        #endif
        XCTAssertEqual(
            Set(library.availableModes),
            expectedModes
        )
    }

    func testSwitchingCatalogKeepsReadyDataSourceVisibleUntilReplacementIsReady() async throws {
        let baseConfiguration = try await bundledDemoCatalogSource().configuration(
            for: DemoCatalogSource.c104
        )
        let firstEvent = DemoCatalogSource.c104
        let secondEvent = CatalogEvent(id: 191, number: 105)
        let source = MultiEventDemoCatalogSource(
            events: [firstEvent, secondEvent],
            baseConfiguration: baseConfiguration
        )
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let library = CatalogLibrary(
            sources: [.demo: source],
            defaults: defaults,
            initialMode: .demo
        )

        library.start()
        try await waitForReady(in: library)
        let originalDataSource = try XCTUnwrap(library.dataSource)

        library.select(secondEvent)

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while library.phase != .ready, clock.now < deadline {
            if let visibleDataSource = library.dataSource {
                XCTAssertTrue(
                    visibleDataSource === originalDataSource || visibleDataSource.readiness == .ready,
                    "A partially prepared catalog replaced the currently rendered catalog"
                )
            }
            try await Task.sleep(for: .milliseconds(1))
        }

        XCTAssertEqual(library.phase, .ready)
        XCTAssertEqual(library.selectedEvent, secondEvent)
        XCTAssertEqual(library.dataSource?.readiness, .ready)
        XCTAssertFalse(library.dataSource === originalDataSource)
    }

    /// The session of A expires, the catalog stays open, and B signs in.
    func testAnotherAccountOpensTheCatalogWithItsOwnFavorites() async throws {
        let accounts = AccountCatalogAccounts()
        defer { accounts.removeUserData() }
        let (library, _) = try await accountLibrary(accounts)
        library.open(forAccount: accounts.first)
        try await waitForReady(in: library)
        let firstDataSource = try XCTUnwrap(library.dataSource)
        XCTAssertEqual(firstDataSource.userDataAccountID, accounts.first)
        try await firstDataSource.userPlanStore.upsert(unsentFavorite)

        accounts.signedIn = accounts.second
        XCTAssertTrue(library.open(forAccount: accounts.second))
        XCTAssertFalse(library.dataSource === firstDataSource)
        try await waitForReady(in: library)

        let secondDataSource = try XCTUnwrap(library.dataSource)
        XCTAssertEqual(secondDataSource.userDataAccountID, accounts.second)
        XCTAssertEqual(library.selectedEvent, DemoCatalogSource.c104)
        let secondFavorites = try await secondDataSource.userPlanStore
            .allBookmarks(eventNumber: 104)
        XCTAssertEqual(secondFavorites, [])

        accounts.signedIn = accounts.first
        XCTAssertTrue(library.open(forAccount: accounts.first))
        try await waitForReady(in: library)
        let firstFavorites = try await XCTUnwrap(library.dataSource).userPlanStore
            .allBookmarks(eventNumber: 104)
        XCTAssertEqual(firstFavorites.map(\.publicCircleID), [unsentFavorite.publicCircleID])
        XCTAssertEqual(firstFavorites.map(\.syncState), [.pendingUpsert])
    }

    func testTheSameAccountKeepsTheOpenCatalogWhenItSignsInAgain() async throws {
        let accounts = AccountCatalogAccounts()
        defer { accounts.removeUserData() }
        let (library, _) = try await accountLibrary(accounts)
        library.open(forAccount: accounts.first)
        try await waitForReady(in: library)
        let dataSource = try XCTUnwrap(library.dataSource)

        XCTAssertFalse(library.open(forAccount: accounts.first))

        XCTAssertTrue(library.dataSource === dataSource)
        XCTAssertEqual(library.phase, .ready)
    }

    func testACatalogThatStillLoadsForOneAccountDoesNotOpenForAnother() async throws {
        let accounts = AccountCatalogAccounts()
        defer { accounts.removeUserData() }
        let (library, gate) = try await accountLibrary(accounts, holding: accounts.first)
        library.open(forAccount: accounts.first)
        await gate.waitUntilHeld()

        accounts.signedIn = accounts.second
        XCTAssertTrue(library.open(forAccount: accounts.second))
        await gate.release()
        try await waitForReady(in: library)

        XCTAssertEqual(library.dataSource?.userDataAccountID, accounts.second)
    }

    private var unsentFavorite: MapBookmark {
        MapBookmark(
            eventNumber: 104,
            publicCircleID: 9_902,
            catalogCircleID: 9_902,
            updateID: 9_902,
            day: 1,
            mapID: 1,
            tableID: .init(blockID: 99, spaceNumber: 1),
            subspace: 0,
            color: .orange,
            memo: "",
            modifiedAt: Date(),
            syncState: .pendingUpsert
        )
    }

    private func accountLibrary(
        _ accounts: AccountCatalogAccounts,
        holding heldAccount: String? = nil
    ) async throws -> (CatalogLibrary, AccountCatalogGate) {
        let gate = AccountCatalogGate()
        let source = AccountCatalogSource(
            baseConfiguration: try await bundledDemoCatalogSource().configuration(
                for: DemoCatalogSource.c104
            ),
            accounts: accounts,
            heldAccount: heldAccount,
            gate: gate
        )
        let (defaults, suiteName) = isolatedDefaults()
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return (
            CatalogLibrary(sources: [.demo: source], defaults: defaults, initialMode: .demo),
            gate
        )
    }

    func testCancellingCatalogSwitchKeepsOpenCatalog() async throws {
        let baseConfiguration = try await bundledDemoCatalogSource().configuration(
            for: DemoCatalogSource.c104
        )
        let firstEvent = DemoCatalogSource.c104
        let secondEvent = CatalogEvent(id: 191, number: 105)
        let source = MultiEventDemoCatalogSource(
            events: [firstEvent, secondEvent],
            baseConfiguration: baseConfiguration,
            stalledEvent: secondEvent
        )
        let (defaults, suiteName) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let library = CatalogLibrary(
            sources: [.demo: source],
            defaults: defaults,
            initialMode: .demo
        )

        library.start()
        try await waitForReady(in: library)
        let originalDataSource = try XCTUnwrap(library.dataSource)

        library.select(secondEvent)
        XCTAssertEqual(library.switchTarget, secondEvent)
        XCTAssertEqual(library.selectedEvent, firstEvent)

        library.cancelPendingLoad()

        XCTAssertEqual(library.phase, .ready)
        XCTAssertNil(library.switchTarget)
        XCTAssertEqual(library.selectedEvent, firstEvent)
        XCTAssertTrue(library.dataSource === originalDataSource)
    }

    func testRealtimeSnapshotReplacesBundledEnrichmentAndBackfillsOCR() async throws {
        let baseConfiguration = try await bundledDemoCatalogSource().configuration(
            for: DemoCatalogSource.c104
        )
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cominavi-authority-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let shinagakiJSON = """
        [
          {
            "tweet_id": "revoked-post",
            "tweet_url": "https://x.com/circle_one/status/revoked-post",
            "text": "old bundled post",
            "created_at": "2026-08-01T10:00:00Z",
            "author_handle": "circle_one",
            "media": [{"kind": "photo", "url": "https://pbs.twimg.com/media/revoked.jpg"}],
            "post_confidence": "high",
            "placement_confidence": "high",
            "matched_circles": [{"comiket_no": 104, "circle_id": 1, "wc_id": 19006830, "score": 100, "reasons": []}]
          },
          {
            "tweet_id": "active-post",
            "tweet_url": "https://x.com/circle_two/status/active-post",
            "text": "still active post",
            "created_at": "2026-08-01T11:00:00Z",
            "author_handle": "circle_two",
            "media": [{"kind": "photo", "url": "https://pbs.twimg.com/media/active.jpg"}],
            "post_confidence": "high",
            "placement_confidence": "high",
            "matched_circles": [{"comiket_no": 104, "circle_id": 2, "wc_id": 19016910, "score": 100, "reasons": []}]
          }
        ]
        """
        let ocrJSON = """
        {
          "schema_version": 1,
          "minimum_confidence": 0.8,
          "posts": {
            "active-post": "OCR_BACKFILL",
            "revoked-post": "REVOKED_OCR"
          }
        }
        """
        try Data(shinagakiJSON.utf8).write(
            to: directory.appendingPathComponent("crawl-c104-shinagaki.json")
        )
        try Data(ocrJSON.utf8).write(
            to: directory.appendingPathComponent("crawl-c104-ocr-search.json")
        )
        let enrichmentConfig = try XCTUnwrap(
            CatalogEnrichmentConfiguration.bundled(eventNumber: 104, resourceDirectory: directory)
        )
        let configuration = CatalogDataSourceConfiguration(
            eventID: baseConfiguration.eventID,
            eventNumber: baseConfiguration.eventNumber,
            main: baseConfiguration.main,
            image: baseConfiguration.image,
            enrichment: enrichmentConfig,
            allowsBookmarkSync: true,
            allowsRemoteMetadata: false
        )

        let activeUpdate = CominaviRealtimeUpdate(
            cursor: 1,
            eventKey: "snapshot:104:active-post:shinagaki:v1",
            updateKind: "shinagaki_published",
            stateKind: "shinagaki",
            stateValue: "active-post",
            confidence: .high,
            occurredAt: Date(timeIntervalSince1970: 1_785_582_000),
            sourceRevision: 1,
            post: .init(
                id: "active-post",
                url: URL(string: "https://x.com/circle_two/status/active-post"),
                text: "still active post",
                author: .init(
                    xUserID: nil,
                    handle: "circle_two",
                    name: "Circle Two",
                    profileImageURL: nil
                ),
                media: [
                    .init(
                        key: "m1",
                        type: "photo",
                        role: "post_image",
                        url: URL(string: "https://pbs.twimg.com/media/active.jpg")!,
                        previewURL: nil
                    ),
                ]
            ),
            circles: [
                .init(
                    eventNumber: 104,
                    wcID: 19_016_910,
                    circleID: 2,
                    circleName: "Circle Two",
                    day: 1,
                    areaName: nil,
                    blockName: nil,
                    spaceNo: nil,
                    spaceNoSub: nil,
                    location: nil
                ),
            ]
        )
        let realtimeClient = AuthoritySwitchRealtimeClientStub(
            page: CominaviRealtimeUpdatePage(
                updates: [activeUpdate],
                hasMore: false,
                publicationRevision: String(repeating: "b", count: 64),
                publicationGeneration: 1,
                publicationCursor: 0,
                resetRequired: true
            )
        )
        let realtimeStore = CominaviRealtimeStore(
            client: realtimeClient,
            cacheStore: NoopRealtimeCacheStore(),
            retryDelays: []
        )
        let dataSource = CirclemsDataSource(
            configuration: configuration,
            realtimeStore: realtimeStore
        )
        try await dataSource.waitUntilReady()

        // Before the server snapshot commits, bundled fallback enrichment is returned.
        let beforeAll = await dataSource.getCircleEnrichments(refreshesFeed: false)
        XCTAssertEqual(beforeAll[1]?.posts.map(\.id), ["revoked-post"])
        XCTAssertEqual(beforeAll[2]?.posts.map(\.id), ["active-post"])
        XCTAssertEqual(beforeAll[2]?.posts.first?.ocrSearchText, "OCR_BACKFILL")

        let beforeCircle1 = await dataSource.getCircleDetails(circleID: 1)
        XCTAssertEqual(beforeCircle1.enrichment?.posts.map(\.id), ["revoked-post"])
        let beforeCircle2 = await dataSource.getCircleDetails(circleID: 2)
        XCTAssertEqual(beforeCircle2.enrichment?.posts.first?.ocrSearchText, "OCR_BACKFILL")

        // Subscribe before the publication commits, matching CircleDetailView and ExploreModel.
        let rawGenerations = await dataSource.storedFeedGenerations()
        let generations = try XCTUnwrap(rawGenerations)
        var generationIterator = generations.makeAsyncIterator()

        // Once the server commits a snapshot, it becomes sole authority and only OCR is backfilled.
        await realtimeStore.waitForRevalidation(eventNumber: 104)
        await realtimeClient.enable()
        try await realtimeStore.refresh(eventNumber: 104, minimumInterval: 0)
        let committedGeneration = await generationIterator.next()
        XCTAssertEqual(committedGeneration, 1)

        let afterAll = await dataSource.getCircleEnrichments(refreshesFeed: false)
        XCTAssertNil(afterAll[1])
        XCTAssertEqual(afterAll[2]?.posts.map(\.id), ["active-post"])
        XCTAssertEqual(afterAll[2]?.posts.first?.ocrSearchText, "OCR_BACKFILL")

        let afterCircle1 = await dataSource.getCircleDetails(circleID: 1)
        XCTAssertNil(afterCircle1.enrichment)
        let afterCircle2 = await dataSource.getCircleDetails(circleID: 2)
        XCTAssertEqual(afterCircle2.enrichment?.posts.map(\.id), ["active-post"])
        XCTAssertEqual(afterCircle2.enrichment?.posts.first?.ocrSearchText, "OCR_BACKFILL")
    }

    private func isolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "net.cominavi.tests.catalog-library.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func eventListResponse(
        events: [CirclemsAPI.EventListResponseData.Event],
        latestEventID: Int,
        latestEventNumber: Int
    ) -> CirclemsAPI.EventListResponse {
        .init(
            response: .init(
                list: events,
                latestEventID: latestEventID,
                latestEventNumber: latestEventNumber
            ),
            status: "success"
        )
    }

    private func bundledDemoCatalogSource() throws -> DemoCatalogSource {
        let mainURL = try XCTUnwrap(
            CatalogResourceLocator.url(named: "demo-c104-main.sqlite")
        )
        return DemoCatalogSource(resourceDirectory: mainURL.deletingLastPathComponent())
    }

    private func waitForFailure(in library: CatalogLibrary) async throws {
        for _ in 0 ..< 100 {
            if case .failed = library.phase { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Catalog library did not enter its expected failure state.")
    }

    private func waitForReady(in library: CatalogLibrary) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(30))
        while library.phase != .ready || library.dataSource?.readiness != .ready,
              clock.now < deadline
        {
            if case .failed(let message) = library.phase {
                XCTFail("Catalog library failed to open: \(message)")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(library.phase, .ready)
        XCTAssertEqual(library.dataSource?.readiness, .ready)
    }
}

/// Two accounts that no other test uses, and the one that is signed in.
@MainActor
private final class AccountCatalogAccounts {
    let first = AccountCatalogAccounts.newID()
    let second = AccountCatalogAccounts.newID()
    lazy var signedIn = first

    func removeUserData() {
        for account in [first, second] {
            try? DirectoryManager.shared.removeApplicationSupportData(publicUserID: account)
        }
    }

    private static func newID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

private actor AccountCatalogGate {
    private var isHeld = false
    private var isReleased = false
    private var holder: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func hold() async {
        guard !isReleased else { return }
        isHeld = true
        waiter?.resume()
        waiter = nil
        await withCheckedContinuation { holder = $0 }
    }

    func waitUntilHeld() async {
        guard !isHeld else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        isReleased = true
        holder?.resume()
        holder = nil
    }
}

/// Opens the bundled catalog for the account that is signed in, as the
/// ComiNavi catalog does.
private struct AccountCatalogSource: CatalogSource {
    let mode = CatalogDataMode.demo
    let baseConfiguration: CatalogDataSourceConfiguration
    let accounts: AccountCatalogAccounts
    let heldAccount: String?
    let gate: AccountCatalogGate

    func availableEvents() async throws -> [CatalogEvent] {
        [DemoCatalogSource.c104]
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        let account = await accounts.signedIn
        if account == heldAccount { await gate.hold() }
        return CatalogDataSourceConfiguration(
            eventID: event.id,
            eventNumber: event.number,
            main: baseConfiguration.main,
            image: baseConfiguration.image,
            allowsBookmarkSync: false,
            accountPublicUserID: account
        )
    }
}

private struct MultiEventDemoCatalogSource: CatalogSource {
    let mode = CatalogDataMode.demo
    let events: [CatalogEvent]
    let baseConfiguration: CatalogDataSourceConfiguration
    /// An event whose configuration never arrives until the load is cancelled.
    var stalledEvent: CatalogEvent?

    func availableEvents() async throws -> [CatalogEvent] {
        events
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        if event == stalledEvent {
            try await Task.sleep(for: .seconds(600))
        }
        return CatalogDataSourceConfiguration(
            eventID: event.id,
            eventNumber: event.number,
            main: baseConfiguration.main,
            image: baseConfiguration.image,
            allowsBookmarkSync: false
        )
    }
}

private actor CatalogServiceStub: CatalogEventServicing {
    let eventListResponse: CirclemsAPI.EventListResponse
    let catalogBaseResponse: CirclemsAPI.CatalogBaseResponse?
    private(set) var requestedEventIDs: [Int] = []

    init(
        eventListResponse: CirclemsAPI.EventListResponse,
        catalogBaseResponse: CirclemsAPI.CatalogBaseResponse? = nil
    ) {
        self.eventListResponse = eventListResponse
        self.catalogBaseResponse = catalogBaseResponse
    }

    func eventList() async throws -> CirclemsAPI.EventListResponse {
        eventListResponse
    }

    func catalogBase(eventID: Int) async throws -> CirclemsAPI.CatalogBaseResponse {
        requestedEventIDs.append(eventID)
        if let catalogBaseResponse {
            return catalogBaseResponse
        }
        throw CatalogServiceStubError.metadataUnavailable
    }
}

private enum CatalogServiceStubError: LocalizedError {
    case metadataUnavailable

    var errorDescription: String? { "Fixture metadata is intentionally unavailable." }
}

private actor CatalogSourceInvocationRecorder {
    private(set) var availableEventsCallCount = 0
    private(set) var configurationEventIDs: [Int] = []

    func recordAvailableEventsCall() {
        availableEventsCallCount += 1
    }

    func recordConfiguration(eventID: Int) {
        configurationEventIDs.append(eventID)
    }
}

private actor CatalogRecoveryInvocationRecorder {
    private(set) var standardConfigurationCount = 0
    private(set) var recoveryConfigurationCount = 0

    func recordStandardConfiguration() {
        standardConfigurationCount += 1
    }

    func recordRecoveryConfiguration() {
        recoveryConfigurationCount += 1
    }
}

private struct VerificationFailureCatalogSource: CatalogSource {
    let mode = CatalogDataMode.cominavi
    let event: CatalogEvent
    let recorder: CatalogRecoveryInvocationRecorder

    func availableEvents() async throws -> [CatalogEvent] {
        [event]
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        await recorder.recordStandardConfiguration()
        throw CominaviCatalogError.invalidResponse
    }

    func recoveryConfiguration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        await recorder.recordRecoveryConfiguration()
        throw CominaviCatalogError.invalidResponse
    }
}

private struct CatalogSourceStub: CatalogSource {
    enum Behavior: Sendable {
        case missingAccessToken
        case events([CatalogEvent])
    }

    let mode: CatalogDataMode
    let behavior: Behavior
    let recorder: CatalogSourceInvocationRecorder

    func availableEvents() async throws -> [CatalogEvent] {
        await recorder.recordAvailableEventsCall()
        switch behavior {
        case .missingAccessToken:
            throw CirclemsAPIAuthorizationError.accessTokenRequired
        case .events(let events):
            return events
        }
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        await recorder.recordConfiguration(eventID: event.id)
        throw CatalogServiceStubError.metadataUnavailable
    }
}

private actor AuthoritySwitchRealtimeClientStub: CominaviRealtimeFetching {
    private let page: CominaviRealtimeUpdatePage
    private var enabled = false

    init(page: CominaviRealtimeUpdatePage) {
        self.page = page
    }

    func enable() {
        enabled = true
    }

    func realtimeUpdates(
        eventNumber: Int,
        afterCursor: Int,
        publicationRevision: String,
        tagRevision: String?
    ) async throws -> CominaviRealtimeUpdatePage {
        guard enabled else { throw URLError(.notConnectedToInternet) }
        return page
    }
}

private actor NoopRealtimeCacheStore: CominaviRealtimeCachePersisting {
    private var dataByEvent: [Int: Data] = [:]

    func load(eventNumber: Int) async throws -> Data? {
        dataByEvent[eventNumber]
    }

    func save(_ data: Data, eventNumber: Int) async throws {
        dataByEvent[eventNumber] = data
    }
}
