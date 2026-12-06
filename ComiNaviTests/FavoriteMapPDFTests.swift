import CoreGraphics
import UIKit
import XCTest
@testable import ComiNavi

@MainActor
final class FavoriteMapPDFTests: XCTestCase {
    func testColorLabelsPersistOnlyTrimmedFavoriteColors() throws {
        let suiteName = "FavoriteMapPDFTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FavoriteColorLabelStore(defaults: defaults)
        store.replace(with: [
            .orange: "  Must visit  ",
            .blue: "   ",
            .memoOnly: "Ignored",
        ])

        XCTAssertEqual(store.customLabels, [.orange: "Must visit"])
        XCTAssertEqual(store.label(for: .orange), "Must visit")

        let restored = FavoriteColorLabelStore(defaults: defaults)
        XCTAssertEqual(restored.customLabels, [.orange: "Must visit"])
    }

    func testRendererCreatesLandscapeMapAndPaginatedColorList() throws {
        let document = fixtureDocument(circleCount: 48)
        let pages = FavoriteMapPDFRenderer.pages(for: document)

        XCTAssertGreaterThan(pages.count, 2)
        guard case .map = pages[0] else {
            return XCTFail("The first page must be the hall map")
        }
        guard case .list = pages[1] else {
            return XCTFail("A keyed circle list must follow the map")
        }

        let data = FavoriteMapPDFRenderer.render(document)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.numberOfPages, pages.count)

        let firstPage = try XCTUnwrap(pdf.page(at: 1))
        let mediaBox = firstPage.getBoxRect(.mediaBox)
        XCTAssertEqual(mediaBox.width, FavoriteMapPDFRenderer.pageSize.width, accuracy: 0.5)
        XCTAssertEqual(mediaBox.height, FavoriteMapPDFRenderer.pageSize.height, accuracy: 0.5)
        XCTAssertGreaterThan(mediaBox.width, mediaBox.height)

        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "cominavi-favorite-map-qa.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)

        let previewURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cominavi-favorite-map-qa.pdf")
        try data.write(to: previewURL, options: .atomic)
        print("FAVORITE_MAP_PDF_QA=\(previewURL.path)")
    }

    func testMemoOnlyAndPendingDeletionNeverEnterExport() async throws {
        let store = InMemoryUserPlanStore()
        try await store.upsert([
            bookmark(id: 1, color: .orange, syncState: .synced),
            bookmark(id: 2, color: .memoOnly, syncState: .synced),
            bookmark(id: 3, color: .green, syncState: .pendingDelete),
        ])

        let favorites = try await store.allBookmarks(eventNumber: 108).filter(\.isFavorite)

        XCTAssertEqual(favorites.map(\.publicCircleID), [1])
    }

    /// The Printable Map keeps the official raster with the vector map on
    /// (cominavi/cominavi#70 decision 13, #84): the same favourites give the
    /// same document and the same map page with `VectorBaseMapSwitch` off and
    /// on, while the interactive map drops the raster.
    func testPrintableMapDoesNotDependOnTheVectorMapSwitch() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: VectorBaseMapSwitch.defaultsKey)
        defer {
            if let saved {
                defaults.set(saved, forKey: VectorBaseMapSwitch.defaultsKey)
            } else {
                defaults.removeObject(forKey: VectorBaseMapSwitch.defaultsKey)
            }
        }

        let mainURL = try XCTUnwrap(CatalogResourceLocator.url(named: "demo-c104-main.sqlite"))
        let configuration = try await DemoCatalogSource(
            resourceDirectory: mainURL.deletingLastPathComponent()
        ).configuration(for: DemoCatalogSource.c104)
        let dataSource = CirclemsDataSource(configuration: configuration)
        for _ in 0..<300 where dataSource.readiness != .ready {
            if case .error(let message) = dataSource.readiness {
                return XCTFail("C104 demo catalog failed to open: \(message)")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(dataSource.readiness, .ready)

        // A favourite on the first table with a circle of day 1's first hall.
        let day = try XCTUnwrap(dataSource.comiket.days.first)
        let hall = try XCTUnwrap(day.halls.first)
        let scene = try await dataSource.mapCatalog.scene(day: day.dayIndex, mapID: hall.externalMapId)
        var favorite: (table: CatalogMapTable, circle: CatalogMapCircle)?
        for table in scene.tables {
            let circles = try await dataSource.mapCatalog.circles(day: day.dayIndex, tableID: table.id)
            if let circle = circles.first(where: { $0.publicCircleID != nil }) {
                favorite = (table, circle)
                break
            }
        }
        let (table, circle) = try XCTUnwrap(favorite)
        let publicCircleID = try XCTUnwrap(circle.publicCircleID)
        try await dataSource.userPlanStore.upsert([
            MapBookmark(
                eventNumber: dataSource.comiket.number,
                publicCircleID: publicCircleID,
                catalogCircleID: circle.id,
                updateID: circle.updateID ?? publicCircleID,
                day: day.dayIndex,
                mapID: hall.externalMapId,
                tableID: table.id,
                subspace: circle.subspace,
                color: .orange,
                memo: "",
                modifiedAt: .now,
                syncState: .synced
            )
        ])

        defaults.set(false, forKey: VectorBaseMapSwitch.defaultsKey)
        XCTAssertFalse(VectorBaseMapSwitch.isEnabled)
        let rasterDocument = try await FavoriteMapPDFLoader.load(from: dataSource, colorLabels: [:])
        let rasterPage = try Self.firstPageBitmap(FavoriteMapPDFRenderer.render(rasterDocument))

        defaults.set(true, forKey: VectorBaseMapSwitch.defaultsKey)
        XCTAssertTrue(VectorBaseMapSwitch.isEnabled)
        // The switch is on: the interactive map's scene has no raster.
        let interactive = try await dataSource.mapCatalog.mapScene(
            day: day.dayIndex,
            mapID: hall.externalMapId,
            comiketNo: dataSource.comiket.number
        )
        XCTAssertNil(interactive.artwork)
        let vectorDocument = try await FavoriteMapPDFLoader.load(from: dataSource, colorLabels: [:])
        let vectorPage = try Self.firstPageBitmap(FavoriteMapPDFRenderer.render(vectorDocument))

        XCTAssertEqual(rasterDocument.circleCount, 1)
        XCTAssertEqual(vectorDocument.circleCount, 1)
        // What the map page draws: the scene's frame and its raster.
        let drawn = { (document: FavoriteMapPDFDocument) in
            document.halls.map { [$0.scene.id.mapID.description, "\($0.scene.size)", $0.scene.artwork?.name ?? "none"] }
        }
        XCTAssertEqual(drawn(vectorDocument), drawn(rasterDocument))
        XCTAssertEqual(vectorDocument.halls.first?.scene.artwork != nil, scene.artwork != nil)
        XCTAssertNotNil(scene.artwork, "The C104 demo catalog draws its hall from the official raster")
        XCTAssertEqual(vectorPage, rasterPage, "The map page changed with the vector map on")
    }

    /// The first page of a PDF as RGBA bytes at 1 pixel per point.
    private static func firstPageBitmap(_ data: Data) throws -> Data {
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let page = try XCTUnwrap(CGPDFDocument(provider)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width.rounded()), height = Int(box.height.rounded())
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.drawPDFPage(page)
        let bytes = try XCTUnwrap(context.data)
        return Data(bytes: bytes, count: width * height * 4)
    }

    private func fixtureDocument(circleCount: Int) -> FavoriteMapPDFDocument {
        let tableSize = CGSize(width: 34, height: 28)
        let columns = 12
        let tables = (0 ..< circleCount).map { index in
            CatalogMapTable(
                id: .init(blockID: index / 12 + 1, spaceNumber: index % 12 + 1),
                blockName: String(UnicodeScalar(65 + index / 12)!),
                origin: CGPoint(
                    x: 40 + (index % columns) * 48,
                    y: 55 + (index / columns) * 72
                ),
                orientation: index.isMultiple(of: 2) ? .aLeft : .aTop
            )
        }
        let scene = CatalogMapScene(
            id: .init(day: 1, mapID: 1),
            name: "East Hall",
            size: CGSize(width: 660, height: 400),
            tableSize: tableSize,
            tables: tables
        )
        let colors: [BookmarkColor] = [.orange, .green, .blue]
        let labels: [BookmarkColor: String] = [
            .orange: "Must visit",
            .green: "Friends",
            .blue: "If time allows",
        ]
        let circles = tables.enumerated().map { index, table in
            let color = colors[index % colors.count]
            return FavoriteMapPDFCircle(
                id: index + 1,
                number: index + 1,
                color: color,
                colorLabel: labels[color]!,
                day: 1,
                mapID: 1,
                tableID: table.id,
                subspace: index % 2,
                hallName: "東1",
                blockName: table.blockName,
                spaceNumber: table.id.spaceNumber,
                isCombinedAB: index == 0,
                circleName: "Circle \(index + 1)",
                penName: "Creator \(index + 1)",
                memo: index.isMultiple(of: 4) ? "Bring the new release and say hello." : nil
            )
        }
        return FavoriteMapPDFDocument(
            eventNumber: 108,
            eventTitle: "Comic Market 108",
            halls: [FavoriteMapPDFHall(name: "East Hall", scene: scene, circles: circles)]
        )
    }

    func testLocationLabelIncludesHallAndCombinedABMarker() {
        let circle = fixtureDocument(circleCount: 1).halls[0].circles[0]

        XCTAssertEqual(circle.locationLabel, "東1ホール A01a+b")
        XCTAssertEqual(circle.dayAndSpace, "Day 1 · 東1ホール A01a+b")
    }

    private func bookmark(
        id: Int,
        color: BookmarkColor,
        syncState: BookmarkSyncState
    ) -> MapBookmark {
        MapBookmark(
            eventNumber: 108,
            publicCircleID: id,
            catalogCircleID: id,
            updateID: id,
            day: 1,
            mapID: 1,
            tableID: .init(blockID: 1, spaceNumber: id),
            subspace: 0,
            color: color,
            memo: "",
            modifiedAt: .now,
            syncState: syncState
        )
    }
}
