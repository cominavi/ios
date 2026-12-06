import GRDB
import MapLibre
import SpriteKit
import XCTest

@testable import ComiNavi

/// Tables on the vector map (cominavi/cominavi#80): placement through the
/// registration, the same table under a tap as on the raster map, and the
/// block letters and hall codes that never overlap a table.
final class VenueTablePlacementTests: XCTestCase {
    // MARK: Registration

    func testC108RegistrationLoadsEveryHallAndRegion() throws {
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        XCTAssertEqual(registration.comiketNo, 108)
        XCTAssertEqual(registration.halls.map(\.areaID).sorted(), [2, 3, 4, 6, 8, 9, 12, 13])
        XCTAssertEqual(registration.hall(areaID: 6)?.baseMapHallID, "hall.e7")
        XCTAssertEqual(registration.halls.map(\.regions.count).reduce(0, +), 3)
        XCTAssertNil(TableRegistration.bundled(comiketNo: 1))
    }

    func testMalformedRegistrationIsRejected() {
        XCTAssertThrowsError(try TableRegistration.load(from: Data(#"{"schema": "other"}"#.utf8)))
        let badTransform = #"""
            {"schema": "cominavi.registration", "schemaVersion": 1, "comiketNo": 109, "catalogSha256": "",
             "halls": [{"area": "x", "areaId": 1, "mapId": 1, "hall": "hall.e1", "transform": [1, 2, 3]}]}
            """#
        XCTAssertThrowsError(try TableRegistration.load(from: Data(badTransform.utf8)))
    }

    /// The same numbers as `table_transform` and `apply_transform` in
    /// `Tools/MapPreview/mapdata.py` on the C108 catalog.
    func testTablesArePlacedAsThePreviewToolPlacesThem() throws {
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        for sample in Self.c108 {
            let table = sample.table
            let transform = try XCTUnwrap(registration.transform(for: table, mapID: sample.mapID))
            let center = transform.apply(x: Double(table.origin.x) + 20, y: Double(table.origin.y) + 20)
            XCTAssertEqual(center.longitude, sample.longitude, accuracy: 1e-11, "\(sample.block)\(sample.space)")
            XCTAssertEqual(center.latitude, sample.latitude, accuracy: 1e-11, "\(sample.block)\(sample.space)")
        }
    }

    func testARegionHoldsOnlyItsBlocksAndSpaces() throws {
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let east7 = try XCTUnwrap(registration.hall(areaID: 6))
        let region = try XCTUnwrap(east7.regions.first)
        let block = try XCTUnwrap(region.blocks.first)
        let spaces = try XCTUnwrap(region.spaces)
        XCTAssertEqual(east7.transform(blockName: block, spaceNumber: spaces.lowerBound), region.transform)
        XCTAssertEqual(east7.transform(blockName: block, spaceNumber: spaces.upperBound), region.transform)
        XCTAssertEqual(east7.transform(blockName: block, spaceNumber: spaces.upperBound + 1), east7.transform)
        XCTAssertEqual(east7.transform(blockName: "Z", spaceNumber: spaces.lowerBound), east7.transform)
    }

    func testCampusTransformIsTheRegistrationProjected() throws {
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        for hall in registration.halls {
            for point in [CGPoint(x: 0, y: 0), CGPoint(x: 1_234, y: 567), CGPoint(x: 4_000, y: 2_000)] {
                let placed = hall.transform.apply(x: Double(point.x), y: Double(point.y))
                let expected = BigSightCampusLayout.project(
                    GeographicCoordinate(latitude: placed.latitude, longitude: placed.longitude)
                )
                let actual = point.applying(hall.transform.campusTransform)
                XCTAssertEqual(actual.x, expected.x, accuracy: 0.001)
                XCTAssertEqual(actual.y, expected.y, accuracy: 0.001)
            }
        }
    }

    // MARK: Venues

    func testVectorPlacementNeedsARegistrationAndNoCalibration() throws {
        let (halls, scenes) = Self.c108Scenes()
        XCTAssertNil(
            BigSightCampusLayout.make(eventNumber: 108, day: 1, halls: halls, scenes: scenes, placement: .registration(nil))
        )
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let campus = try XCTUnwrap(
            BigSightCampusLayout.make(
                eventNumber: 108, day: 1, halls: halls, scenes: scenes, placement: .registration(registration)
            )
        )
        XCTAssertEqual(campus.venues.count, 4)
        for venue in campus.venues {
            let registered = try XCTUnwrap(venue.registeredTables)
            XCTAssertEqual(registered.groupByTable.count, venue.scene.tables.count, venue.scene.name)
            // The venue is placed by its main hall's registration.
            XCTAssertTrue(registered.transforms.contains(venue.transform), venue.scene.name)
        }
    }

    func testSceneWithoutArtworkDropsTheRaster() async throws {
        let scene = try await FixtureMapCatalog().sceneWithoutArtwork(day: 1, mapID: 1)
        XCTAssertNil(scene.artwork)
        XCTAssertFalse(scene.tables.isEmpty)
    }

    // MARK: Taps

    /// For a sample in every C108 hall, a tap on the table where each map
    /// draws it selects that table: the raster map at the hand calibration,
    /// the vector map at the registration.
    @MainActor
    func testATapSelectsTheSameTableAsBeforeInEveryC108Hall() async throws {
        let (halls, scenes) = Self.c108Scenes()
        let raster = try XCTUnwrap(
            BigSightCampusLayout.make(eventNumber: 108, day: 1, halls: halls, scenes: scenes)
        )
        let vector = try XCTUnwrap(
            BigSightCampusLayout.make(
                eventNumber: 108, day: 1, halls: halls, scenes: scenes,
                placement: .registration(TableRegistration.bundled(comiketNo: 108))
            )
        )
        let samples = Self.c108.filter(\.isSample)
        XCTAssertEqual(Set(samples.map(\.hallID)), [2, 3, 4, 6, 8, 9, 12, 13])
        for sample in samples {
            let rasterVenue = try XCTUnwrap(raster.venues.first { $0.id == sample.mapID })
            let rasterPoint = CGPoint(x: sample.x + 20, y: sample.y + 20).applying(rasterVenue.transform)
            let before = try await tappedTable(in: raster, atCampus: rasterPoint)

            let vectorPoint = BigSightCampusLayout.project(
                GeographicCoordinate(latitude: sample.latitude, longitude: sample.longitude)
            )
            let after = try await tappedTable(in: vector, atCampus: vectorPoint)

            XCTAssertEqual(before, sample.table.id, "raster \(sample.block)\(sample.space)")
            XCTAssertEqual(after, before, "vector \(sample.block)\(sample.space)")
        }
    }

    /// The same on the full C104 demo catalog, every hall, when the app has
    /// its registration.
    @MainActor
    func testATapSelectsTheSameTableAsBeforeInEveryC104Hall() async throws {
        let (raster, vector) = try await Self.c104Campuses()
        try await checkTaps(raster: raster, vector: vector)
    }

    /// The same on the whole C108 catalog, when the collector's seed is
    /// beside the checkout.
    @MainActor
    func testATapSelectsTheSameTableAsBeforeInTheWholeC108Catalog() async throws {
        let (raster, vector) = try await Self.c108Campuses()
        try await checkTaps(raster: raster, vector: vector)
    }

    @MainActor
    private func checkTaps(raster: BigSightCampusScene, vector: BigSightCampusScene) async throws {
        var checked = 0
        for rasterVenue in raster.venues {
            let vectorVenue = try XCTUnwrap(vector.venues.first { $0.id == rasterVenue.id })
            let scene = rasterVenue.scene
            for table in stride(from: 0, to: scene.tables.count, by: 37).map({ scene.tables[$0] }) {
                let center = CGPoint(x: table.origin.x + scene.tableSize.width / 2, y: table.origin.y + scene.tableSize.height / 2)
                let before = try await tappedTable(in: raster, atCampus: center.applying(rasterVenue.transform))
                let vectorTransform = try XCTUnwrap(vectorVenue.transform(for: table.id))
                let after = try await tappedTable(in: vector, atCampus: center.applying(vectorTransform))
                XCTAssertEqual(before, table.id)
                XCTAssertEqual(after, before, "\(table.blockName)\(table.id.spaceNumber)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 100)
    }

    @MainActor
    private func tappedTable(in campus: BigSightCampusScene, atCampus point: CGPoint) async throws -> CatalogMapTable.ID? {
        let renderer = UnifiedBigSightScene(campus: campus)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        view.presentScene(renderer)
        let viewPoint = renderer.viewPoint(forCampus: point, in: view)
        guard case .table(let table, _) = renderer.hit(at: viewPoint, in: view, prefersTable: true) else { return nil }
        return table.id
    }

    /// A GPS fix on a table of a block region resolves to that table, with
    /// its point in the region's frame, so the pin lands where the reading
    /// was (cominavi/ios#119 review).
    func testAGPSFixInARegionKeepsItsTablesFrame() throws {
        let (halls, scenes) = Self.c108Scenes()
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let vector = try XCTUnwrap(
            BigSightCampusLayout.make(
                eventNumber: 108, day: 1, halls: halls, scenes: scenes, placement: .registration(registration)
            )
        )
        let regional = Self.c108.filter { sample in
            guard sample.isSample, let hall = registration.hall(areaID: sample.hallID) else { return false }
            return hall.transform(blockName: sample.block, spaceNumber: sample.space) != hall.transform
        }
        XCTAssertGreaterThanOrEqual(regional.count, 3)
        for sample in regional {
            let venue = try XCTUnwrap(vector.venues.first { $0.id == sample.mapID })
            let reading = WhereAmILocationReading(
                coordinate: GeographicCoordinate(latitude: sample.latitude, longitude: sample.longitude),
                horizontalAccuracy: 5,
                timestamp: .now
            )
            let user = try XCTUnwrap(
                WhereAmIResolver.gpsLocatedUser(
                    from: reading,
                    headingDegrees: nil,
                    venues: [WhereAmIVenueOption(displayName: venue.scene.name, placement: venue)]
                )
            )
            XCTAssertEqual(user.tableID, sample.table.id, "\(sample.block)\(sample.space)")
            let pin = user.point.applying(try XCTUnwrap(venue.transform(for: user.tableID)))
            let fix = BigSightCampusLayout.project(reading.coordinate)
            XCTAssertLessThan(hypot(pin.x - fix.x, pin.y - fix.y), 0.01, "\(sample.block)\(sample.space)")
        }
    }

    /// The map-unit rectangle of a close viewport on a region's table holds
    /// that table's origin, so its circle artwork is fetched.
    func testAViewportOnARegionTableCoversItsOrigin() throws {
        let (halls, scenes) = Self.c108Scenes()
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let vector = try XCTUnwrap(
            BigSightCampusLayout.make(
                eventNumber: 108, day: 1, halls: halls, scenes: scenes, placement: .registration(registration)
            )
        )
        let east7 = try XCTUnwrap(vector.venues.first { $0.id == 2 })
        let sample = try XCTUnwrap(Self.c108.first { $0.hallID == 6 && $0.block == "\u{FF21}" && $0.space == 9 })
        let center = BigSightCampusLayout.project(GeographicCoordinate(latitude: sample.latitude, longitude: sample.longitude))
        // 375 x 667 points at 0.019 m per point.
        let half = CGSize(width: 375 * 0.019 / 2, height: 667 * 0.019 / 2)
        let corners = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)].map {
            CGPoint(x: center.x + $0.0 * half.width, y: center.y + $0.1 * half.height)
        }
        let rect = east7.localBounds(ofCampus: corners)
        XCTAssertTrue(rect.contains(CGPoint(x: sample.x, y: sample.y)))
    }

    // MARK: Labels

    func testBlockNamesDrawFullWidthLatinAsASCII() {
        XCTAssertEqual(VenueTableFeatures.displayName(forBlock: "\u{FF21}"), "A")
        XCTAssertEqual(VenueTableFeatures.displayName(forBlock: "\u{FF41}"), "a")
        XCTAssertEqual(VenueTableFeatures.displayName(forBlock: "\u{3042}"), "\u{3042}")
        XCTAssertEqual(VenueTableFeatures.displayName(forBlock: "\u{30A2}"), "\u{30A2}")
    }

    /// The style sizes a label like the map: `VenueLabelSize` and
    /// `geo_text_size` in `make_styles.py` agree.
    func testLabelSizeInTheStyleMatchesTheRuntime() throws {
        let style = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
        let block = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-block-label" })
        let size = try XCTUnwrap((block["layout"] as? [String: Any])?["text-size"] as? [Any])
        let stop = try XCTUnwrap(size[6] as? [Any])
        XCTAssertEqual(size[5] as? Double, 19.5)
        let factor = try XCTUnwrap(stop[2] as? Double)
        XCTAssertEqual(factor, VenueLabelSize.points(em: 1, zoom: 19.5), accuracy: 0.001)
        XCTAssertEqual(VenueLabelSize.points(em: 1, zoom: 21), VenueLabelSize.points(em: 1, zoom: 19.5))
        XCTAssertEqual(VenueLabelSize.points(em: 1, zoom: 17) * 2, VenueLabelSize.points(em: 1, zoom: 18), accuracy: 1e-9)
    }

    func testALetterSitsBesideItsRunAndOffEveryTable() throws {
        let registration = try TableRegistration.load(from: Data(#"""
            {"schema": "cominavi.registration", "schemaVersion": 1, "comiketNo": 999, "catalogSha256": "",
             "halls": [{"area": "A", "areaId": 1, "mapId": 1, "hall": "hall.test",
                        "transform": [0.00001, 0, 139.796, 0, -0.00001, 35.6304]}]}
            """#.utf8))
        // Two runs of block 1 and one of block 2, 40-unit tables.
        var tables: [CatalogMapTable] = []
        for space in 0..<10 {
            tables.append(table(block: 1, name: "\u{FF21}", space: space + 1, x: 400, y: 400 + space * 40))
            tables.append(table(block: 2, name: "\u{3044}", space: space + 1, x: 600, y: 400 + space * 40))
        }
        let scene = CatalogMapScene(
            id: .init(day: 1, mapID: 1), name: "Test", size: CGSize(width: 1_200, height: 1_200),
            tableSize: CGSize(width: 40, height: 40), tables: tables
        )
        let registered = RegisteredVenueTables(scene: scene, registration: registration)
        let venue = BigSightVenuePlacement(
            kind: .west, scene: scene, transform: try XCTUnwrap(registered.mainTransform), registeredTables: registered
        )
        let corners = [(0.0, 0.0), (1_200.0, 0.0), (1_200.0, 1_200.0), (0.0, 1_200.0), (0.0, 0.0)].map { x, y -> [Double] in
            let placed = registration.halls[0].transform.apply(x: x, y: y)
            return [placed.longitude, placed.latitude]
        }
        let baseMap: [String: Any] = [
            "type": "FeatureCollection",
            "features": [
                ["type": "Feature", "geometry": ["type": "Polygon", "coordinates": [corners]],
                 "properties": ["id": "hall.test", "class": "hall", "hall": "W9", "levels": [1],
                                "name": ["ja": "x", "en": "Test Hall"]]],
            ],
        ]
        let output = VenueTableFeatures.make(venues: [venue], baseMap: baseMap, language: "en")
        let tableFeatures = try XCTUnwrap(output.tables["features"] as? [[String: Any]])
        XCTAssertEqual(tableFeatures.count, 40)  // a polygon and a divider per table
        let labels = try labelPlacements(output)
        XCTAssertEqual(Set(labels.filter { $0.kind == "block" }.map(\.text)), ["A", "\u{3044}"])
        XCTAssertEqual(labels.filter { $0.kind == "hallCode" }.map(\.text), ["W9"])
        let index = VenueTableIndex(venue: venue)
        for label in labels {
            let clearance = VenueTableFeatures.clearance(em: label.em, characters: label.text.count)
            XCTAssertGreaterThanOrEqual(index.distance(from: label.center, within: 20), clearance - 0.001, label.text)
        }
        // The letter of a vertical run sits beyond one of its ends.
        let letter = try XCTUnwrap(labels.first { $0.text == "A" })
        let ends = [CGPoint(x: 420, y: 400), CGPoint(x: 420, y: 800)].map { $0.applying(registered.transforms[0]) }
        XCTAssertLessThan(ends.map { hypot($0.x - letter.center.x, $0.y - letter.center.y) }.min()!, 4)
    }

    /// On the C104 demo catalog: no letter or hall code overlaps a table,
    /// and nearly every block is named.
    func testC104LabelsNeverOverlapTables() async throws {
        let (_, vector) = try await Self.c104Campuses()
        try checkLabels(vector)
    }

    func testC108LabelsNeverOverlapTables() async throws {
        let (_, vector) = try await Self.c108Campuses()
        try checkLabels(vector)
    }

    private func checkLabels(_ vector: BigSightCampusScene) throws {
        let output = VenueTableFeatures.make(venues: vector.venues, baseMap: try VenueBaseMap.load(), language: "en")
        let labels = try labelPlacements(output)
        let indexes = vector.venues.map(VenueTableIndex.init(venue:))
        for label in labels where label.kind != "hallName" {
            let clearance = VenueTableFeatures.clearance(em: label.em, characters: label.text.count)
            let nearest = indexes.map { $0.distance(from: label.center, within: 20) }.min() ?? 20
            XCTAssertGreaterThanOrEqual(nearest, clearance - 0.001, "\(label.text) at \(label.center)")
            XCTAssertGreaterThanOrEqual(label.em, VenueTableFeatures.blockMinimumEm)
        }
        for venue in vector.venues {
            let names = Set(venue.scene.tables.map { VenueTableFeatures.displayName(forBlock: $0.blockName) })
            let labelled = names.intersection(labels.map(\.text))
            XCTAssertGreaterThanOrEqual(Double(labelled.count), Double(names.count) * 0.9, venue.scene.name)
        }
    }

    // MARK: Glyphs

    func testVenueGlyphRangesAreBundled() throws {
        let glyphs = BundledMapGlyphs.shared
        for font in ["Americana-Regular", "Americana-Bold"] {
            for range in ["0-255", "8192-8447", "65280-65535"] {
                let url = try XCTUnwrap(URL(string: "https://font.americanamap.org/\(font)/\(range).pbf"))
                let file = try XCTUnwrap(glyphs.bundledURL(forGlyphURL: url), "\(font) \(range)")
                XCTAssertGreaterThan(try Data(contentsOf: file).count, 1_000)
            }
        }
        XCTAssertNil(glyphs.bundledURL(forGlyphURL: URL(string: "https://font.americanamap.org/Americana-Bold/1024-1279.pbf")!))
        XCTAssertNil(glyphs.bundledURL(forGlyphURL: URL(string: "https://example.com/Americana-Bold/0-255.pbf")!))
        XCTAssertEqual(
            glyphs.offlineStorage(MLNOfflineStorage.shared, urlForResourceOf: .tile, with: URL(string: "https://font.americanamap.org/Americana-Bold/0-255.pbf")!),
            URL(string: "https://font.americanamap.org/Americana-Bold/0-255.pbf")!
        )
    }

    // MARK: Fixtures

    private struct Label {
        let kind: String
        let text: String
        let center: CGPoint
        let em: CGFloat
    }

    private func labelPlacements(_ output: VenueTableFeatures.Output) throws -> [Label] {
        try XCTUnwrap(output.labels["features"] as? [[String: Any]]).map { feature in
            let properties = try XCTUnwrap(feature["properties"] as? [String: Any])
            let coordinates = try XCTUnwrap((feature["geometry"] as? [String: Any])?["coordinates"] as? [Double])
            return Label(
                kind: try XCTUnwrap(properties["kind"] as? String),
                text: try XCTUnwrap(properties["label"] as? String),
                center: BigSightCampusLayout.project(GeographicCoordinate(latitude: coordinates[1], longitude: coordinates[0])),
                em: CGFloat(properties["size"] as? Double ?? 0)
            )
        }
    }

    private func table(block: Int, name: String, space: Int, x: Int, y: Int) -> CatalogMapTable {
        CatalogMapTable(
            id: .init(blockID: block, spaceNumber: space), blockName: name,
            origin: CGPoint(x: x, y: y), orientation: .aLeft, hallID: 1
        )
    }

    static func c104Campuses() async throws -> (raster: BigSightCampusScene, vector: BigSightCampusScene) {
        guard let directory = DemoCatalogSource.bundledResourceDirectory else {
            throw XCTSkip("The demo catalog is not bundled")
        }
        return try await campuses(
            database: directory.appendingPathComponent("demo-c104-main.sqlite"),
            comiketNo: 104,
            maps: [(1, "\u{6771}123", "E123"), (2, "\u{6771}456", "E456"), (3, "\u{6771}7", "E7"), (4, "\u{897F}12", "W12")]
        )
    }

    /// The collector's C108 catalog seed in a folder above this checkout
    /// (`collector/out/catalog-seed`, as the preview tool's
    /// `default_catalog_path`); skipped without it.
    static func c108Campuses(filePath: String = #filePath) async throws -> (raster: BigSightCampusScene, vector: BigSightCampusScene) {
        var directory = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        var found: URL?
        while found == nil, directory.pathComponents.count > 2 {
            directory.deleteLastPathComponent()
            let candidate = directory.appendingPathComponent("collector/out/catalog-seed/webcatalog108.db")
            if FileManager.default.fileExists(atPath: candidate.path) { found = candidate }
        }
        guard let database = found else { throw XCTSkip("No C108 catalog seed beside the checkout") }
        return try await campuses(
            database: database,
            comiketNo: 108,
            maps: [(1, "\u{6771}123", "E123"), (2, "\u{6771}7", "E7"), (3, "\u{897F}12", "W12"), (4, "\u{5357}12", "S12")]
        )
    }

    static func campuses(
        database: URL,
        comiketNo: Int,
        maps: [(Int, String, String)]
    ) async throws -> (raster: BigSightCampusScene, vector: BigSightCampusScene) {
        guard let registration = TableRegistration.bundled(comiketNo: comiketNo) else {
            throw XCTSkip("The app has no C\(comiketNo) registration yet")
        }
        var configuration = Configuration()
        configuration.readonly = true
        let main = try DatabaseQueue(path: database.path, configuration: configuration)
        let catalog = SQLiteMapCatalog(mainDatabase: main, imageDatabase: main)
        var halls: [UFDSchema.DayHall] = []
        var scenes: [Int: CatalogMapScene] = [:]
        for (mapID, name, mapName) in maps {
            halls.append(.init(id: mapName, name: name, mapName: mapName, externalMapId: mapID, externalCorrespondingFloorId: mapID, areas: []))
            scenes[mapID] = try await catalog.sceneWithoutArtwork(day: 1, mapID: mapID)
        }
        let raster = try XCTUnwrap(BigSightCampusLayout.make(eventNumber: comiketNo, day: 1, halls: halls, scenes: scenes))
        let vector = try XCTUnwrap(
            BigSightCampusLayout.make(eventNumber: comiketNo, day: 1, halls: halls, scenes: scenes, placement: .registration(registration))
        )
        return (raster, vector)
    }

    static func c108Scenes() -> ([UFDSchema.DayHall], [Int: CatalogMapScene]) {
        let maps: [(Int, String, String, CGSize)] = [
            (1, "\u{6771}123", "E123", CGSize(width: 4_680, height: 1_760)),
            (2, "\u{6771}7", "E7", CGSize(width: 2_440, height: 2_640)),
            (3, "\u{897F}12", "W12", CGSize(width: 3_600, height: 2_680)),
            (4, "\u{5357}12", "S12", CGSize(width: 2_480, height: 1_360)),
        ]
        var halls: [UFDSchema.DayHall] = []
        var scenes: [Int: CatalogMapScene] = [:]
        for (mapID, name, mapName, size) in maps {
            halls.append(.init(id: mapName, name: name, mapName: mapName, externalMapId: mapID, externalCorrespondingFloorId: mapID, areas: []))
            scenes[mapID] = CatalogMapScene(
                id: .init(day: 1, mapID: mapID), name: name, size: size,
                tableSize: CGSize(width: 40, height: 40),
                tables: c108.filter { $0.mapID == mapID }.map(\.table)
            )
        }
        return (halls, scenes)
    }

    struct Sample {
        let hallID: Int
        let mapID: Int
        let block: String
        let blockID: Int
        let space: Int
        let x: CGFloat
        let y: CGFloat
        let layout: Int
        let longitude: Double
        let latitude: Double
        let isSample: Bool

        var table: CatalogMapTable {
            CatalogMapTable(
                id: .init(blockID: blockID, spaceNumber: space), blockName: block,
                origin: CGPoint(x: x, y: y), orientation: CatalogMapTable.Orientation(rawValue: layout) ?? .aLeft,
                hallID: hallID
            )
        }
    }

    /// C108 tables near three samples per hall and one per region, with
    /// their centres as `Tools/MapPreview/mapdata.py` places them.
    static let c108: [Sample] = [
        .init(hallID: 2, mapID: 1, block: "ア", blockID: 1, space: 39, x: 3240, y: 40, layout: 3, longitude: 139.79764902486352, latitude: 35.630510786597874, isSample: true),
        .init(hallID: 2, mapID: 1, block: "ア", blockID: 1, space: 38, x: 3280, y: 40, layout: 3, longitude: 139.7976281970154, latitude: 35.6305005157118, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 16, x: 3280, y: 920, layout: 3, longitude: 139.79734308327133, latitude: 35.63085178585398, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 50, x: 3360, y: 920, layout: 3, longitude: 139.79730142757512, latitude: 35.630831244081826, isSample: true),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 17, x: 3400, y: 920, layout: 3, longitude: 139.79728059972703, latitude: 35.63082097319575, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 15, x: 3280, y: 960, layout: 2, longitude: 139.7973301235557, latitude: 35.630867752678625, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 51, x: 3360, y: 960, layout: 4, longitude: 139.7972884678595, latitude: 35.630847210906474, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 16, x: 3400, y: 960, layout: 2, longitude: 139.7972676400114, latitude: 35.630836940020394, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 14, x: 3280, y: 1000, layout: 2, longitude: 139.79731716384003, latitude: 35.63088371950327, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 52, x: 3360, y: 1000, layout: 4, longitude: 139.79727550814385, latitude: 35.630863177731115, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 15, x: 3400, y: 1000, layout: 2, longitude: 139.79725468029574, latitude: 35.63085290684504, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 64, x: 4320, y: 1520, layout: 4, longitude: 139.7966071634861, latitude: 35.63082424518567, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 3, x: 4360, y: 1520, layout: 2, longitude: 139.79658633563798, latitude: 35.6308139742996, isSample: false),
        .init(hallID: 2, mapID: 1, block: "イ", blockID: 2, space: 53, x: 4440, y: 1520, layout: 4, longitude: 139.7965446799418, latitude: 35.63079343252745, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 65, x: 4320, y: 1560, layout: 4, longitude: 139.79659420377047, latitude: 35.63084021201032, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 2, x: 4360, y: 1560, layout: 2, longitude: 139.79657337592235, latitude: 35.63082994112424, isSample: false),
        .init(hallID: 2, mapID: 1, block: "イ", blockID: 2, space: 54, x: 4440, y: 1560, layout: 1, longitude: 139.79653172022614, latitude: 35.63080939935209, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 66, x: 4320, y: 1600, layout: 1, longitude: 139.7965812440548, latitude: 35.63085617883496, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 1, x: 4360, y: 1600, layout: 1, longitude: 139.79656041620672, latitude: 35.63084590794889, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ア", blockID: 1, space: 56, x: 1680, y: 40, layout: 3, longitude: 139.79849535719407, latitude: 35.63092814407583, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ア", blockID: 1, space: 55, x: 1720, y: 40, layout: 3, longitude: 139.798473555912, latitude: 35.63091739407583, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 16, x: 1720, y: 920, layout: 3, longitude: 139.79818846823431, latitude: 35.63126863815166, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 50, x: 1800, y: 920, layout: 3, longitude: 139.7981448656702, latitude: 35.63124713815166, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 17, x: 1840, y: 920, layout: 3, longitude: 139.79812306438814, latitude: 35.631236388151656, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 15, x: 1720, y: 960, layout: 2, longitude: 139.7981755097035, latitude: 35.63128460379147, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 51, x: 1800, y: 960, layout: 4, longitude: 139.7981319071394, latitude: 35.63126310379147, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 16, x: 1840, y: 960, layout: 2, longitude: 139.79811010585735, latitude: 35.63125235379147, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 14, x: 1720, y: 1000, layout: 2, longitude: 139.79816255117268, latitude: 35.63130056943128, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 52, x: 1800, y: 1000, layout: 4, longitude: 139.7981189486086, latitude: 35.63127906943128, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 15, x: 1840, y: 1000, layout: 2, longitude: 139.79809714732653, latitude: 35.63126831943128, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 64, x: 2760, y: 1520, layout: 4, longitude: 139.79742725693887, latitude: 35.631228622748814, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 3, x: 2800, y: 1520, layout: 2, longitude: 139.79740545565684, latitude: 35.63121787274881, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ソ", blockID: 15, space: 61, x: 2880, y: 1520, layout: 4, longitude: 139.79736185309272, latitude: 35.63119637274881, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 65, x: 2760, y: 1560, layout: 4, longitude: 139.79741429840809, latitude: 35.631244588388626, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 2, x: 2800, y: 1560, layout: 2, longitude: 139.79739249712603, latitude: 35.631233838388624, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ソ", blockID: 15, space: 62, x: 2880, y: 1560, layout: 1, longitude: 139.79734889456194, latitude: 35.63121233838862, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 66, x: 2760, y: 1600, layout: 1, longitude: 139.79740133987727, latitude: 35.63126055402844, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 1, x: 2800, y: 1600, layout: 1, longitude: 139.79737953859524, latitude: 35.631249804028435, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 73, x: 40, y: 40, layout: 3, longitude: 139.79937152725736, latitude: 35.6313602926848, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 72, x: 80, y: 40, layout: 3, longitude: 139.79935020388072, latitude: 35.63134977580169, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 74, x: 0, y: 120, layout: 4, longitude: 139.79936693357237, latitude: 35.631402738477874, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 50, x: 240, y: 920, layout: 3, longitude: 139.7989798226965, latitude: 35.631658926278696, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 17, x: 280, y: 920, layout: 3, longitude: 139.7989584993199, latitude: 35.63164840939558, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 51, x: 240, y: 960, layout: 4, longitude: 139.79896686416572, latitude: 35.63167489073367, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 16, x: 280, y: 960, layout: 2, longitude: 139.79894554078908, latitude: 35.631664373850555, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヨ", blockID: 38, space: 14, x: 160, y: 1000, layout: 3, longitude: 139.79899655238816, latitude: 35.63171188895488, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 52, x: 240, y: 1000, layout: 4, longitude: 139.7989539056349, latitude: 35.63169085518865, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 15, x: 280, y: 1000, layout: 2, longitude: 139.7989325822583, latitude: 35.63168033830553, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 64, x: 1200, y: 1520, layout: 4, longitude: 139.79827368369547, latitude: 35.631645987908534, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 3, x: 1240, y: 1520, layout: 2, longitude: 139.79825236031886, latitude: 35.63163547102542, isSample: false),
        .init(hallID: 4, mapID: 1, block: "フ", blockID: 28, space: 61, x: 1320, y: 1520, layout: 4, longitude: 139.7982097135656, latitude: 35.63161443725919, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 65, x: 1200, y: 1560, layout: 4, longitude: 139.79826072516465, latitude: 35.63166195236351, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 2, x: 1240, y: 1560, layout: 2, longitude: 139.79823940178804, latitude: 35.63165143548039, isSample: false),
        .init(hallID: 4, mapID: 1, block: "フ", blockID: 28, space: 62, x: 1320, y: 1560, layout: 1, longitude: 139.79819675503478, latitude: 35.63163040171416, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 66, x: 1200, y: 1600, layout: 1, longitude: 139.79824776663386, latitude: 35.63167791681849, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 1, x: 1240, y: 1600, layout: 1, longitude: 139.79822644325722, latitude: 35.631667399935374, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 34, x: 80, y: 40, layout: 3, longitude: 139.79856882048185, latitude: 35.63373150725544, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 33, x: 120, y: 40, layout: 3, longitude: 139.79858866719562, latitude: 35.6337408859752, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 32, x: 160, y: 40, layout: 3, longitude: 139.7986085139094, latitude: 35.63375026469496, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 6, x: 960, y: 1040, layout: 2, longitude: 139.79930531127877, latitude: 35.633552976973995, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 43, x: 1040, y: 1040, layout: 4, longitude: 139.7993450047063, latitude: 35.633571734413515, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 6, x: 1080, y: 1040, layout: 2, longitude: 139.79936485142008, latitude: 35.633581113133275, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 5, x: 960, y: 1080, layout: 2, longitude: 139.79931730580253, latitude: 35.633537582489346, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 44, x: 1040, y: 1080, layout: 4, longitude: 139.79935699923007, latitude: 35.633556339928866, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 5, x: 1080, y: 1080, layout: 2, longitude: 139.79937684594384, latitude: 35.633565718648626, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 4, x: 960, y: 1120, layout: 2, longitude: 139.79932930032632, latitude: 35.6335221880047, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 45, x: 1040, y: 1120, layout: 4, longitude: 139.79936899375383, latitude: 35.63354094544422, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 4, x: 1080, y: 1120, layout: 2, longitude: 139.7993888404676, latitude: 35.63355032416398, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 3, x: 960, y: 1160, layout: 2, longitude: 139.79934129485008, latitude: 35.63350679352005, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 46, x: 1040, y: 1160, layout: 4, longitude: 139.7993809882776, latitude: 35.63352555095957, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 3, x: 1080, y: 1160, layout: 2, longitude: 139.79940083499136, latitude: 35.633534929679335, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 2, x: 960, y: 1200, layout: 2, longitude: 139.79935328937384, latitude: 35.63349139903541, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 47, x: 1040, y: 1200, layout: 4, longitude: 139.79939298280135, latitude: 35.63351015647493, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 2, x: 1080, y: 1200, layout: 2, longitude: 139.79941282951512, latitude: 35.63351953519469, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 3, x: 1420, y: 2360, layout: 2, longitude: 139.79982332342234, latitude: 35.63311921977939, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 2, x: 1400, y: 2400, layout: 2, longitude: 139.7998246282998, latitude: 35.63309570347719, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 1, x: 1380, y: 2440, layout: 2, longitude: 139.79982593317726, latitude: 35.63307218717499, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 11, x: 1720, y: 1800, layout: 2, longitude: 139.79981321889855, latitude: 35.63345230547794, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 10, x: 1700, y: 1840, layout: 2, longitude: 139.79981452377598, latitude: 35.63342878917574, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 9, x: 1680, y: 1880, layout: 2, longitude: 139.79981582865344, latitude: 35.633405272873546, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 57, x: 1980, y: 0, layout: 3, longitude: 139.79519163043116, latitude: 35.62826186492537, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 56, x: 2020, y: 0, layout: 3, longitude: 139.7951733198756, latitude: 35.62825278492537, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 55, x: 2060, y: 0, layout: 3, longitude: 139.79515500932004, latitude: 35.62824370492537, isSample: false),
        .init(hallID: 8, mapID: 3, block: "ち", blockID: 78, space: 15, x: 2000, y: 80, layout: 3, longitude: 139.79515700798922, latitude: 35.62828838462686, isSample: false),
        .init(hallID: 8, mapID: 3, block: "ち", blockID: 78, space: 14, x: 2040, y: 80, layout: 3, longitude: 139.79513869743366, latitude: 35.628279304626865, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 11, x: 3280, y: 800, layout: 3, longitude: 139.79434186573383, latitude: 35.6282773619403, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 42, x: 3360, y: 800, layout: 3, longitude: 139.7943052446227, latitude: 35.628259201940295, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 11, x: 3400, y: 800, layout: 3, longitude: 139.79428693406715, latitude: 35.6282501219403, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 10, x: 3280, y: 840, layout: 2, longitude: 139.79432913215174, latitude: 35.62829289179104, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 43, x: 3360, y: 840, layout: 4, longitude: 139.79429251104062, latitude: 35.628274731791045, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 10, x: 3400, y: 840, layout: 2, longitude: 139.79427420048506, latitude: 35.62826565179104, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 9, x: 3280, y: 880, layout: 2, longitude: 139.79431639856963, latitude: 35.62830842164179, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 44, x: 3360, y: 880, layout: 4, longitude: 139.79427977745854, latitude: 35.62829026164179, isSample: true),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 9, x: 3400, y: 880, layout: 2, longitude: 139.79426146690298, latitude: 35.62828118164179, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 8, x: 3280, y: 920, layout: 2, longitude: 139.79430366498755, latitude: 35.62832395149253, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 45, x: 3360, y: 920, layout: 4, longitude: 139.79426704387643, latitude: 35.62830579149254, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 8, x: 3400, y: 920, layout: 2, longitude: 139.7942487333209, latitude: 35.62829671149254, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 7, x: 3280, y: 960, layout: 2, longitude: 139.79429093140547, latitude: 35.62833948134328, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 46, x: 3360, y: 960, layout: 4, longitude: 139.79425431029435, latitude: 35.62832132134328, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 7, x: 3400, y: 960, layout: 2, longitude: 139.7942359997388, latitude: 35.62831224134328, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 13, x: 3320, y: 2600, layout: 1, longitude: 139.79375054398423, latitude: 35.62896712522388, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 14, x: 3360, y: 2600, layout: 1, longitude: 139.79373223342867, latitude: 35.62895804522388, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 15, x: 3400, y: 2600, layout: 1, longitude: 139.79371392287314, latitude: 35.62894896522388, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 66, x: 2680, y: 1840, layout: 4, longitude: 139.7942164363123, latitude: 35.62874863256055, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 67, x: 2680, y: 1880, layout: 4, longitude: 139.79420266109616, latitude: 35.62876543025508, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 68, x: 2680, y: 1920, layout: 4, longitude: 139.79418888588003, latitude: 35.6287822279496, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 69, x: 2680, y: 1960, layout: 4, longitude: 139.79417511066387, latitude: 35.62879902564413, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 40, x: 140, y: 0, layout: 1, longitude: 139.79603391598673, latitude: 35.62867954492537, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 41, x: 180, y: 0, layout: 1, longitude: 139.79601560543117, latitude: 35.62867046492537, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 42, x: 220, y: 0, layout: 1, longitude: 139.7959972948756, latitude: 35.62866138492537, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 27, x: 160, y: 80, layout: 3, longitude: 139.79599929354475, latitude: 35.62870606462686, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 26, x: 200, y: 80, layout: 3, longitude: 139.7959809829892, latitude: 35.62869698462686, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 43, x: 160, y: 840, layout: 4, longitude: 139.79575735548505, latitude: 35.62900113179104, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 10, x: 200, y: 840, layout: 2, longitude: 139.7957390449295, latitude: 35.628992051791045, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 44, x: 160, y: 880, layout: 4, longitude: 139.79574462190297, latitude: 35.62901666164179, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 9, x: 200, y: 880, layout: 2, longitude: 139.7957263113474, latitude: 35.62900758164179, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 45, x: 160, y: 920, layout: 4, longitude: 139.7957318883209, latitude: 35.629032191492534, isSample: true),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 8, x: 200, y: 920, layout: 2, longitude: 139.79571357776533, latitude: 35.629023111492536, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 46, x: 160, y: 960, layout: 4, longitude: 139.79571915473878, latitude: 35.629047721343284, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 7, x: 200, y: 960, layout: 2, longitude: 139.79570084418324, latitude: 35.62903864134328, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 47, x: 160, y: 1000, layout: 4, longitude: 139.7957064211567, latitude: 35.629063251194026, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 6, x: 200, y: 1000, layout: 2, longitude: 139.79568811060113, latitude: 35.62905417119403, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 3, x: 640, y: 2600, layout: 3, longitude: 139.79497735120646, latitude: 35.62957548522388, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 2, x: 680, y: 2600, layout: 3, longitude: 139.7949590406509, latitude: 35.629566405223876, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 1, x: 720, y: 2600, layout: 3, longitude: 139.79494073009533, latitude: 35.62955732522388, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 66, x: 880, y: 1880, layout: 4, longitude: 139.79520489515338, latitude: 35.629262390334574, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 67, x: 880, y: 1920, layout: 4, longitude: 139.7951911222427, latitude: 35.62927919033457, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 68, x: 880, y: 1960, layout: 4, longitude: 139.79517734933202, latitude: 35.629295990334576, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 69, x: 880, y: 2000, layout: 4, longitude: 139.79516357642137, latitude: 35.62931279033457, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 32, x: 1400, y: 40, layout: 3, longitude: 139.79591422801877, latitude: 35.627059955577465, isSample: true),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 31, x: 1440, y: 40, layout: 3, longitude: 139.79592906926263, latitude: 35.627041868834425, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｊ", blockID: 105, space: 23, x: 1320, y: 120, layout: 3, longitude: 139.79584904968198, latitude: 35.62707851396922, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 14, x: 1920, y: 560, layout: 2, longitude: 139.7958764411701, latitude: 35.62671032980469, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 33, x: 2000, y: 560, layout: 4, longitude: 139.79590612365783, latitude: 35.6266741563186, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 14, x: 2040, y: 560, layout: 2, longitude: 139.79592096490168, latitude: 35.62665606957555, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 13, x: 1920, y: 600, layout: 2, longitude: 139.79585869324558, latitude: 35.62670152225752, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 34, x: 2000, y: 600, layout: 4, longitude: 139.7958883757333, latitude: 35.626665348771425, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 13, x: 2040, y: 600, layout: 2, longitude: 139.79590321697717, latitude: 35.626647262028385, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 12, x: 1920, y: 640, layout: 2, longitude: 139.79584094532106, latitude: 35.626692714710344, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 35, x: 2000, y: 640, layout: 4, longitude: 139.79587062780877, latitude: 35.62665654122426, isSample: true),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 12, x: 2040, y: 640, layout: 2, longitude: 139.79588546905265, latitude: 35.62663845448122, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 11, x: 1920, y: 680, layout: 2, longitude: 139.79582319739652, latitude: 35.62668390716318, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 36, x: 2000, y: 680, layout: 4, longitude: 139.79585287988425, latitude: 35.62664773367709, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 11, x: 2040, y: 680, layout: 2, longitude: 139.7958677211281, latitude: 35.62662964693404, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 10, x: 1920, y: 720, layout: 1, longitude: 139.795805449472, latitude: 35.62667509961601, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 37, x: 2000, y: 720, layout: 1, longitude: 139.7958351319597, latitude: 35.62663892612992, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 10, x: 2040, y: 720, layout: 1, longitude: 139.7958499732036, latitude: 35.626620839386874, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｂ", blockID: 97, space: 1, x: 2280, y: 1160, layout: 1, longitude: 139.79574379349694, latitude: 35.62641543590974, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 3, x: 2300, y: 1240, layout: 1, longitude: 139.79571571826983, latitude: 35.62638877744388, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 4, x: 2340, y: 1240, layout: 1, longitude: 139.7957305595137, latitude: 35.62637069070084, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 44, x: 40, y: 40, layout: 3, longitude: 139.79542377424028, latitude: 35.627657664763355, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 43, x: 80, y: 40, layout: 3, longitude: 139.7954381430797, latitude: 35.62764015442949, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 31, x: 680, y: 560, layout: 4, longitude: 139.79542295265225, latitude: 35.627262981685696, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 14, x: 720, y: 560, layout: 2, longitude: 139.79543732149168, latitude: 35.627245471351834, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 33, x: 800, y: 560, layout: 4, longitude: 139.79546605917054, latitude: 35.6272104506841, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 32, x: 680, y: 600, layout: 4, longitude: 139.79540520472773, latitude: 35.627254172629094, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 13, x: 720, y: 600, layout: 2, longitude: 139.79541957356716, latitude: 35.627236662295225, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 34, x: 800, y: 600, layout: 4, longitude: 139.795448311246, latitude: 35.6272016416275, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 33, x: 680, y: 640, layout: 4, longitude: 139.79538745680318, latitude: 35.627245363572484, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 12, x: 720, y: 640, layout: 2, longitude: 139.7954018256426, latitude: 35.62722785323862, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 35, x: 800, y: 640, layout: 4, longitude: 139.79543056332147, latitude: 35.6271928325709, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 34, x: 680, y: 680, layout: 4, longitude: 139.79536970887867, latitude: 35.62723655451588, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 11, x: 720, y: 680, layout: 2, longitude: 139.7953840777181, latitude: 35.62721904418202, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 36, x: 800, y: 680, layout: 4, longitude: 139.79541281539696, latitude: 35.627184023514296, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 35, x: 680, y: 720, layout: 1, longitude: 139.79535196095412, latitude: 35.62722774545928, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 10, x: 720, y: 720, layout: 1, longitude: 139.79536632979355, latitude: 35.62721023512542, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 37, x: 800, y: 720, layout: 1, longitude: 139.7953950674724, latitude: 35.62717521445769, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｌ", blockID: 107, space: 46, x: 1040, y: 1160, layout: 1, longitude: 139.79528605333917, latitude: 35.62697325283187, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｌ", blockID: 107, space: 1, x: 1080, y: 1160, layout: 1, longitude: 139.7953004221786, latitude: 35.626955742498005, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｋ", blockID: 106, space: 46, x: 1160, y: 1160, layout: 1, longitude: 139.79532915985746, latitude: 35.62692072183028, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 52, x: 1000, y: 1240, layout: 1, longitude: 139.79523618865068, latitude: 35.626973145052524, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 53, x: 1040, y: 1240, layout: 1, longitude: 139.7952505574901, latitude: 35.62695563471866, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 54, x: 1080, y: 1240, layout: 1, longitude: 139.79526492632954, latitude: 35.6269381243848, isSample: true),
    ]
}
