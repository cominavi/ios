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
        XCTAssertEqual(registration.halls.map(\.regions.count).reduce(0, +), 11)
        XCTAssertNil(TableRegistration.bundled(comiketNo: 1))
    }

    /// Every `registration-c<N>.json` in the app, including one that
    /// `register_event.py` has just written, loads with all its halls and regions.
    func testEveryBundledRegistrationLoadsEveryHallAndRegion() throws {
        let resources = try XCTUnwrap(Bundle.main.resourceURL)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: resources, includingPropertiesForKeys: nil))
        var found: [Int] = []
        for case let url as URL in enumerator where url.pathExtension == "json" {
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("registration-c"), let comiketNo = Int(name.dropFirst("registration-c".count)) else {
                continue
            }
            found.append(comiketNo)
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], name
            )
            let halls = try XCTUnwrap(json["halls"] as? [[String: Any]], name)
            let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: comiketNo), name)
            XCTAssertEqual(registration.comiketNo, comiketNo, name)
            XCTAssertEqual(registration.halls.map(\.areaID).sorted(), halls.compactMap { $0["areaId"] as? Int }.sorted(), name)
            XCTAssertEqual(
                registration.halls.map(\.regions.count).reduce(0, +),
                halls.map { ($0["regions"] as? [Any])?.count ?? 0 }.reduce(0, +),
                name
            )
        }
        XCTAssertTrue(Set(found).isSuperset(of: [104, 108]), "\(found)")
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

    func testPlacementNeedsARegistration() throws {
        let (halls, scenes) = Self.c108Scenes()
        XCTAssertNil(
            BigSightCampusLayout.make(day: 1, halls: halls, scenes: scenes, registration: nil)
        )
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
        let campus = try XCTUnwrap(
            BigSightCampusLayout.make(
                day: 1, halls: halls, scenes: scenes, registration: registration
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

    /// For a sample in every C108 hall, a tap where the registration places
    /// the table selects that table.
    @MainActor
    func testATapSelectsTheRegisteredTableInEveryC108Hall() async throws {
        let (halls, scenes) = Self.c108Scenes()
        let vector = try XCTUnwrap(
            BigSightCampusLayout.make(
                day: 1, halls: halls, scenes: scenes,
                registration: TableRegistration.bundled(comiketNo: 108)
            )
        )
        let samples = Self.c108.filter(\.isSample)
        XCTAssertEqual(Set(samples.map(\.hallID)), [2, 3, 4, 6, 8, 9, 12, 13])
        for sample in samples {
            let vectorPoint = BigSightCampusLayout.project(
                GeographicCoordinate(latitude: sample.latitude, longitude: sample.longitude)
            )
            let after = try await tappedTable(in: vector, atCampus: vectorPoint)

            XCTAssertEqual(after, sample.table.id, "\(sample.block)\(sample.space)")
        }
    }

    /// The same on the full C104 demo catalog, every hall, when the app has
    /// its registration.
    @MainActor
    func testATapSelectsItsTableInEveryC104Hall() async throws {
        try await checkTaps(try await Self.c104Campus())
    }

    /// The same on the whole C108 catalog, when the collector's seed is
    /// beside the checkout.
    @MainActor
    func testATapSelectsItsTableInTheWholeC108Catalog() async throws {
        try await checkTaps(try await Self.c108Campus())
    }

    @MainActor
    /// A tap at the centre of every 37th table, where the registration
    /// places it, selects that table.
    private func checkTaps(_ campus: BigSightCampusScene) async throws {
        var checked = 0
        for venue in campus.venues {
            let scene = venue.scene
            for table in stride(from: 0, to: scene.tables.count, by: 37).map({ scene.tables[$0] }) {
                let center = CGPoint(x: table.origin.x + scene.tableSize.width / 2, y: table.origin.y + scene.tableSize.height / 2)
                let transform = try XCTUnwrap(venue.transform(for: table.id))
                let tapped = try await tappedTable(in: campus, atCampus: center.applying(transform))
                XCTAssertEqual(tapped, table.id, "\(table.blockName)\(table.id.spaceNumber)")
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
        guard case .table(let table, _, _) = renderer.hit(at: viewPoint, in: view, prefersTable: true) else { return nil }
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
                day: 1, halls: halls, scenes: scenes, registration: registration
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
                day: 1, halls: halls, scenes: scenes, registration: registration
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
    /// `geo_text_size` in `make_styles.py` agree. Every stop is on a whole
    /// zoom, because MapLibre drops the others from such a size.
    func testLabelSizeInTheStyleMatchesTheRuntime() throws {
        for name in ["VenueLight", "VenueDark"] {
            let style = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
            let block = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-block-label" })
            let size = try XCTUnwrap((block["layout"] as? [String: Any])?["text-size"] as? [Any])
            let zooms = try stride(from: 3, to: size.count, by: 2).map { try XCTUnwrap(size[$0] as? Double) }
            XCTAssertEqual(zooms, [15, 19, 20, 24], name)
            for (index, zoom) in zooms.enumerated() {
                let stop = try XCTUnwrap(size[4 + 2 * index] as? [Any])
                XCTAssertEqual(try XCTUnwrap(stop[2] as? Double), VenueLabelSize.points(em: 1, zoom: zoom), accuracy: 0.001, name)
            }
        }
        XCTAssertEqual(VenueLabelSize.points(em: 1, zoom: 17) * 2, VenueLabelSize.points(em: 1, zoom: 18), accuracy: 1e-9)
        // Never larger than the ground it covers, and it never shrinks.
        for zoom in stride(from: 15.0, to: 22, by: 0.1) {
            let points = VenueLabelSize.points(em: 1, zoom: zoom)
            XCTAssertLessThanOrEqual(points, VenueLabelSize.pointsPerMeterAtZoom0 * pow(2, zoom) + 1e-9)
            XCTAssertGreaterThanOrEqual(points, VenueLabelSize.points(em: 1, zoom: zoom - 0.1))
        }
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

    /// Two halls with one open side between them. Block 1 is the left
    /// hall's and stands across the line; block 2 stands beside the line and
    /// does not reach over it.
    func testALetterCrossesAPartitionOnlyWhereItsRunDoes() throws {
        let registration = try TableRegistration.load(from: Data(#"""
            {"schema": "cominavi.registration", "schemaVersion": 1, "comiketNo": 999, "catalogSha256": "",
             "halls": [{"area": "A", "areaId": 1, "mapId": 1, "hall": "hall.left",
                        "transform": [0.0000005, 0, 139.796, 0, -0.0000005, 35.6304]}]}
            """#.utf8))
        // The line is at x 1000. A table is 1.8 m wide and 2.2 m long.
        var tables: [CatalogMapTable] = []
        for space in 0..<5 {
            for (column, x) in [970, 1_010].enumerated() {
                tables.append(table(block: 1, name: "\u{30CF}", space: column * 5 + space + 1, x: x, y: 200 + space * 40))
            }
            for (column, x) in [915, 955].enumerated() {
                tables.append(table(block: 2, name: "\u{30CE}", space: column * 5 + space + 1, x: x, y: 600 + space * 40))
            }
        }
        let scene = CatalogMapScene(
            id: .init(day: 1, mapID: 1), name: "Test", size: CGSize(width: 2_000, height: 1_000),
            tableSize: CGSize(width: 40, height: 40), tables: tables
        )
        let registered = RegisteredVenueTables(scene: scene, registration: registration)
        let venue = BigSightVenuePlacement(
            kind: .east123, scene: scene, transform: try XCTUnwrap(registered.mainTransform), registeredTables: registered
        )
        func hall(_ id: String, _ xs: ClosedRange<Double>, levels: [Int]) -> [String: Any] {
            let ring = [(xs.lowerBound, 0.0), (xs.upperBound, 0), (xs.upperBound, 1_000), (xs.lowerBound, 1_000), (xs.lowerBound, 0)]
                .map { x, y -> [Double] in
                    let placed = registration.halls[0].transform.apply(x: x, y: y)
                    return [placed.longitude, placed.latitude]
                }
            return [
                "type": "Feature", "geometry": ["type": "Polygon", "coordinates": [ring]],
                "properties": ["id": id, "class": "hall", "hall": "H", "levels": levels, "name": ["ja": "x", "en": "x"]] as [String: Any],
            ]
        }
        func letters(rightLevels: [Int]) throws -> [String: [Label]] {
            let output = VenueTableFeatures.make(
                venues: [venue],
                baseMap: [
                    "type": "FeatureCollection",
                    "features": [hall("hall.left", 0...1_000, levels: [1]), hall("hall.right", 1_000...2_000, levels: rightLevels)],
                ],
                language: "en")
            return Dictionary(grouping: try labelPlacements(output).filter { $0.kind == "block" }, by: \.text)
        }
        let line = CGPoint(x: 1_000, y: 0).applying(registered.transforms[0]).x

        let open = try letters(rightLevels: [1])
        let across = try XCTUnwrap(open["\u{30CF}"]?.first)
        XCTAssertEqual(across.em, VenueTableFeatures.blockMaximumEm)
        // Beyond an end of the run, in the middle of its width.
        XCTAssertEqual(across.center.x, CGPoint(x: 1_010, y: 0).applying(registered.transforms[0]).x, accuracy: 0.05)
        // The other block does not reach over the line, so neither does its letter.
        let beside = try XCTUnwrap(open["\u{30CE}"]?.first)
        XCTAssertLessThanOrEqual(
            beside.center.x + VenueTableFeatures.clearance(em: beside.em, characters: 1), line + 0.001)

        // A hall on another floor is no room for the letter.
        for letter in try letters(rightLevels: [4])["\u{30CF}"] ?? [] {
            XCTAssertLessThanOrEqual(
                letter.center.x + VenueTableFeatures.clearance(em: letter.em, characters: 1), line + 0.001)
        }
    }

    /// A letter on a partition line keeps its whole circle off the outer
    /// walls, also off a recess too narrow to see on the circle's rim.
    func testALetterOnAPartitionLineStaysOffANarrowRecess() throws {
        let left = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 40), CGPoint(x: 0, y: 40)]
        let right = [CGPoint(x: 20, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 40), CGPoint(x: 20, y: 40)]
        // 10 cm wide, from the outer wall to 1.4 m from the letter.
        let recess = [CGPoint(x: 20.4, y: 0), CGPoint(x: 20.4, y: 1.6), CGPoint(x: 20.5, y: 1.6), CGPoint(x: 20.5, y: 0)]
        let circle = LabelCircle(
            center: CGPoint(x: 20.1, y: 3),
            radius: VenueTableFeatures.clearance(em: VenueTableFeatures.blockMaximumEm, characters: 1))
        XCTAssertTrue(VenueTableFeatures.isInside(circle, rooms: [left, right]))
        XCTAssertFalse(VenueTableFeatures.isInside(circle, rooms: [left, [right[0]] + recess + right[1...]]))
        XCTAssertFalse(VenueTableFeatures.isInside(circle, rooms: [right]))

        // The check needs the two halls to have the same edge in the base map:
        // a corner added to one outline only makes their line a wall.
        func sharedEdges(_ one: [CGPoint], _ other: [CGPoint]) -> Int {
            one.indices.filter { PlanarGeometry.hasEdge(other, one[$0], one[($0 + 1) % one.count]) }.count
        }
        XCTAssertEqual(sharedEdges(left, right), 1)
        XCTAssertEqual(sharedEdges(left, right + [CGPoint(x: 20, y: 20)]), 0)
        let rings = BaseMapHalls(try VenueBaseMap.load(), language: "en").rings
        for (one, other) in [("hall.e1", "hall.e2"), ("hall.e2", "hall.e3")] {
            XCTAssertEqual(sharedEdges(try XCTUnwrap(rings[one]), try XCTUnwrap(rings[other])), 1, "\(one) \(other)")
        }
    }

    /// The letters in one aisle of the C104 demo's East halls stand on one
    /// line (cominavi/cominavi#107): rows of letters that point the same way
    /// share their distance along that way.
    func testC104LettersInOneAisleStandOnOneLine() async throws {
        let vector = try await Self.c104Campus()
        let output = VenueTableFeatures.make(venues: vector.venues, baseMap: try VenueBaseMap.load(), language: "en")
        let east = vector.venues.filter { $0.id == 1 }
        let letters = try labelPlacements(output).filter { label in
            label.kind == "block" && east.contains { venue in
                VenueTableIndex(venue: venue).distance(from: label.center, within: 6) < 6
            }
        }
        XCTAssertGreaterThan(letters.count, 100)
        // East 1–3 stands at one bearing: its islands run along the axis of
        // its first table's transform.
        let venue = try XCTUnwrap(east.first)
        let table = try XCTUnwrap(venue.scene.tables.first)
        let transform = try XCTUnwrap(venue.transform(for: table.id))
        let origin = CGPoint.zero.applying(transform)
        let ahead = CGPoint(x: 0, y: 1).applying(transform)
        let length = hypot(ahead.x - origin.x, ahead.y - origin.y)
        let axis = CGVector(dx: (ahead.x - origin.x) / length, dy: (ahead.y - origin.y) / length)
        let along = letters.map { $0.center.x * axis.dx + $0.center.y * axis.dy }.sorted()
        let reach = VenueTableFeatures.clearance(em: try XCTUnwrap(letters.first).em, characters: 1)
        // Rows split where letters are a clearance apart; in a row, nearly
        // every letter is on the row's line.
        var rows: [[CGFloat]] = [[along[0]]]
        for value in along.dropFirst() {
            if value - rows[rows.count - 1].last! <= reach { rows[rows.count - 1].append(value) } else { rows.append([value]) }
        }
        var off = 0
        for row in rows where row.count > 2 {
            let line = row.sorted()[row.count / 2]
            off += row.filter { abs($0 - line) > 0.05 }.count
        }
        XCTAssertLessThanOrEqual(Double(off), Double(letters.count) * 0.1, "\(off) of \(letters.count) letters are off their aisle's line")
    }

    /// ハ and ス stand across East 2's open partitions. They have a letter
    /// at both ends, as large as the other letters of their hall
    /// (`checkLabels` checks one size per hall), and the East halls keep
    /// large letters.
    func testC109LettersAcrossAPartitionAreFullSize() async throws {
        let vector = try await Self.c109Campus()
        let output = VenueTableFeatures.make(venues: vector.venues, baseMap: try VenueBaseMap.load(), language: "en")
        let labels = try labelPlacements(output).filter { $0.kind == "block" }
        for block in ["\u{30CF}", "\u{30D2}", "\u{30CE}", "\u{30B9}", "\u{30B7}", "\u{30BB}"] {
            let letters = labels.filter { $0.text == block }
            XCTAssertGreaterThanOrEqual(letters.count, 2, block)
            for letter in letters { XCTAssertGreaterThanOrEqual(letter.em, 2.4, block) }
        }
    }

    /// Every table of the C104 demo catalog has its number in its middle,
    /// with two digits, and the number stays inside the table however the map
    /// turns.
    func testEveryTableHasItsSpaceNumberInsideIt() async throws {
        let vector = try await Self.c104Campus()
        let output = VenueTableFeatures.make(venues: vector.venues, baseMap: try VenueBaseMap.load(), language: "en")
        let features = try XCTUnwrap(output.numbers["features"] as? [[String: Any]])
        let tables = vector.venues.flatMap { venue in
            venue.scene.tables.filter { venue.registeredTables?.groupByTable[$0.id] != nil }.map { (venue, $0) }
        }
        XCTAssertGreaterThan(tables.count, 5_000)
        XCTAssertEqual(features.count, tables.count)
        var smallest = CGFloat.infinity
        for ((venue, table), feature) in zip(tables, features) {
            let properties = try XCTUnwrap(feature["properties"] as? [String: Any])
            let text = try XCTUnwrap(properties["label"] as? String)
            XCTAssertEqual(Int(text), table.id.spaceNumber)
            XCTAssertEqual(text.count, 2)
            XCTAssertFalse(try XCTUnwrap(properties["levels"] as? [Int]).isEmpty)
            let position = try XCTUnwrap((feature["geometry"] as? [String: Any])?["coordinates"] as? [Double])
            let center = BigSightCampusLayout.project(GeographicCoordinate(latitude: position[1], longitude: position[0]))
            let transform = try XCTUnwrap(venue.transform(for: table.id))
            let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
            let ring = [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
            ].map { $0.applying(transform) }
            let em = CGFloat(try XCTUnwrap(properties["size"] as? Double))
            smallest = min(smallest, em)
            guard PlanarGeometry.contains(ring, center),
                PlanarGeometry.distance(from: center, toRing: ring)
                    >= VenueTableFeatures.clearance(em: em, characters: 2) - 0.02
            else { return XCTFail("\(table.blockName)\(text) leaves its table") }
        }
        // Large enough to read at the zoom where the numbers appear. The
        // smallest are on West 1 and 2's narrow tables (1.58 m); East's are
        // about 11 points.
        XCTAssertGreaterThan(VenueLabelSize.points(em: Double(smallest), zoom: 19), 7.5)
    }

    /// On both days of the C104 demo catalog, the labels keep the rules of
    /// `checkLabels`.
    func testC104LabelsKeepTheRules() async throws {
        for day in 1...2 { try checkLabels(try await Self.c104Campus(day: day)) }
    }

    func testC108LabelsKeepTheRules() async throws {
        for day in 1...2 { try checkLabels(try await Self.c108Campus(day: day)) }
    }

    func testC109LabelsKeepTheRules() async throws {
        for day in 1...2 { try checkLabels(try await Self.c109Campus(day: day)) }
    }

    /// The rules of the block letters (cominavi/cominavi#107 W3.8, the
    /// AGENTS.md rules table), on every hall of a catalog: no label overlaps
    /// a table; every block of a hall has a letter; a letter is nearest to a
    /// table of its own block and close to it; all letters of a hall have
    /// one size.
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

        // Each placed table with its hall and its quad in campus metres.
        struct Placed {
            let hallID: String
            let blockID: Int
            let name: String
            let quad: [CGPoint]
        }
        var tables: [Placed] = []
        for venue in vector.venues {
            guard let registered = venue.registeredTables else { continue }
            for table in venue.scene.tables {
                guard let group = registered.groupByTable[table.id], let transform = venue.transform(for: table.id) else { continue }
                let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
                tables.append(
                    Placed(
                        hallID: registered.baseMapHallIDs[group],
                        blockID: table.id.blockID,
                        name: VenueTableFeatures.displayName(forBlock: table.blockName),
                        quad: [
                            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                        ].map { $0.applying(transform) }
                    ))
            }
        }
        func distance(_ point: CGPoint, _ table: Placed) -> CGFloat {
            PlanarGeometry.contains(table.quad, point) ? 0 : PlanarGeometry.distance(from: point, toRing: table.quad)
        }
        var lettered: [String: Set<Int>] = [:]
        var sizes: [String: Set<CGFloat>] = [:]
        var small: [(hallID: String, label: Label)] = []
        var full: [(hallID: String, label: Label)] = []
        for label in labels where label.kind == "block" || label.kind == "blockSmall" {
            let blockID = try XCTUnwrap(label.blockID, label.text)
            let nearby = tables.filter { abs($0.quad[0].x - label.center.x) < 25 && abs($0.quad[0].y - label.center.y) < 25 }
            let nearest = try XCTUnwrap(nearby.min { distance(label.center, $0) < distance(label.center, $1) }, label.text)
            let own = try XCTUnwrap(
                nearby.filter { $0.blockID == blockID }.min { distance(label.center, $0) < distance(label.center, $1) },
                "\(label.text) at \(label.center) has no table of its block near it")
            XCTAssertEqual(nearest.blockID, blockID, "\(label.text) at \(label.center) is nearest to \(nearest.name)")
            // Close beyond an end: its clearance and gap, moved along by up
            // to one clearance onto its aisle's line, and slid sideways by up
            // to one clearance.
            let clearance = VenueTableFeatures.clearance(em: label.em, characters: label.text.count)
            let reach = VenueTableFeatures.clearance(em: label.em, characters: 1)
            // Or in the middle of an aisle between two runs of its block,
            // where one letter serves both.
            let center = { (table: Placed) in
                CGPoint(x: table.quad.map(\.x).reduce(0, +) / 4, y: table.quad.map(\.y).reduce(0, +) / 4)
            }
            let toOwn = CGVector(dx: center(own).x - label.center.x, dy: center(own).y - label.center.y)
            let between = nearby.contains { table in
                let to = CGVector(dx: center(table).x - label.center.x, dy: center(table).y - label.center.y)
                return table.blockID == blockID && to.dx * toOwn.dx + to.dy * toOwn.dy < 0
                    && distance(label.center, table) <= VenueTableFeatures.aisleShare(em: label.em)
            }
            if !between || distance(label.center, own) > VenueTableFeatures.aisleShare(em: label.em) {
                XCTAssertLessThanOrEqual(
                    distance(label.center, own), hypot(clearance + VenueTableFeatures.blockGap + reach, clearance) + 0.05,
                    "\(label.text) at \(label.center) floats away from its block")
            }
            if label.kind == "blockSmall" {
                small.append((own.hallID, label))
                continue
            }
            lettered[own.hallID, default: []].insert(blockID)
            sizes[own.hallID, default: []].insert(label.em)
            full.append((own.hallID, label))
        }
        // One letter serves a block's runs across an aisle: no two letters of
        // one block in one hall are closer than two letters side by side.
        for (i, (hallID, one)) in full.enumerated() {
            for (otherHallID, other) in full[(i + 1)...] where other.blockID == one.blockID && otherHallID == hallID {
                let distance = hypot(other.center.x - one.center.x, other.center.y - one.center.y)
                XCTAssertGreaterThanOrEqual(
                    distance, VenueTableFeatures.aisleShare(em: one.em) - 0.001,
                    "\(one.text) twice in one aisle at \(one.center) and \(other.center)")
            }
        }
        // A small letter is smaller than its hall's letters and no smaller
        // than the minimum; its block has a letter at the hall's size, so
        // every block has a letter at zoom 19.
        for (hallID, label) in small {
            let hallEm = try XCTUnwrap(sizes[hallID]?.max(), hallID)
            XCTAssertLessThan(label.em, hallEm, "\(hallID) \(label.text)")
            XCTAssertGreaterThanOrEqual(label.em, VenueTableFeatures.blockMinimumEm - 0.001)
            XCTAssertTrue(lettered[hallID]?.contains(label.blockID ?? -1) ?? false, "\(hallID) \(label.text) has only a small letter")
        }
        let blocksByHall = Dictionary(grouping: tables, by: \.hallID).mapValues { Set($0.map(\.blockID)) }
        for (hallID, blocks) in blocksByHall {
            let names = Set(tables.filter { $0.hallID == hallID && !(lettered[hallID] ?? []).contains($0.blockID) }.map(\.name))
            XCTAssertTrue(blocks.isSubset(of: lettered[hallID] ?? []), "\(hallID): no letter for \(names.sorted())")
            XCTAssertEqual(sizes[hallID]?.count, 1, "\(hallID): letters of sizes \((sizes[hallID] ?? []).sorted())")
            XCTAssertGreaterThanOrEqual(sizes[hallID]?.min() ?? 0, VenueTableFeatures.blockReadableEm - 0.001, hallID)
        }
    }

    // MARK: Glyphs

    func testVenueGlyphRangesAreBundled() throws {
        let glyphs = BundledMapGlyphs.shared
        for font in ["Americana-Regular", "Americana-Bold"] {
            for range in Self.bundledGlyphRanges {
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

    static let bundledGlyphRanges = ["0-255", "8192-8447", "8448-8703", "12288-12543", "65280-65535"]

    /// The glyph server has no `-LocalCJK` stack, so a range outside the
    /// bundle comes from the Americana stack: a range that fails to load
    /// hides every label of its tile.
    func testAnUnbundledLocalCJKRangeComesFromAmericana() throws {
        let glyphs = BundledMapGlyphs.shared
        let bundled = try XCTUnwrap(URL(string: "https://font.americanamap.org/Americana-Bold-LocalCJK/12288-12543.pbf"))
        XCTAssertEqual(
            glyphs.offlineStorage(MLNOfflineStorage.shared, urlForResourceOf: .glyphs, with: bundled),
            glyphs.bundledURL(forGlyphURL: bundled)
        )
        let unbundled = try XCTUnwrap(URL(string: "https://font.americanamap.org/Americana-Regular-LocalCJK/1024-1279.pbf"))
        XCTAssertEqual(
            glyphs.offlineStorage(MLNOfflineStorage.shared, urlForResourceOf: .glyphs, with: unbundled),
            URL(string: "https://font.americanamap.org/Americana-Regular/1024-1279.pbf")
        )
        XCTAssertNil(
            BundledMapGlyphs.americanaURL(
                forLocalCJKGlyphURL: try XCTUnwrap(URL(string: "https://font.americanamap.org/Americana-Bold/0-255.pbf"))))
    }

    /// `Tools/MapGlyphs/make_baseline_glyphs.py` wrote the local-CJK stacks
    /// from the bundled Americana stacks, moved down onto the baseline of
    /// MapLibre's local CJK glyphs.
    func testLocalCJKGlyphsAreTheBundledAmericanaMovedDown() throws {
        let glyphs = BundledMapGlyphs.shared
        let shift = Int((LocalCJKBaseline.shiftEm * 24).rounded())
        XCTAssertEqual(shift, 5)
        for font in LocalCJKBaseline.fontStacks.sorted() {
            let target = font + LocalCJKBaseline.fontStackSuffix
            for range in Self.bundledGlyphRanges {
                let source = try XCTUnwrap(glyphs.bundledURL(forGlyphURL: try XCTUnwrap(URL(
                    string: "https://font.americanamap.org/\(font)/\(range).pbf"))))
                let moved = try XCTUnwrap(glyphs.bundledURL(forGlyphURL: try XCTUnwrap(URL(
                    string: "https://font.americanamap.org/\(target)/\(range).pbf"))), "\(target) \(range)")
                let sourceTops = try GlyphTops.read(Data(contentsOf: source))
                let movedTops = try GlyphTops.read(Data(contentsOf: moved))
                XCTAssertEqual(movedTops.name, target)
                XCTAssertFalse(sourceTops.tops.isEmpty)
                // The glyphs that MapLibre draws locally are left out.
                let read = sourceTops.tops.filter {
                    !LocalCJKBaseline.hasLocalGlyph(String(UnicodeScalar(UInt32($0.key)).map(Character.init) ?? " "))
                }
                XCTAssertEqual(Set(movedTops.tops.keys), Set(read.keys), range)
                for (id, top) in read {
                    XCTAssertEqual(movedTops.tops[id], top - shift, "\(target) \(range) U+\(String(id, radix: 16))")
                }
            }
        }
    }

    // MARK: Fixtures

    /// The font stack name and each glyph's `top` of a glyph PBF.
    private struct GlyphTops {
        var name = ""
        var tops: [Int: Int] = [:]

        struct Malformed: Error {}

        static func read(_ data: Data) throws -> GlyphTops {
            var result = GlyphTops()
            for (number, value) in try fields(Array(data)) where number == 1 {
                guard case .bytes(let stack) = value else { throw Malformed() }
                for (field, entry) in try fields(stack) {
                    switch (field, entry) {
                    case (1, .bytes(let name)): result.name = String(decoding: name, as: UTF8.self)
                    case (3, .bytes(let glyph)):
                        var id: Int?
                        var top = 0
                        for (key, part) in try fields(glyph) {
                            guard case .varint(let raw) = part else { continue }
                            if key == 1 { id = raw }
                            if key == 6 { top = (raw >> 1) ^ -(raw & 1) }
                        }
                        if let id { result.tops[id] = top }
                    default: continue
                    }
                }
            }
            return result
        }

        enum Value { case varint(Int), bytes([UInt8]) }

        private static func fields(_ bytes: [UInt8]) throws -> [(Int, Value)] {
            var index = 0
            func varint() throws -> Int {
                var result = 0
                var shift = 0
                while true {
                    guard index < bytes.count, shift < 64 else { throw Malformed() }
                    let byte = bytes[index]
                    index += 1
                    result |= Int(byte & 0x7F) << shift
                    shift += 7
                    if byte < 0x80 { return result }
                }
            }
            var result: [(Int, Value)] = []
            while index < bytes.count {
                let key = try varint()
                switch key & 7 {
                case 0: result.append((key >> 3, .varint(try varint())))
                case 2:
                    let length = try varint()
                    guard index + length <= bytes.count else { throw Malformed() }
                    result.append((key >> 3, .bytes(Array(bytes[index..<index + length]))))
                    index += length
                default: throw Malformed()
                }
            }
            return result
        }
    }

    private struct Label {
        let kind: String
        let text: String
        let center: CGPoint
        let em: CGFloat
        let blockID: Int?
    }

    private func labelPlacements(_ output: VenueTableFeatures.Output) throws -> [Label] {
        try XCTUnwrap(output.labels["features"] as? [[String: Any]]).map { feature in
            let properties = try XCTUnwrap(feature["properties"] as? [String: Any])
            let coordinates = try XCTUnwrap((feature["geometry"] as? [String: Any])?["coordinates"] as? [Double])
            return Label(
                kind: try XCTUnwrap(properties["kind"] as? String),
                text: try XCTUnwrap(properties["label"] as? String),
                center: BigSightCampusLayout.project(GeographicCoordinate(latitude: coordinates[1], longitude: coordinates[0])),
                em: CGFloat(properties["size"] as? Double ?? 0),
                blockID: properties["block"] as? Int
            )
        }
    }

    private func table(block: Int, name: String, space: Int, x: Int, y: Int) -> CatalogMapTable {
        CatalogMapTable(
            id: .init(blockID: block, spaceNumber: space), blockName: name,
            origin: CGPoint(x: x, y: y), orientation: .aLeft, hallID: 1
        )
    }

    static func c104Campus(day: Int = 1) async throws -> BigSightCampusScene {
        guard let directory = DemoCatalogSource.bundledResourceDirectory else {
            throw XCTSkip("The demo catalog is not bundled")
        }
        return try await campus(
            database: directory.appendingPathComponent("demo-c104-main.sqlite"),
            comiketNo: 104,
            day: day,
            maps: [(1, "\u{6771}123", "E123"), (2, "\u{6771}456", "E456"), (3, "\u{6771}7", "E7"), (4, "\u{897F}12", "W12")]
        )
    }

    /// The collector's C108 catalog seed; skipped without it.
    static func c108Campus(day: Int = 1) async throws -> BigSightCampusScene {
        try await campus(
            database: catalogSeed(comiketNo: 108),
            comiketNo: 108,
            day: day,
            maps: [(1, "\u{6771}123", "E123"), (2, "\u{6771}7", "E7"), (3, "\u{897F}12", "W12"), (4, "\u{5357}12", "S12")]
        )
    }

    /// The C109 catalog seed; skipped without it. It is never in the
    /// repository.
    static func c109Campus(day: Int = 1) async throws -> BigSightCampusScene {
        try await campus(
            database: catalogSeed(comiketNo: 109),
            comiketNo: 109,
            day: day,
            maps: [(1, "\u{6771}123", "E123"), (2, "\u{6771}7", "E7"), (3, "\u{897F}12", "W12"), (4, "\u{5357}12", "S12")]
        )
    }

    /// `webcatalog<N>.db` in a folder above this checkout
    /// (`collector/out/catalog-seed`, as the preview tool's
    /// `default_catalog_path`, or `build/catalog-c<N>` on the build Mac).
    private static func catalogSeed(comiketNo: Int, filePath: String = #filePath) throws -> URL {
        var directory = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        while directory.pathComponents.count > 2 {
            directory.deleteLastPathComponent()
            for folder in ["collector/out/catalog-seed", "build/catalog-c\(comiketNo)"] {
                let candidate = directory.appendingPathComponent("\(folder)/webcatalog\(comiketNo).db")
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        throw XCTSkip("No C\(comiketNo) catalog seed beside the checkout")
    }

    static func campus(
        database: URL,
        comiketNo: Int,
        day: Int,
        maps: [(Int, String, String)]
    ) async throws -> BigSightCampusScene {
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
            scenes[mapID] = try await catalog.sceneWithoutArtwork(day: day, mapID: mapID)
        }
        return try XCTUnwrap(
            BigSightCampusLayout.make(day: day, halls: halls, scenes: scenes, registration: registration)
        )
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
        .init(hallID: 2, mapID: 1, block: "ア", blockID: 1, space: 39, x: 3240, y: 40, layout: 3, longitude: 139.79766478482523, latitude: 35.630490554345705, isSample: true),
        .init(hallID: 2, mapID: 1, block: "ア", blockID: 1, space: 38, x: 3280, y: 40, layout: 3, longitude: 139.7976444509863, latitude: 35.6304796501315, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 16, x: 3280, y: 920, layout: 3, longitude: 139.79735934747313, latitude: 35.63083087362741, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 50, x: 3360, y: 920, layout: 3, longitude: 139.79731867979527, latitude: 35.630809065198996, isSample: true),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 17, x: 3400, y: 920, layout: 3, longitude: 139.79729834595634, latitude: 35.63079816098479, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 15, x: 3280, y: 960, layout: 2, longitude: 139.79734638822254, latitude: 35.63084683833177, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 51, x: 3360, y: 960, layout: 4, longitude: 139.79730572054467, latitude: 35.630825029903356, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 16, x: 3400, y: 960, layout: 2, longitude: 139.79728538670574, latitude: 35.63081412568914, isSample: false),
        .init(hallID: 2, mapID: 1, block: "シ", blockID: 12, space: 14, x: 3280, y: 1000, layout: 2, longitude: 139.79733342897194, latitude: 35.63086280303612, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 52, x: 3360, y: 1000, layout: 4, longitude: 139.79729276129407, latitude: 35.63084099460771, isSample: false),
        .init(hallID: 2, mapID: 1, block: "サ", blockID: 11, space: 15, x: 3400, y: 1000, layout: 2, longitude: 139.79727242745514, latitude: 35.6308300903935, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 64, x: 4320, y: 1520, layout: 4, longitude: 139.79663627890199, latitude: 35.63078683462341, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 3, x: 4360, y: 1520, layout: 2, longitude: 139.79661594506305, latitude: 35.63077593040919, isSample: false),
        .init(hallID: 2, mapID: 1, block: "イ", blockID: 2, space: 53, x: 4440, y: 1520, layout: 4, longitude: 139.79657527738522, latitude: 35.63075412198078, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 65, x: 4320, y: 1560, layout: 4, longitude: 139.7966233196514, latitude: 35.63080279932776, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 2, x: 4360, y: 1560, layout: 2, longitude: 139.79660298581246, latitude: 35.63079189511355, isSample: false),
        .init(hallID: 2, mapID: 1, block: "イ", blockID: 2, space: 54, x: 4440, y: 1560, layout: 1, longitude: 139.79656231813462, latitude: 35.63077008668514, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 66, x: 4320, y: 1600, layout: 1, longitude: 139.7966103604008, latitude: 35.63081876403212, isSample: false),
        .init(hallID: 2, mapID: 1, block: "ウ", blockID: 3, space: 1, x: 4360, y: 1600, layout: 1, longitude: 139.79659002656186, latitude: 35.630807859817914, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ア", blockID: 1, space: 56, x: 1680, y: 40, layout: 3, longitude: 139.7984911082494, latitude: 35.63093370554154, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ア", blockID: 1, space: 55, x: 1720, y: 40, layout: 3, longitude: 139.79846982339552, latitude: 35.63092229045072, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 16, x: 1720, y: 920, layout: 3, longitude: 139.7981847022911, latitude: 35.63127350451284, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 50, x: 1800, y: 920, layout: 3, longitude: 139.79814213258334, latitude: 35.63125067433121, isSample: true),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 17, x: 1840, y: 920, layout: 3, longitude: 139.79812084772942, latitude: 35.631239259240395, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 15, x: 1720, y: 960, layout: 2, longitude: 139.79817174224092, latitude: 35.631289468788395, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 51, x: 1800, y: 960, layout: 4, longitude: 139.79812917253312, latitude: 35.63126663860676, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 16, x: 1840, y: 960, layout: 2, longitude: 139.79810788767924, latitude: 35.63125522351594, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ノ", blockID: 25, space: 14, x: 1720, y: 1000, layout: 2, longitude: 139.7981587821907, latitude: 35.63130543306394, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 52, x: 1800, y: 1000, layout: 4, longitude: 139.79811621248294, latitude: 35.63128260288231, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ネ", blockID: 24, space: 15, x: 1840, y: 1000, layout: 2, longitude: 139.79809492762902, latitude: 35.6312711877915, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 64, x: 2760, y: 1520, layout: 4, longitude: 139.79743689533686, latitude: 35.631216176284866, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 3, x: 2800, y: 1520, layout: 2, longitude: 139.79741561048294, latitude: 35.63120476119405, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ソ", blockID: 15, space: 61, x: 2880, y: 1520, layout: 4, longitude: 139.79737304077517, latitude: 35.631181931012414, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 65, x: 2760, y: 1560, layout: 4, longitude: 139.79742393528664, latitude: 35.631232140560414, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 2, x: 2800, y: 1560, layout: 2, longitude: 139.79740265043276, latitude: 35.631220725469596, isSample: false),
        .init(hallID: 3, mapID: 1, block: "ソ", blockID: 15, space: 62, x: 2880, y: 1560, layout: 1, longitude: 139.79736008072496, latitude: 35.63119789528796, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 66, x: 2760, y: 1600, layout: 1, longitude: 139.79741097523646, latitude: 35.63124810483597, isSample: false),
        .init(hallID: 3, mapID: 1, block: "タ", blockID: 16, space: 1, x: 2800, y: 1600, layout: 1, longitude: 139.79738969038254, latitude: 35.63123668974515, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 73, x: 40, y: 40, layout: 3, longitude: 139.79934650058715, latitude: 35.63139242393977, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 72, x: 80, y: 40, layout: 3, longitude: 139.79932568259292, latitude: 35.631381260072324, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ア", blockID: 1, space: 74, x: 0, y: 120, layout: 4, longitude: 139.79934139965172, latitude: 35.63143551698617, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 50, x: 240, y: 920, layout: 3, longitude: 139.79895730238977, latitude: 35.63168782557102, isSample: true),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 17, x: 280, y: 920, layout: 3, longitude: 139.79893648439554, latitude: 35.63167666170357, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 51, x: 240, y: 960, layout: 4, longitude: 139.79894434292495, latitude: 35.63170379016049, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 16, x: 280, y: 960, layout: 2, longitude: 139.7989235249307, latitude: 35.631692626293045, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヨ", blockID: 38, space: 14, x: 160, y: 1000, layout: 3, longitude: 139.79897301944857, latitude: 35.63174208248487, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 52, x: 240, y: 1000, layout: 4, longitude: 139.79893138346011, latitude: 35.63171975474997, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ユ", blockID: 37, space: 15, x: 280, y: 1000, layout: 2, longitude: 139.7989105654659, latitude: 35.631708590882525, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 64, x: 1200, y: 1520, layout: 4, longitude: 139.79826327855577, latitude: 35.63165936159443, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 3, x: 1240, y: 1520, layout: 2, longitude: 139.79824246056154, latitude: 35.63164819772698, isSample: false),
        .init(hallID: 4, mapID: 1, block: "フ", blockID: 28, space: 61, x: 1320, y: 1520, layout: 4, longitude: 139.79820082457306, latitude: 35.631625869992085, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 65, x: 1200, y: 1560, layout: 4, longitude: 139.79825031909093, latitude: 35.6316753261839, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 2, x: 1240, y: 1560, layout: 2, longitude: 139.7982295010967, latitude: 35.631664162316454, isSample: false),
        .init(hallID: 4, mapID: 1, block: "フ", blockID: 28, space: 62, x: 1320, y: 1560, layout: 1, longitude: 139.79818786510825, latitude: 35.631641834581565, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 66, x: 1200, y: 1600, layout: 1, longitude: 139.7982373596261, latitude: 35.63169129077338, isSample: false),
        .init(hallID: 4, mapID: 1, block: "ヘ", blockID: 29, space: 1, x: 1240, y: 1600, layout: 1, longitude: 139.7982165416319, latitude: 35.631680126905934, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 34, x: 80, y: 40, layout: 3, longitude: 139.798560969956, latitude: 35.63370020200878, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 33, x: 120, y: 40, layout: 3, longitude: 139.79858008714643, latitude: 35.63371053459608, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 32, x: 160, y: 40, layout: 3, longitude: 139.7985992043369, latitude: 35.63372086718337, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 6, x: 960, y: 1040, layout: 2, longitude: 139.79929189705067, latitude: 35.63354821275669, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 43, x: 1040, y: 1040, layout: 4, longitude: 139.79933013143156, latitude: 35.63356887793128, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 6, x: 1080, y: 1040, layout: 2, longitude: 139.79934924862204, latitude: 35.633579210518576, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 5, x: 960, y: 1080, layout: 2, longitude: 139.79930431100684, latitude: 35.63353304050979, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 44, x: 1040, y: 1080, layout: 4, longitude: 139.79934254538776, latitude: 35.63355370568438, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 5, x: 1080, y: 1080, layout: 2, longitude: 139.7993616625782, latitude: 35.63356403827167, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 4, x: 960, y: 1120, layout: 2, longitude: 139.79931672496303, latitude: 35.633517868262885, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 45, x: 1040, y: 1120, layout: 4, longitude: 139.79935495934393, latitude: 35.63353853343747, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 4, x: 1080, y: 1120, layout: 2, longitude: 139.7993740765344, latitude: 35.63354886602477, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 3, x: 960, y: 1160, layout: 2, longitude: 139.7993291389192, latitude: 35.63350269601598, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 46, x: 1040, y: 1160, layout: 4, longitude: 139.79936737330013, latitude: 35.63352336119057, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 3, x: 1080, y: 1160, layout: 2, longitude: 139.79938649049058, latitude: 35.63353369377786, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｈ", blockID: 46, space: 2, x: 960, y: 1200, layout: 2, longitude: 139.7993415528754, latitude: 35.63348752376908, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 47, x: 1040, y: 1200, layout: 4, longitude: 139.79937978725633, latitude: 35.633508188943665, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ｇ", blockID: 45, space: 2, x: 1080, y: 1200, layout: 2, longitude: 139.79939890444678, latitude: 35.63351852153096, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 3, x: 1420, y: 2360, layout: 2, longitude: 139.79981326025634, latitude: 35.633106956951984, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 2, x: 1400, y: 2400, layout: 2, longitude: 139.79981535483506, latitude: 35.63308656994031, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 1, x: 1380, y: 2440, layout: 2, longitude: 139.79981744941378, latitude: 35.63306618292864, isSample: true),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 11, x: 1720, y: 1800, layout: 2, longitude: 139.79979367923286, latitude: 35.633397303719455, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 10, x: 1700, y: 1840, layout: 2, longitude: 139.79979577381158, latitude: 35.63337691670778, isSample: false),
        .init(hallID: 6, mapID: 2, block: "Ａ", blockID: 39, space: 9, x: 1680, y: 1880, layout: 2, longitude: 139.7997978683903, latitude: 35.63335652969611, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 57, x: 1980, y: 0, layout: 3, longitude: 139.79517475121716, latitude: 35.62825042110944, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 56, x: 2020, y: 0, layout: 3, longitude: 139.79515735740011, latitude: 35.62824099847405, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 55, x: 2060, y: 0, layout: 3, longitude: 139.7951399635831, latitude: 35.62823157583865, isSample: false),
        .init(hallID: 8, mapID: 3, block: "ち", blockID: 78, space: 15, x: 2000, y: 80, layout: 3, longitude: 139.79514440548095, latitude: 35.628272112007544, isSample: false),
        .init(hallID: 8, mapID: 3, block: "ち", blockID: 78, space: 14, x: 2040, y: 80, layout: 3, longitude: 139.7951270116639, latitude: 35.62826268937215, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 11, x: 3280, y: 800, layout: 3, longitude: 139.79433226916268, latitude: 35.62824424658253, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 42, x: 3360, y: 800, layout: 3, longitude: 139.7943032311833, latitude: 35.62822851740325, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 11, x: 3400, y: 800, layout: 3, longitude: 139.79428871219363, latitude: 35.62822065281361, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 10, x: 3280, y: 840, layout: 2, longitude: 139.79431953632746, latitude: 35.628259776427406, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 43, x: 3360, y: 840, layout: 4, longitude: 139.7942904983481, latitude: 35.62824404724813, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 10, x: 3400, y: 840, layout: 2, longitude: 139.79427597935842, latitude: 35.62823618265849, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 9, x: 3280, y: 880, layout: 2, longitude: 139.79430680349222, latitude: 35.628275306272286, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 44, x: 3360, y: 880, layout: 4, longitude: 139.79427776551287, latitude: 35.628259577093004, isSample: true),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 9, x: 3400, y: 880, layout: 2, longitude: 139.7942632465232, latitude: 35.62825171250337, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 8, x: 3280, y: 920, layout: 2, longitude: 139.794294070657, latitude: 35.628290836117166, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 45, x: 3360, y: 920, layout: 4, longitude: 139.79426503267766, latitude: 35.628275106937885, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 8, x: 3400, y: 920, layout: 2, longitude: 139.79425051368798, latitude: 35.628267242348244, isSample: false),
        .init(hallID: 8, mapID: 3, block: "く", blockID: 69, space: 7, x: 3280, y: 960, layout: 2, longitude: 139.7942813378218, latitude: 35.62830636596205, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 46, x: 3360, y: 960, layout: 4, longitude: 139.79425229984244, latitude: 35.628290636782765, isSample: false),
        .init(hallID: 8, mapID: 3, block: "き", blockID: 68, space: 7, x: 3400, y: 960, layout: 2, longitude: 139.79423778085274, latitude: 35.628282772193124, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 13, x: 3320, y: 2600, layout: 1, longitude: 139.793744772588, latitude: 35.62893522501241, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 14, x: 3360, y: 2600, layout: 1, longitude: 139.7937302535983, latitude: 35.62892736042277, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 15, x: 3400, y: 2600, layout: 1, longitude: 139.79371573460864, latitude: 35.62891949583313, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 66, x: 2680, y: 1840, layout: 4, longitude: 139.7942190002921, latitude: 35.62876599139397, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 67, x: 2680, y: 1880, layout: 4, longitude: 139.79420626745684, latitude: 35.62878152123884, isSample: false),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 68, x: 2680, y: 1920, layout: 4, longitude: 139.79419353462163, latitude: 35.62879705108372, isSample: true),
        .init(hallID: 8, mapID: 3, block: "あ", blockID: 62, space: 69, x: 2680, y: 1960, layout: 4, longitude: 139.7941808017864, latitude: 35.6288125809286, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 40, x: 140, y: 0, layout: 1, longitude: 139.79601578696892, latitude: 35.62870601207717, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 41, x: 180, y: 0, layout: 1, longitude: 139.79599839387353, latitude: 35.62869659106793, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 42, x: 220, y: 0, layout: 1, longitude: 139.79598100077814, latitude: 35.62868717005869, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 27, x: 160, y: 80, layout: 3, longitude: 139.79599362451464, latitude: 35.62874053650569, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 26, x: 200, y: 80, layout: 3, longitude: 139.79597910601103, latitude: 35.628732671458636, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 43, x: 160, y: 840, layout: 4, longitude: 139.79575167474115, latitude: 35.62903560263212, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 10, x: 200, y: 840, layout: 2, longitude: 139.79573715623752, latitude: 35.62902773758507, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 44, x: 160, y: 880, layout: 4, longitude: 139.79573894054255, latitude: 35.62905113242825, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 9, x: 200, y: 880, layout: 2, longitude: 139.79572442203892, latitude: 35.6290432673812, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 45, x: 160, y: 920, layout: 4, longitude: 139.79572620634394, latitude: 35.629066662224375, isSample: true),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 8, x: 200, y: 920, layout: 2, longitude: 139.7957116878403, latitude: 35.62905879717733, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 46, x: 160, y: 960, layout: 4, longitude: 139.79571347214534, latitude: 35.629082192020505, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 7, x: 200, y: 960, layout: 2, longitude: 139.7956989536417, latitude: 35.62907432697345, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 47, x: 160, y: 1000, layout: 4, longitude: 139.79570073794673, latitude: 35.629097721816635, isSample: false),
        .init(hallID: 9, mapID: 3, block: "ふ", blockID: 89, space: 6, x: 200, y: 1000, layout: 2, longitude: 139.7956862194431, latitude: 35.62908985676958, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 3, x: 640, y: 2600, layout: 3, longitude: 139.79501714795902, latitude: 35.629624533097136, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 2, x: 680, y: 2600, layout: 3, longitude: 139.79500262945538, latitude: 35.62961666805008, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 1, x: 720, y: 2600, layout: 3, longitude: 139.79498811095175, latitude: 35.62960880300304, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 66, x: 880, y: 1880, layout: 4, longitude: 139.79515925251218, latitude: 35.62929780648452, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 67, x: 880, y: 1920, layout: 4, longitude: 139.79514651831357, latitude: 35.62931333628065, isSample: false),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 68, x: 880, y: 1960, layout: 4, longitude: 139.79513378411497, latitude: 35.629328866076776, isSample: true),
        .init(hallID: 9, mapID: 3, block: "め", blockID: 95, space: 69, x: 880, y: 2000, layout: 4, longitude: 139.79512104991636, latitude: 35.629344395872906, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 32, x: 1400, y: 40, layout: 3, longitude: 139.79590601157219, latitude: 35.62707034061246, isSample: true),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 31, x: 1440, y: 40, layout: 3, longitude: 139.79592085289696, latitude: 35.62705225391327, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｊ", blockID: 105, space: 23, x: 1320, y: 120, layout: 3, longitude: 139.7958417325782, latitude: 35.62708775792831, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 14, x: 1920, y: 560, layout: 2, longitude: 139.79587407255488, latitude: 35.62671329898659, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 33, x: 2000, y: 560, layout: 4, longitude: 139.7959037552044, latitude: 35.626677125588216, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 14, x: 2040, y: 560, layout: 2, longitude: 139.79591859652916, latitude: 35.626659038889024, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 13, x: 1920, y: 600, layout: 2, longitude: 139.79585677438266, latitude: 35.626703920945324, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 34, x: 2000, y: 600, layout: 4, longitude: 139.79588645703217, latitude: 35.62666774754695, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 13, x: 2040, y: 600, layout: 2, longitude: 139.7959012983569, latitude: 35.62664966084776, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 12, x: 1920, y: 640, layout: 2, longitude: 139.7958394762104, latitude: 35.62669454290406, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 35, x: 2000, y: 640, layout: 4, longitude: 139.79586915885992, latitude: 35.626658369505684, isSample: true),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 12, x: 2040, y: 640, layout: 2, longitude: 139.79588400018469, latitude: 35.6266402828065, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 11, x: 1920, y: 680, layout: 2, longitude: 139.79582217803815, latitude: 35.6266851648628, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 36, x: 2000, y: 680, layout: 4, longitude: 139.7958518606877, latitude: 35.62664899146442, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 11, x: 2040, y: 680, layout: 2, longitude: 139.79586670201243, latitude: 35.626630904765236, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｅ", blockID: 100, space: 10, x: 1920, y: 720, layout: 1, longitude: 139.79580487986593, latitude: 35.62667578682154, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 37, x: 2000, y: 720, layout: 1, longitude: 139.79583456251544, latitude: 35.62663961342316, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｄ", blockID: 99, space: 10, x: 2040, y: 720, layout: 1, longitude: 139.79584940384018, latitude: 35.62662152672397, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ｂ", blockID: 97, space: 1, x: 2280, y: 1160, layout: 1, longitude: 139.79574817189408, latitude: 35.62640984807494, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 3, x: 2300, y: 1240, layout: 1, longitude: 139.79572099621197, latitude: 35.626382048642824, isSample: false),
        .init(hallID: 12, mapID: 4, block: "ａ", blockID: 96, space: 4, x: 2340, y: 1240, layout: 1, longitude: 139.79573583753674, latitude: 35.62636396194363, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 44, x: 40, y: 40, layout: 3, longitude: 139.79541562684707, latitude: 35.62766803535398, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 43, x: 80, y: 40, layout: 3, longitude: 139.79542999483155, latitude: 35.62765052541851, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 31, x: 680, y: 560, layout: 4, longitude: 139.79542061235225, latitude: 35.627265950008095, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 14, x: 720, y: 560, layout: 2, longitude: 139.79543498033672, latitude: 35.62724844007263, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 33, x: 800, y: 560, layout: 4, longitude: 139.79546371630565, latitude: 35.627213420201684, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 32, x: 680, y: 600, layout: 4, longitude: 139.79540331217945, latitude: 35.62725657105591, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 13, x: 720, y: 600, layout: 2, longitude: 139.79541768016392, latitude: 35.62723906112044, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 34, x: 800, y: 600, layout: 4, longitude: 139.79544641613288, latitude: 35.627204041249506, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 33, x: 680, y: 640, layout: 4, longitude: 139.79538601200667, latitude: 35.62724719210373, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 12, x: 720, y: 640, layout: 2, longitude: 139.79540037999112, latitude: 35.62722968216826, isSample: true),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 35, x: 800, y: 640, layout: 4, longitude: 139.79542911596008, latitude: 35.62719466229732, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 34, x: 680, y: 680, layout: 4, longitude: 139.79536871183387, latitude: 35.627237813151545, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 11, x: 720, y: 680, layout: 2, longitude: 139.79538307981835, latitude: 35.62722030321608, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 36, x: 800, y: 680, layout: 4, longitude: 139.79541181578728, latitude: 35.62718528334514, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 35, x: 680, y: 720, layout: 1, longitude: 139.79535141166107, latitude: 35.62722843419937, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｏ", blockID: 110, space: 10, x: 720, y: 720, layout: 1, longitude: 139.79536577964555, latitude: 35.6272109242639, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｎ", blockID: 109, space: 37, x: 800, y: 720, layout: 1, longitude: 139.79539451561448, latitude: 35.627175904392956, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｌ", blockID: 107, space: 46, x: 1040, y: 1160, layout: 1, longitude: 139.79529042162054, latitude: 35.62696767630614, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｌ", blockID: 107, space: 1, x: 1080, y: 1160, layout: 1, longitude: 139.795304789605, latitude: 35.62695016637066, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ｋ", blockID: 106, space: 46, x: 1160, y: 1160, layout: 1, longitude: 139.79533352557397, latitude: 35.62691514649973, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 52, x: 1000, y: 1240, layout: 1, longitude: 139.7952414532905, latitude: 35.62696642833724, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 53, x: 1040, y: 1240, layout: 1, longitude: 139.79525582127496, latitude: 35.62694891840177, isSample: false),
        .init(hallID: 13, mapID: 4, block: "ａ", blockID: 96, space: 54, x: 1080, y: 1240, layout: 1, longitude: 139.79527018925944, latitude: 35.6269314084663, isSample: true),
    ]
}
