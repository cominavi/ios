import CryptoKit
import Foundation
import GRDB
import XCTest

@testable import ComiNavi

final class CominaviCatalogTests: XCTestCase {
    func testRemovingDownloadedDataDeletesOnlyTheCatalogRoot() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let catalogRoot = root.appendingPathComponent("CominaviCatalogs", isDirectory: true)
        let sibling = root.appendingPathComponent("keep.txt")
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(
            at: catalogRoot.appendingPathComponent("events/c108", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("partial catalog".utf8).write(
            to: catalogRoot.appendingPathComponent("events/c108/catalog.partial")
        )
        try Data("keep".utf8).write(to: sibling)

        try await CominaviCatalogInstaller.removeAllDownloadedData(
            rootDirectory: catalogRoot
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: catalogRoot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sibling.path))
    }

    func testCanonicalCatalogFixtureDecodesLiterallyAndFreezesCompatibilitySmokeQuery() throws {
        struct Fixture: Decodable {
            struct Smoke: Decodable {
                struct Row: Decodable {
                    let comiketNo: Int
                    let id: Int
                    let WCId: Int
                    let circleName: String
                    let circlems: String?
                    let CirclemsPortalURL: String?
                }

                let query: String
                let row: Row
            }

            let catalogList: CominaviCatalogIndexResponse
            let catalogVersion: CominaviCatalog
            let compatibilitySmoke: Smoke
        }

        let data = try fixtureData()
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        let listItem = try XCTUnwrap(fixture.catalogList.items.first)

        XCTAssertEqual(listItem, fixture.catalogVersion)
        XCTAssertNoThrow(try listItem.validated())
        XCTAssertEqual(
            listItem.sourceMainSHA256,
            "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
        )
        XCTAssertThrowsError(
            try replacingSourceMainDigest(
                in: listItem,
                with: String(repeating: "C", count: 64)
            ).validated()
        )
        XCTAssertEqual(
            listItem.artifact.url,
            "/api/v2/catalogs/108/versions/c108-v1-aaaaaaaaaaaaaaaaaaaaaaaa/artifact"
        )
        XCTAssertEqual(fixture.compatibilitySmoke.row.comiketNo, 108)
        XCTAssertEqual(fixture.compatibilitySmoke.row.id, 9_001)
        XCTAssertEqual(fixture.compatibilitySmoke.row.WCId, 9_001)
        XCTAssertEqual(fixture.compatibilitySmoke.row.circleName, "Fixture Circle")
        XCTAssertNil(fixture.compatibilitySmoke.row.circlems)
        XCTAssertNil(fixture.compatibilitySmoke.row.CirclemsPortalURL)
        XCTAssertTrue(fixture.compatibilitySmoke.query.contains("ComiketCircleImage"))
    }

    func testRecoveryRefreshesManifestBeforeStartingFreshDownload() async throws {
        let root = try temporaryDirectory(named: "recovery-manifest")
        defer { try? FileManager.default.removeItem(at: root) }
        let cached = try makeCatalogDatabase(in: root, versionID: "c108-cached-v1")
        let refreshed = try makeCatalogDatabase(in: root, versionID: "c108-refreshed-v2")
        let installed = CominaviInstalledCatalog(
            catalog: refreshed.catalog,
            url: refreshed.databaseURL,
            isCurrentVersion: true
        )
        let installer = CatalogInstallRecorderStub(installed: installed)
        let source = CominaviCatalogSource(
            service: RefreshingCatalogServiceStub(
                cachedCatalog: cached.catalog,
                refreshedCatalog: refreshed.catalog
            ),
            installer: installer,
            publicUserIDProvider: { "account-a" }
        )

        let events = try await source.availableEvents()
        let event = try XCTUnwrap(events.first)
        let configuration = try await source.recoveryConfiguration(for: event, progress: nil)

        let installedCatalogs = await installer.standardCatalogs
        let redownloadedCatalogs = await installer.redownloadedCatalogs
        XCTAssertTrue(installedCatalogs.isEmpty)
        XCTAssertEqual(redownloadedCatalogs.map(\.versionID), [refreshed.catalog.versionID])
        XCTAssertEqual(configuration.main.origin, .local(refreshed.databaseURL))
        XCTAssertEqual(
            configuration.tagCatalogPayloadSHA256,
            refreshed.catalog.sourceMainSHA256
        )
    }

    func testRangeResumeRefreshesAuthorizationAndInstallsOneRawDatabaseForBothReaders() async throws {
        let root = try temporaryDirectory(named: "range-refresh")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-range-v1")
        let authorizer = CatalogAuthorizerStub()
        let transport = CatalogTransportStub(
            artifact: try Data(contentsOf: fixture.databaseURL),
            catalog: fixture.catalog,
            steps: [.automatic, .status(401), .automatic, .automatic, .automatic]
        )
        let installer = CominaviCatalogInstaller(
            authorizer: authorizer,
            transport: transport,
            rootDirectory: root.appendingPathComponent("installed"),
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )

        let installed = try await installer.install(
            fixture.catalog,
            publicUserID: "0123456789abcdef0123456789abcdef",
            progress: nil
        )

        XCTAssertTrue(installed.isCurrentVersion)
        XCTAssertNoThrow(
            try CirclemsDataSource.validateDatabase(at: installed.url, type: .main)
        )
        XCTAssertNoThrow(
            try CirclemsDataSource.validateDatabase(at: installed.url, type: .image)
        )
        let invalidatedTokens = await authorizer.invalidatedTokens()
        XCTAssertEqual(invalidatedTokens, ["catalog-token-1"])
        let retries = await transport.retryCounts
        XCTAssertEqual(retries.prefix(3), [0, 0, 1])
        XCTAssertTrue(retries.dropFirst(3).allSatisfy { $0 == 0 })
        let requests = await transport.requests()
        XCTAssertGreaterThan(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy {
            $0.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer catalog-token-")
                == true
        })
        XCTAssertTrue(requests.dropFirst().contains {
            $0.value(forHTTPHeaderField: "If-Range") == fixture.catalog.expectedETag
        })

        let source = CominaviCatalogSource(
            service: CatalogServiceStub(catalog: fixture.catalog),
            installer: InstalledCatalogStub(installed: installed),
            publicUserIDProvider: { "0123456789abcdef0123456789abcdef" }
        )
        _ = try await source.availableEvents()
        let configuration = try await source.configuration(
            for: CatalogEvent(id: 108, number: 108)
        )
        XCTAssertEqual(configuration.main.origin, .local(installed.url))
        XCTAssertEqual(configuration.image.origin, .local(installed.url))
        XCTAssertEqual(
            configuration.tagCatalogPayloadSHA256,
            fixture.catalog.sourceMainSHA256
        )
        XCTAssertEqual(configuration.accountPublicUserID, "0123456789abcdef0123456789abcdef")
        XCTAssertFalse(configuration.allowsCirclemsFavoriteMirror)
        XCTAssertFalse(configuration.allowsRemoteMetadata)
    }

    func testRangeDownloadAcceptsStreamingOrProxyResponsesWithoutAdvisoryHeaders() async throws {
        // A streaming response omits Content-Length; a proxy may drop the
        // advisory Accept-Ranges header. Neither may block installation.
        for omitsContentLength in [true, false] {
            let label = omitsContentLength ? "streaming" : "proxy"
            let root = try temporaryDirectory(named: "range-\(label)")
            defer { try? FileManager.default.removeItem(at: root) }
            let fixture = try makeCatalogDatabase(in: root, versionID: "c108-\(label)-v1")
            let transport = CatalogTransportStub(
                artifact: try Data(contentsOf: fixture.databaseURL),
                catalog: fixture.catalog,
                omitsContentLength: omitsContentLength,
                omitsAcceptRanges: !omitsContentLength
            )
            let installer = CominaviCatalogInstaller(
                authorizer: CatalogAuthorizerStub(),
                transport: transport,
                rootDirectory: root.appendingPathComponent("installed"),
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )

            let installed = try await installer.install(
                fixture.catalog,
                publicUserID: "account-a",
                progress: nil
            )

            XCTAssertTrue(installed.isCurrentVersion, label)
            XCTAssertNoThrow(
                try CirclemsDataSource.validateDatabase(at: installed.url, type: .main),
                label
            )
        }
    }

    func testCancellationPreservesCheckpointAndRelaunchContinuesAtDurableRangeBoundary() async throws {
        let root = try temporaryDirectory(named: "cancel-relaunch")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-resume-v1")
        let firstAuthorizer = CatalogAuthorizerStub()
        let firstTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: fixture.databaseURL),
            catalog: fixture.catalog,
            steps: [.automatic, .cancel]
        )
        let installRoot = root.appendingPathComponent("installed")
        let firstInstaller = CominaviCatalogInstaller(
            authorizer: firstAuthorizer,
            transport: firstTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )

        do {
            _ = try await firstInstaller.install(
                fixture.catalog,
                publicUserID: "account-a",
                progress: nil
            )
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected. The first complete range and checkpoint remain durable.
        }

        let secondTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: fixture.databaseURL),
            catalog: fixture.catalog
        )
        let secondInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: secondTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let installed = try await secondInstaller.install(
            fixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.url.path))
        let resumedRequests = await secondTransport.requests()
        let resumedRequest = try XCTUnwrap(resumedRequests.first)
        XCTAssertEqual(resumedRequest.value(forHTTPHeaderField: "Range"), "bytes=65536-131071")
        XCTAssertEqual(
            resumedRequest.value(forHTTPHeaderField: "If-Range"),
            fixture.catalog.expectedETag
        )
    }

    func testExplicitRedownloadDiscardsCheckpointAndRestartsAtByteZero() async throws {
        let root = try temporaryDirectory(named: "fresh-redownload")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-redownload-v1")
        let installRoot = root.appendingPathComponent("installed")
        let interruptedInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: fixture.databaseURL),
                catalog: fixture.catalog,
                steps: [.automatic, .cancel]
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )

        do {
            _ = try await interruptedInstaller.install(
                fixture.catalog,
                publicUserID: "account-a",
                progress: nil
            )
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // The first range remains durable until explicit recovery starts.
        }

        let freshTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: fixture.databaseURL),
            catalog: fixture.catalog
        )
        let recoveryInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: freshTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )

        let installed = try await recoveryInstaller.redownload(
            fixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )

        XCTAssertTrue(installed.isCurrentVersion)
        let recoveryRequests = await freshTransport.requests()
        let firstRecoveryRequest = try XCTUnwrap(recoveryRequests.first)
        XCTAssertEqual(
            firstRecoveryRequest.value(forHTTPHeaderField: "Range"),
            "bytes=0-65535"
        )
        XCTAssertNil(firstRecoveryRequest.value(forHTTPHeaderField: "If-Range"))
    }

    func testExplicitRedownloadRemovesInstalledCatalogAndDoesNotFallBack() async throws {
        let root = try temporaryDirectory(named: "clean-redownload")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-clean-redownload-v1")
        let installRoot = root.appendingPathComponent("installed")
        let installer = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: fixture.databaseURL),
                catalog: fixture.catalog
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let original = try await installer.install(
            fixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        let eventDirectory = original.url.deletingLastPathComponent()
        let staleDirectory = eventDirectory.appendingPathComponent("Corrupt", isDirectory: true)
        try FileManager.default.createDirectory(
            at: staleDirectory,
            withIntermediateDirectories: true
        )
        try Data("stale".utf8).write(
            to: staleDirectory.appendingPathComponent("stale.sqlite")
        )

        let failingTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: fixture.databaseURL),
            catalog: fixture.catalog,
            steps: [.cancel]
        )
        let recoveryInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: failingTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )

        do {
            _ = try await recoveryInstaller.redownload(
                fixture.catalog,
                publicUserID: "account-a",
                progress: nil
            )
            XCTFail("Expected the clean redownload to be cancelled")
        } catch is CancellationError {
            // The old shard must already be gone before the first request begins.
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: original.url.path))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: eventDirectory.appendingPathComponent("current.json").path
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleDirectory.path))
        let installed = try await recoveryInstaller.installedCatalogs(publicUserID: "account-a")
        XCTAssertTrue(installed.isEmpty)
        let requests = await failingTransport.requests()
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Range"), "bytes=0-65535")
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "If-Range"))
    }

    func test200And416AreHandledWithoutBlessingTheWrongRepresentation() async throws {
        let root = try temporaryDirectory(named: "statuses")
        defer { try? FileManager.default.removeItem(at: root) }
        let fullFixture = try makeCatalogDatabase(in: root, versionID: "c108-full-v1")
        let fullTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: fullFixture.databaseURL),
            catalog: fullFixture.catalog,
            steps: [.status(200)]
        )
        let fullInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: fullTransport,
            rootDirectory: root.appendingPathComponent("full"),
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let full = try await fullInstaller.install(
            fullFixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertTrue(full.isCurrentVersion)

        let rangeFixture = try makeCatalogDatabase(in: root, versionID: "c108-416-v1")
        let rangeTransport = CatalogTransportStub(
            artifact: try Data(contentsOf: rangeFixture.databaseURL),
            catalog: rangeFixture.catalog,
            steps: [.status(416), .automatic, .automatic, .automatic]
        )
        let rangeInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: rangeTransport,
            rootDirectory: root.appendingPathComponent("range"),
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let ranged = try await rangeInstaller.install(
            rangeFixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertTrue(ranged.isCurrentVersion)
        let headRequestCount = await rangeTransport.headRequestCount()
        XCTAssertEqual(headRequestCount, 1)
    }

    func testDigestMismatchAnd304KeepThePreviouslyInstalledVersionAtomically() async throws {
        let root = try temporaryDirectory(named: "fallback")
        defer { try? FileManager.default.removeItem(at: root) }
        let installRoot = root.appendingPathComponent("installed")
        let firstFixture = try makeCatalogDatabase(in: root, versionID: "c108-old-v1")
        let firstInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: firstFixture.databaseURL),
                catalog: firstFixture.catalog
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let first = try await firstInstaller.install(
            firstFixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )

        let nextFixture = try makeCatalogDatabase(in: root, versionID: "c108-new-v1")
        let wrongDigestCatalog = replacingDigest(
            in: nextFixture.catalog,
            with: String(repeating: "f", count: 64)
        )
        let mismatchInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: nextFixture.databaseURL),
                catalog: wrongDigestCatalog
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let fallback = try await mismatchInstaller.install(
            wrongDigestCatalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertFalse(fallback.isCurrentVersion)
        XCTAssertEqual(fallback.url, first.url)
        XCTAssertEqual(fallback.catalog.versionID, firstFixture.catalog.versionID)

        let notModifiedInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: nextFixture.databaseURL),
                catalog: nextFixture.catalog,
                steps: [.status(304)]
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let notModifiedFallback = try await notModifiedInstaller.install(
            nextFixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertFalse(notModifiedFallback.isCurrentVersion)
        XCTAssertEqual(notModifiedFallback.url, first.url)
    }

    func testUpdatesLeaveTheOpenVersionInPlaceUntilTheNextOpen() async throws {
        let root = try temporaryDirectory(named: "open-update")
        defer { try? FileManager.default.removeItem(at: root) }
        func source(_ versionID: String) throws -> (CominaviCatalogSource, CominaviCatalog) {
            let fixture = try makeCatalogDatabase(in: root, versionID: versionID)
            let installer = CominaviCatalogInstaller(
                authorizer: CatalogAuthorizerStub(),
                transport: CatalogTransportStub(
                    artifact: try Data(contentsOf: fixture.databaseURL),
                    catalog: fixture.catalog
                ),
                rootDirectory: root.appendingPathComponent("installed"),
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )
            return (
                CominaviCatalogSource(
                    service: CatalogServiceStub(catalog: fixture.catalog),
                    installer: installer,
                    publicUserIDProvider: { "account-a" }
                ),
                fixture.catalog
            )
        }
        func version(_ database: DatabaseQueue) throws -> String? {
            try database.read { try String.fetchOne($0, sql: "SELECT version_id FROM catalog_metadata") }
        }
        func openURL(_ configuration: CatalogDataSourceConfiguration) throws -> URL {
            guard case .local(let url) = configuration.main.origin else {
                throw CominaviCatalogError.invalidDatabase
            }
            return url
        }
        let event = CatalogEvent(id: 108, number: 108)

        let (first, firstCatalog) = try source("c108-open-v1")
        _ = try await first.availableEvents()
        let opened = try await first.configuration(for: event, progress: nil)
        let openedURL = try openURL(opened)
        let bytes = try Data(contentsOf: openedURL)
        let database = try DatabaseQueue(path: openedURL.path)
        let sameVersion = try await first.installUpdate(for: event, openDigest: firstCatalog.artifact.sha256)
        XCTAssertFalse(sameVersion)

        // Two updates: the receipt names only the newest two versions, and
        // the open one is then not among them.
        var newest = first
        for versionID in ["c108-open-v2", "c108-open-v3"] {
            let (next, _) = try source(versionID)
            _ = try await next.availableEvents()
            let isInstalled = try await next.installUpdate(
                for: event,
                openDigest: firstCatalog.artifact.sha256
            )
            XCTAssertTrue(isInstalled)
            XCTAssertEqual(try? Data(contentsOf: openedURL), bytes, "\(versionID) changed the open file")
            XCTAssertEqual(try version(database), "c108-open-v1")
            newest = next
        }

        try database.close()
        let reopened = try openURL(try await newest.configuration(for: event, progress: nil))
        XCTAssertEqual(try version(DatabaseQueue(path: reopened.path)), "c108-open-v3")
        XCTAssertFalse(FileManager.default.fileExists(atPath: openedURL.path), "The next open cleans up")
    }

    func testAFailedUpdateReportsItsErrorAndKeepsTheOpenVersion() async throws {
        let root = try temporaryDirectory(named: "failed-update")
        defer { try? FileManager.default.removeItem(at: root) }
        func installer(_ fixture: (databaseURL: URL, catalog: CominaviCatalog), _ steps: [CatalogTransportStub.Step]) throws -> CominaviCatalogInstaller {
            CominaviCatalogInstaller(
                authorizer: CatalogAuthorizerStub(),
                transport: CatalogTransportStub(
                    artifact: try Data(contentsOf: fixture.databaseURL),
                    catalog: fixture.catalog,
                    steps: steps
                ),
                rootDirectory: root.appendingPathComponent("installed"),
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )
        }
        let old = try makeCatalogDatabase(in: root, versionID: "c108-kept-v1")
        let opened = try await installer(old, []).install(old.catalog, publicUserID: "account-a", progress: nil)
        let new = try makeCatalogDatabase(in: root, versionID: "c108-failed-v2")
        do {
            try await installer(new, [.status(304)]).installUpdate(new.catalog, publicUserID: "account-a")
            XCTFail("A failed update must not look like an installed one")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: opened.url.path))
        }
    }

    func testCatalogIsGloballyDeduplicatedWhileUserPlansUseProviderNeutralPublicUserID() async throws {
        let root = try temporaryDirectory(named: "accounts")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-account-v1")

        func install(for userID: String) async throws -> CominaviInstalledCatalog {
            let installer = CominaviCatalogInstaller(
                authorizer: CatalogAuthorizerStub(),
                transport: CatalogTransportStub(
                    artifact: try Data(contentsOf: fixture.databaseURL),
                    catalog: fixture.catalog
                ),
                rootDirectory: root.appendingPathComponent("installed"),
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )
            return try await installer.install(
                fixture.catalog,
                publicUserID: userID,
                progress: nil
            )
        }

        let accountA = try await install(for: "google-public-user-a")
        let accountB = try await install(for: "circle-public-user-b")
        XCTAssertEqual(accountA.url, accountB.url)
        XCTAssertFalse(accountA.url.path.contains("google-public-user-a"))
        XCTAssertFalse(accountB.url.path.contains("circle-public-user-b"))

        let planA = try DirectoryManager.accountDirectoryName(
            publicUserID: "google-public-user-a"
        )
        let planB = try DirectoryManager.accountDirectoryName(
            publicUserID: "circle-public-user-b"
        )
        XCTAssertNotEqual(planA, planB)
        XCTAssertFalse(planA.contains("google-public-user-a"))
        XCTAssertFalse(planB.contains("circle-public-user-b"))
    }

    func testInvalidCompletedPartialAndCorruptCurrentAreRedownloadedAndStorageIsBounded() async throws {
        let root = try temporaryDirectory(named: "repair-gc")
        defer { try? FileManager.default.removeItem(at: root) }
        let installRoot = root.appendingPathComponent("installed")
        let old = try makeCatalogDatabase(in: root, versionID: "c108-old-repair-v1")
        let oldInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: old.databaseURL),
                catalog: old.catalog
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        _ = try await oldInstaller.install(old.catalog, publicUserID: "account-a", progress: nil)

        let current = try makeCatalogDatabase(in: root, versionID: "c108-current-repair-v1")
        let validBytes = try Data(contentsOf: current.databaseURL)
        let badInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: Data(repeating: 0x7f, count: validBytes.count),
                catalog: current.catalog
            ),
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let fallback = try await badInstaller.install(
            current.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertEqual(fallback.catalog.versionID, old.catalog.versionID)
        XCTAssertFalse(fallback.isCurrentVersion)

        let repairTransport = CatalogTransportStub(artifact: validBytes, catalog: current.catalog)
        let repairInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: repairTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let repaired = try await repairInstaller.install(
            current.catalog,
            publicUserID: "account-b",
            progress: nil
        )
        XCTAssertTrue(repaired.isCurrentVersion)
        let repairRequests = await repairTransport.requests()
        XCTAssertFalse(repairRequests.isEmpty)

        var corruptBytes = try Data(contentsOf: repaired.url)
        corruptBytes[0] ^= 0xff
        try corruptBytes.write(to: repaired.url)
        let corruptRepairTransport = CatalogTransportStub(
            artifact: validBytes,
            catalog: current.catalog
        )
        let corruptRepairInstaller = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: corruptRepairTransport,
            rootDirectory: installRoot,
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let repairedAgain = try await corruptRepairInstaller.install(
            current.catalog,
            publicUserID: "account-a",
            progress: nil
        )
        XCTAssertTrue(repairedAgain.isCurrentVersion)
        let corruptRepairRequests = await corruptRepairTransport.requests()
        XCTAssertFalse(corruptRepairRequests.isEmpty)

        let eventDirectory = repaired.url.deletingLastPathComponent()
        let installedFiles = try FileManager.default.contentsOfDirectory(
            at: eventDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("catalog-") && $0.pathExtension == "sqlite" }
        XCTAssertLessThanOrEqual(installedFiles.count, 2)
        let downloads = eventDirectory.appendingPathComponent("Downloads", isDirectory: true)
        let downloadFiles = (try? FileManager.default.contentsOfDirectory(
            at: downloads,
            includingPropertiesForKeys: nil
        )) ?? []
        XCTAssertLessThanOrEqual(downloadFiles.count, 2)
    }

    func testRetryBudgetsBoundPersistentGET500AndGETOrHEAD401() async throws {
        let root = try temporaryDirectory(named: "retry-budgets")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-budget-v1")
        let bytes = try Data(contentsOf: fixture.databaseURL)

        func attempt(
            name: String,
            steps: [CatalogTransportStub.Step]
        ) async -> (CatalogTransportStub, CatalogAuthorizerStub) {
            let transport = CatalogTransportStub(
                artifact: bytes,
                catalog: fixture.catalog,
                steps: steps
            )
            let authorizer = CatalogAuthorizerStub()
            let installer = CominaviCatalogInstaller(
                authorizer: authorizer,
                transport: transport,
                rootDirectory: root.appendingPathComponent(name),
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )
            do {
                _ = try await installer.install(
                    fixture.catalog,
                    publicUserID: "account-a",
                    progress: nil
                )
                XCTFail("Expected bounded terminal response for \(name)")
            } catch {
                // Expected: no prior installed receipt exists for fallback.
            }
            return (transport, authorizer)
        }

        let (serverTransport, _) = await attempt(
            name: "server",
            steps: Array(repeating: .status(500), count: 8)
        )
        let serverRequests = await serverTransport.requests()
        XCTAssertEqual(serverRequests.count, 6)
        let serverRetries = await serverTransport.retryCounts
        XCTAssertEqual(serverRetries, [0, 1, 2, 3, 4, 5])

        let (getAuthTransport, getAuthorizer) = await attempt(
            name: "get-auth",
            steps: [.status(401), .status(401), .automatic]
        )
        let getAuthRequests = await getAuthTransport.requests()
        let getInvalidations = await getAuthorizer.invalidatedTokens()
        XCTAssertEqual(getAuthRequests.count, 2)
        XCTAssertEqual(getInvalidations.count, 1)

        let (headAuthTransport, headAuthorizer) = await attempt(
            name: "head-auth",
            steps: [.status(416), .status(401), .status(416), .status(401), .automatic]
        )
        let headAuthRequests = await headAuthTransport.requests()
        let headInvalidations = await headAuthorizer.invalidatedTokens()
        XCTAssertEqual(headAuthRequests.count, 4)
        let headRetries = await headAuthTransport.retryCounts
        XCTAssertEqual(headRetries, [0, 0, 1, 1])
        XCTAssertEqual(headInvalidations.count, 1)
    }

    func testReopeningVerifiedCatalogSkipsTheFullHashUntilTheFileChanges() async throws {
        let root = try temporaryDirectory(named: "verified-reopen")
        defer { try? FileManager.default.removeItem(at: root) }
        let installRoot = root.appendingPathComponent("installed")
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-verified-v1")
        let validBytes = try Data(contentsOf: fixture.databaseURL)
        func makeInstaller(_ transport: CatalogTransportStub) -> CominaviCatalogInstaller {
            CominaviCatalogInstaller(
                authorizer: CatalogAuthorizerStub(),
                transport: transport,
                rootDirectory: installRoot,
                chunkBytes: 64 * 1_024,
                retryDelay: .zero
            )
        }

        let installed = try await makeInstaller(
            CatalogTransportStub(artifact: validBytes, catalog: fixture.catalog)
        ).install(fixture.catalog, publicUserID: "account-a", progress: nil)

        struct Receipt: Decodable {
            struct Verified: Decodable {
                let fileName: String
                let sha256: String
                let bytes: Int64
            }
            let verified: [Verified]?
        }
        let receiptData = try Data(contentsOf: installed.url.deletingLastPathComponent()
            .appendingPathComponent("current.json"))
        let receipt = try JSONDecoder().decode(Receipt.self, from: receiptData)
        XCTAssertEqual(receipt.verified?.map(\.fileName), [installed.url.lastPathComponent])
        XCTAssertEqual(receipt.verified?.first?.sha256, fixture.catalog.artifact.sha256)
        XCTAssertEqual(receipt.verified?.first?.bytes, fixture.catalog.artifact.bytes)

        // Move the modification time to a whole second, which survives a round
        // trip through `Date` exactly. The stamp no longer matches, so this open
        // runs the full check, finds the file intact and stamps it again.
        let modified = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: modified],
            ofItemAtPath: installed.url.path
        )
        let restampTransport = CatalogTransportStub(artifact: validBytes, catalog: fixture.catalog)
        let restamped = try await makeInstaller(restampTransport)
            .install(fixture.catalog, publicUserID: "account-a", progress: nil)
        XCTAssertTrue(restamped.isCurrentVersion)
        let restampRequests = await restampTransport.requests()
        XCTAssertTrue(restampRequests.isEmpty)

        // Flip one byte inside the large image's overflow pages, which only the
        // full hash reads, and put the modification time back.
        var bytes = try Data(contentsOf: installed.url)
        let run = Data(repeating: 0x5a, count: 2_048)
        let runRange = try XCTUnwrap(bytes.range(of: run))
        bytes[runRange.lowerBound + 1_024] ^= 0xff
        try bytes.write(to: installed.url)
        try FileManager.default.setAttributes(
            [.modificationDate: modified],
            ofItemAtPath: installed.url.path
        )

        let reopenTransport = CatalogTransportStub(artifact: validBytes, catalog: fixture.catalog)
        let reopened = try await makeInstaller(reopenTransport)
            .install(fixture.catalog, publicUserID: "account-a", progress: nil)
        XCTAssertTrue(reopened.isCurrentVersion)
        XCTAssertEqual(reopened.url, installed.url)
        let reopenRequests = await reopenTransport.requests()
        XCTAssertTrue(reopenRequests.isEmpty, "A stamped file must open without re-hashing")

        // A different modification time voids the stamp: the full check runs,
        // finds the flipped byte and repairs the file from the network.
        try FileManager.default.setAttributes(
            [.modificationDate: modified.addingTimeInterval(60)],
            ofItemAtPath: installed.url.path
        )
        let repairTransport = CatalogTransportStub(artifact: validBytes, catalog: fixture.catalog)
        let repaired = try await makeInstaller(repairTransport)
            .install(fixture.catalog, publicUserID: "account-a", progress: nil)
        XCTAssertTrue(repaired.isCurrentVersion)
        let repairRequests = await repairTransport.requests()
        XCTAssertFalse(repairRequests.isEmpty)
        XCTAssertEqual(try Data(contentsOf: repaired.url), validBytes)
    }

    func testOfflineDiscoveryStampsALegacyReceiptOnceWithoutPromotingIt() async throws {
        let root = try temporaryDirectory(named: "legacy-receipt")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-legacy-receipt-v1")
        let installer = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: fixture.databaseURL),
                catalog: fixture.catalog
            ),
            rootDirectory: root.appendingPathComponent("installed"),
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let installed = try await installer.install(
            fixture.catalog,
            publicUserID: "account-a",
            progress: nil
        )

        // Rewrite the receipt as a build without stamps would have left it.
        let receiptURL = installed.url.deletingLastPathComponent()
            .appendingPathComponent("current.json")
        var receipt = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: receiptURL)) as? [String: Any]
        )
        receipt.removeValue(forKey: "verified")
        try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)
        let modified = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: modified],
            ofItemAtPath: installed.url.path
        )

        let firstDiscovery = try await installer.installedCatalogs(publicUserID: "account-a")
        XCTAssertEqual(firstDiscovery.map(\.url), [installed.url])
        let stamped = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: receiptURL)) as? [String: Any]
        )
        XCTAssertEqual(stamped["fileName"] as? String, installed.url.lastPathComponent)
        XCTAssertNil(stamped["fallback"] as? [String: Any])
        let verified = try XCTUnwrap(stamped["verified"] as? [[String: Any]])
        XCTAssertEqual(verified.map { $0["fileName"] as? String }, [installed.url.lastPathComponent])

        // With the stamp saved, the next discovery skips the hash: a flipped
        // blob byte behind an unchanged modification time goes unnoticed.
        var bytes = try Data(contentsOf: installed.url)
        let runRange = try XCTUnwrap(bytes.range(of: Data(repeating: 0x5a, count: 2_048)))
        bytes[runRange.lowerBound + 1_024] ^= 0xff
        try bytes.write(to: installed.url)
        try FileManager.default.setAttributes(
            [.modificationDate: modified],
            ofItemAtPath: installed.url.path
        )
        let secondDiscovery = try await installer.installedCatalogs(publicUserID: "account-a")
        XCTAssertEqual(secondDiscovery.map(\.url), [installed.url])
    }

    func testColdLaunchOfflineDiscoversValidatedInstalledReceiptOnlyForBoundIdentity() async throws {
        let root = try temporaryDirectory(named: "offline-receipt")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try makeCatalogDatabase(in: root, versionID: "c108-offline-v1")
        let installer = CominaviCatalogInstaller(
            authorizer: CatalogAuthorizerStub(),
            transport: CatalogTransportStub(
                artifact: try Data(contentsOf: fixture.databaseURL),
                catalog: fixture.catalog
            ),
            rootDirectory: root.appendingPathComponent("installed"),
            chunkBytes: 64 * 1_024,
            retryDelay: .zero
        )
        let installed = try await installer.install(
            fixture.catalog,
            publicUserID: "bound-account",
            progress: nil
        )

        let offlineSource = CominaviCatalogSource(
            service: FailingCatalogServiceStub(),
            installer: installer,
            publicUserIDProvider: { "bound-account" }
        )
        let offlineEvents = try await offlineSource.installedEvents()
        XCTAssertEqual(offlineEvents, [CatalogEvent(id: 108, number: 108)])
        do {
            _ = try await offlineSource.availableEvents()
            XCTFail("A failed list request must reach the library, not pass as a short list")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        let offlineConfiguration = try await offlineSource.configuration(
            for: CatalogEvent(id: 108, number: 108)
        )
        XCTAssertEqual(offlineConfiguration.main.origin, .local(installed.url))

        let unboundSource = CominaviCatalogSource(
            service: FailingCatalogServiceStub(),
            installer: installer,
            publicUserIDProvider: { nil }
        )
        let unboundEvents = try await unboundSource.installedEvents()
        XCTAssertTrue(unboundEvents.isEmpty, "An unverified cached profile must not open the offline receipt")
    }

    private func fixtureData() throws -> Data {
        let bundle = Bundle(for: Self.self)
        let url = bundle.url(
            forResource: "sanitized-catalog-v1",
            withExtension: "json",
            subdirectory: "Fixtures"
        ) ?? bundle.url(forResource: "sanitized-catalog-v1", withExtension: "json")
        return try Data(contentsOf: XCTUnwrap(url))
    }

    private func temporaryDirectory(named name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cominavi-catalog-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeCatalogDatabase(
        in directory: URL,
        versionID: String
    ) throws -> (databaseURL: URL, catalog: CominaviCatalog) {
        let url = directory.appendingPathComponent("\(versionID).sqlite")
        let database = try DatabaseQueue(path: url.path)
        try database.write { db in
            try db.execute(sql: """
                PRAGMA journal_mode = DELETE;
                PRAGMA user_version = 1;
                CREATE TABLE catalog_metadata (
                  singleton INTEGER PRIMARY KEY, schema_version INTEGER NOT NULL,
                  version_id TEXT NOT NULL, comiket_no INTEGER NOT NULL
                );
                CREATE TABLE dates (day INTEGER PRIMARY KEY);
                CREATE TABLE maps (map_id INTEGER PRIMARY KEY);
                CREATE TABLE areas (area_id INTEGER PRIMARY KEY);
                CREATE TABLE blocks (block_id INTEGER PRIMARY KEY);
                CREATE TABLE floors (floor_id INTEGER PRIMARY KEY);
                CREATE TABLE mappings (day INTEGER, block_id INTEGER);
                CREATE TABLE genres (genre_id INTEGER PRIMARY KEY);
                CREATE TABLE layouts (
                  block_id INTEGER, space_no INTEGER, x INTEGER, y INTEGER
                );
                CREATE TABLE circles (
                  wc_id INTEGER PRIMARY KEY, day INTEGER, block_id INTEGER,
                  space_no INTEGER, space_no_sub INTEGER, genre_id INTEGER,
                  name TEXT, update_id INTEGER
                );
                CREATE TABLE circle_images (
                  wc_id INTEGER PRIMARY KEY, byte_count INTEGER, bytes BLOB
                );
                CREATE TABLE common_images (
                  name TEXT PRIMARY KEY, byte_count INTEGER, bytes BLOB
                );
                CREATE VIEW ComiketInfoWC AS
                  SELECT comiket_no AS comiketNo FROM catalog_metadata;
                CREATE VIEW ComiketDateWC AS SELECT 1 AS id;
                CREATE VIEW ComiketMapWC AS SELECT 1 AS id;
                CREATE VIEW ComiketAreaWC AS SELECT 1 AS id;
                CREATE VIEW ComiketBlockWC AS SELECT 1 AS id;
                CREATE VIEW ComiketFloorWC AS SELECT 1 AS id;
                CREATE VIEW ComiketMappingWC AS SELECT 1 AS id;
                CREATE VIEW ComiketGenreWC AS SELECT 1 AS id;
                CREATE VIEW ComiketLayoutWC AS
                  SELECT block_id AS blockId, space_no AS spaceNo,
                         x AS xpos2, y AS ypos2 FROM layouts;
                CREATE VIEW ComiketCircleWC AS
                  SELECT metadata.comiket_no AS comiketNo, circle.wc_id AS id,
                         circle.name AS circleName, circle.block_id AS blockId,
                         circle.space_no AS spaceNo, NULL AS circlems
                  FROM circles AS circle CROSS JOIN catalog_metadata AS metadata;
                CREATE VIEW ComiketCircleExtend AS
                  SELECT wc_id AS id, wc_id AS WCId, NULL AS CirclemsPortalURL FROM circles;
                CREATE VIEW ComiketCircleImage AS
                  SELECT wc_id AS id, wc_id AS WCId, byte_count AS size, bytes AS cutImage
                  FROM circle_images;
                CREATE VIEW ComiketCommonImage AS
                  SELECT name, byte_count AS size, bytes AS image FROM common_images;
                INSERT INTO catalog_metadata VALUES (1, 1, ?, 108);
                INSERT INTO layouts VALUES (1, 1, 100, 200);
                INSERT INTO circles VALUES (9001, 1, 1, 1, 0, 1, 'Fixture Circle', 9001);
                """, arguments: [versionID])
            let largeImage = Data(repeating: 0x5a, count: 180_000)
            try db.execute(
                sql: "INSERT INTO circle_images VALUES (9001, ?, ?)",
                arguments: [largeImage.count, largeImage]
            )
            try db.execute(
                sql: "INSERT INTO common_images VALUES ('0001', 1, ?)",
                arguments: [Data([0x00])]
            )
        }
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let catalog = CominaviCatalog(
            schemaVersion: 1,
            versionID: versionID,
            comiketNo: 108,
            name: "Comic Market 108",
            publishedAt: 103,
            sourceUpdatedAt: 90,
            sourceMainSHA256: String(repeating: "c", count: 64),
            artifact: .init(
                url: CominaviCatalog.artifactPath(comiketNo: 108, versionID: versionID),
                sha256: digest,
                bytes: Int64(data.count),
                contentType: CominaviCatalog.contentType
            ),
            counts: .init(circles: 1, layouts: 1, images: 2),
            capabilities: .init(
                stableCircleIdentity: "comiketNo+wcID",
                circleImages: true,
                commonImages: true
            )
        )
        return (url, catalog)
    }

    private func replacingDigest(
        in catalog: CominaviCatalog,
        with digest: String
    ) -> CominaviCatalog {
        CominaviCatalog(
            schemaVersion: catalog.schemaVersion,
            versionID: catalog.versionID,
            comiketNo: catalog.comiketNo,
            name: catalog.name,
            publishedAt: catalog.publishedAt,
            sourceUpdatedAt: catalog.sourceUpdatedAt,
            sourceMainSHA256: catalog.sourceMainSHA256,
            artifact: .init(
                url: catalog.artifact.url,
                sha256: digest,
                bytes: catalog.artifact.bytes,
                contentType: catalog.artifact.contentType
            ),
            counts: catalog.counts,
            capabilities: catalog.capabilities
        )
    }

    private func replacingSourceMainDigest(
        in catalog: CominaviCatalog,
        with digest: String
    ) -> CominaviCatalog {
        CominaviCatalog(
            schemaVersion: catalog.schemaVersion,
            versionID: catalog.versionID,
            comiketNo: catalog.comiketNo,
            name: catalog.name,
            publishedAt: catalog.publishedAt,
            sourceUpdatedAt: catalog.sourceUpdatedAt,
            sourceMainSHA256: digest,
            artifact: catalog.artifact,
            counts: catalog.counts,
            capabilities: catalog.capabilities
        )
    }
}

private actor CatalogAuthorizerStub: CominaviCatalogRequestAuthorizing {
    private var tokenGeneration = 1
    private var invalidated: [String] = []

    func authorizedCatalogRequest(
        method: String,
        path: String,
        headers: [String: String],
        invalidatedAccessToken: String?
    ) async throws -> CominaviCatalogAuthorizedRequest {
        if let invalidatedAccessToken {
            invalidated.append(invalidatedAccessToken)
            tokenGeneration += 1
        }
        var request = URLRequest(url: URL(string: "https://cominavi.net\(path)")!)
        request.httpMethod = method
        let token = "catalog-token-\(tokenGeneration)"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return CominaviCatalogAuthorizedRequest(request: request, accessToken: token)
    }

    func invalidatedTokens() -> [String] { invalidated }
}

private actor CatalogTransportStub: CominaviCatalogDownloadTransporting {
    enum Step: Sendable {
        case automatic
        case status(Int)
        case cancel
    }

    private let artifact: Data
    private let catalog: CominaviCatalog
    private let omitsContentLength: Bool
    private let omitsAcceptRanges: Bool
    private var steps: [Step]
    private var recordedRequests: [URLRequest] = []
    private(set) var retryCounts: [Int] = []
    private var headRequests = 0

    init(
        artifact: Data,
        catalog: CominaviCatalog,
        steps: [Step] = [],
        omitsContentLength: Bool = false,
        omitsAcceptRanges: Bool = false
    ) {
        self.artifact = artifact
        self.catalog = catalog
        self.steps = steps
        self.omitsContentLength = omitsContentLength
        self.omitsAcceptRanges = omitsAcceptRanges
    }

    func download(for request: URLRequest, retryCount: Int) async throws -> (URL, HTTPURLResponse) {
        retryCounts.append(retryCount)
        recordedRequests.append(request)
        let step = steps.isEmpty ? .automatic : steps.removeFirst()
        if case .cancel = step { throw CancellationError() }
        let status: Int = switch step {
        case .automatic: 206
        case .status(let status): status
        case .cancel: 0
        }

        let range = requestedRange(request) ?? (0, artifact.count - 1)
        let bytes: Data
        switch status {
        case 200:
            bytes = artifact
        case 206:
            bytes = artifact.subdata(in: range.0 ..< min(range.1 + 1, artifact.count))
        default:
            bytes = Data()
        }
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("catalog-transport-\(UUID().uuidString)")
        try bytes.write(to: temporaryURL, options: .atomic)
        return (temporaryURL, response(status: status, range: range, bodyBytes: bytes.count))
    }

    func response(for request: URLRequest, retryCount: Int) async throws -> HTTPURLResponse {
        retryCounts.append(retryCount)
        recordedRequests.append(request)
        headRequests += 1
        let step = steps.isEmpty ? .automatic : steps.removeFirst()
        if case .cancel = step { throw CancellationError() }
        let status: Int = switch step {
        case .automatic: 200
        case .status(let status): status
        case .cancel: 0
        }
        return response(status: status, range: nil, bodyBytes: artifact.count)
    }

    func requests() -> [URLRequest] { recordedRequests }
    func headRequestCount() -> Int { headRequests }

    private func requestedRange(_ request: URLRequest) -> (Int, Int)? {
        guard let value = request.value(forHTTPHeaderField: "Range"),
              value.hasPrefix("bytes=")
        else { return nil }
        let bounds = value.dropFirst("bytes=".count).split(separator: "-")
        guard bounds.count == 2,
              let start = Int(bounds[0]),
              let end = Int(bounds[1])
        else { return nil }
        return (start, end)
    }

    private func response(
        status: Int,
        range: (Int, Int)?,
        bodyBytes: Int
    ) -> HTTPURLResponse {
        var headers: [String: String] = [
            "Content-Type": catalog.artifact.contentType,
            "Digest": digestHeader(catalog.artifact.sha256),
            "ETag": catalog.expectedETag,
            "X-Content-Type-Options": "nosniff",
        ]
        if !omitsContentLength {
            headers["Content-Length"] = String(bodyBytes)
        }
        if !omitsAcceptRanges {
            headers["Accept-Ranges"] = "bytes"
        }
        if status == 206, let range {
            headers["Content-Range"] = "bytes \(range.0)-\(min(range.1, artifact.count - 1))/\(artifact.count)"
        } else if status == 416 {
            headers["Content-Range"] = "bytes */\(artifact.count)"
        }
        return HTTPURLResponse(
            url: URL(string: "https://cominavi.net\(catalog.artifact.url)")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    private func digestHeader(_ hex: String) -> String {
        var bytes = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return "sha-256=:\(bytes.base64EncodedString()):"
    }
}

private struct CatalogServiceStub: CominaviCatalogServicing {
    let catalogValue: CominaviCatalog

    init(catalog: CominaviCatalog) {
        catalogValue = catalog
    }

    func catalogs() async throws -> [CominaviCatalog] { [catalogValue] }
    func catalog(comiketNo: Int) async throws -> CominaviCatalog { catalogValue }
}

private struct FailingCatalogServiceStub: CominaviCatalogServicing {
    func catalogs() async throws -> [CominaviCatalog] {
        throw URLError(.notConnectedToInternet)
    }

    func catalog(comiketNo: Int) async throws -> CominaviCatalog {
        throw URLError(.notConnectedToInternet)
    }
}

private struct RefreshingCatalogServiceStub: CominaviCatalogServicing {
    let cachedCatalog: CominaviCatalog
    let refreshedCatalog: CominaviCatalog

    func catalogs() async throws -> [CominaviCatalog] {
        [cachedCatalog]
    }

    func catalog(comiketNo: Int) async throws -> CominaviCatalog {
        refreshedCatalog
    }
}

private actor CatalogInstallRecorderStub: CominaviCatalogInstalling {
    let installed: CominaviInstalledCatalog
    private(set) var standardCatalogs: [CominaviCatalog] = []
    private(set) var redownloadedCatalogs: [CominaviCatalog] = []

    init(installed: CominaviInstalledCatalog) {
        self.installed = installed
    }

    func install(
        _ catalog: CominaviCatalog,
        publicUserID: String,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CominaviInstalledCatalog {
        standardCatalogs.append(catalog)
        return installed
    }

    func redownload(
        _ catalog: CominaviCatalog,
        publicUserID: String,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CominaviInstalledCatalog {
        redownloadedCatalogs.append(catalog)
        return installed
    }
}

private struct InstalledCatalogStub: CominaviCatalogInstalling {
    let installed: CominaviInstalledCatalog

    func install(
        _ catalog: CominaviCatalog,
        publicUserID: String,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CominaviInstalledCatalog {
        installed
    }
}
