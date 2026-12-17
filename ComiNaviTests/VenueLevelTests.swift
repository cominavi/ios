import CoreGraphics
import XCTest

@testable import ComiNavi

/// The level switcher (cominavi/cominavi#82): which level shows a table, the
/// level a selection changes to, its persistence, and the "to 4F" text.
@MainActor
final class VenueLevelTests: XCTestCase {
    // MARK: Resolution

    func testTheCurrentLevelStaysWhenItShowsTheTable() {
        XCTAssertEqual(VenueLevels.level(showing: [1], current: 1), 1)
        XCTAssertEqual(VenueLevels.level(showing: [1, 2], current: 2), 2)
        XCTAssertEqual(VenueLevels.level(showing: [4], current: 4), 4)
    }

    func testAnotherLevelChangesToTheLowestLevelOfTheTable() {
        XCTAssertEqual(VenueLevels.level(showing: [4], current: 1), 4)
        XCTAssertEqual(VenueLevels.level(showing: [1], current: 4), 1)
        XCTAssertEqual(VenueLevels.level(showing: [2, 4], current: 1), 2)
        XCTAssertEqual(VenueLevels.level(showing: [], current: 2), 2)
    }

    func testTheBundledBaseMapPutsWestAndSouthThreeAndFourOnFourF() {
        let levels = VenueLevels.bundledHallLevels
        for hall in ["hall.w3", "hall.w4", "hall.s3", "hall.s4"] {
            XCTAssertEqual(levels[hall], [4], hall)
        }
        for hall in ["hall.e1", "hall.e8", "hall.w1", "hall.w2", "hall.s1", "hall.s2"] {
            XCTAssertEqual(levels[hall], [1], hall)
        }
    }

    /// C108 has no tables on 4F, so a synthetic registration puts one in
    /// West 3 and one in West 1, by the catalog's `hallId`.
    func testATableInWestThreeResolvesToFourF() throws {
        let resolver = VenueLevelResolver(registration: try Self.westRegistration(), hallLevels: VenueLevels.bundledHallLevels)
        XCTAssertEqual(resolver.levels(of: Self.table(hallID: 3), mapID: 1), [4])
        XCTAssertEqual(resolver.levels(of: Self.table(hallID: 1), mapID: 1), [1])
        XCTAssertEqual(resolver.level(showing: Self.table(hallID: 3), mapID: 1, current: 1), 4)
        XCTAssertEqual(resolver.level(showing: Self.table(hallID: 1), mapID: 1, current: 4), 1)
        // A table the registration does not place keeps the level.
        XCTAssertNil(resolver.levels(of: Self.table(hallID: 99), mapID: 1))
        XCTAssertEqual(resolver.level(showing: Self.table(hallID: 99), mapID: 1, current: 2), 2)
    }

    /// West 3 lies above West 1: on each level a tap takes only the table
    /// that the level draws.
    func testATapTakesOnlyTheTableOnTheShownLevel() throws {
        let registration = try Self.westRegistration()
        let lower = Self.table(hallID: 1, block: 1, x: 100, y: 100)
        let upper = Self.table(hallID: 3, block: 2, x: 100, y: 100)
        let scene = CatalogMapScene(
            id: .init(day: 1, mapID: 1), name: "West", size: CGSize(width: 400, height: 400),
            tableSize: CGSize(width: 40, height: 40), tables: [lower, upper]
        )
        let registered = RegisteredVenueTables(scene: scene, registration: registration, hallLevels: VenueLevels.bundledHallLevels)
        XCTAssertEqual(registered.levels(for: lower.id), [1])
        XCTAssertEqual(registered.levels(for: upper.id), [4])
        let venue = BigSightVenuePlacement(
            kind: .west, scene: scene, transform: try XCTUnwrap(registered.mainTransform), registeredTables: registered
        )
        let point = CGPoint(x: 120, y: 120).applying(registered.transforms[0])
        XCTAssertEqual(venue.table(atCampus: point, level: 1)?.table.id, lower.id)
        XCTAssertEqual(venue.table(atCampus: point, level: 4)?.table.id, upper.id)
        XCTAssertNil(venue.table(atCampus: point, level: 2))
        XCTAssertEqual(venue.nearestTable(toCampus: point, level: 4)?.table.id, upper.id)
        XCTAssertTrue(venue.shows(upper.id, on: 4))
        XCTAssertFalse(venue.shows(upper.id, on: 1))
    }

    // MARK: Automatic changes and persistence

    func testSelectingACircleOnFourFChangesTheLevel() throws {
        let defaults = try Self.defaults()
        let model = try Self.model(defaults: defaults)
        XCTAssertTrue(model.showsLevelControl)
        XCTAssertEqual(model.venueLevel, 1)

        model.select(table: Self.table(hallID: 3), preferredSubspace: 0)
        XCTAssertEqual(model.venueLevel, 4)

        model.select(table: Self.table(hallID: 1), preferredSubspace: 0)
        XCTAssertEqual(model.venueLevel, 1)
    }

    func testASearchResultOnAnotherLevelSaysWhichLevelAndOpensThere() throws {
        let model = try Self.model(defaults: try Self.defaults())
        let upper = Self.result(Self.table(hallID: 3))
        let lower = Self.result(Self.table(hallID: 1))
        XCTAssertEqual(model.otherLevel(of: upper), 4)
        XCTAssertNil(model.otherLevel(of: lower))

        model.select(upper)
        XCTAssertEqual(model.venueLevel, 4)
        XCTAssertNil(model.otherLevel(of: upper))
        XCTAssertEqual(model.otherLevel(of: lower), 1)
    }

    func testTheLevelSurvivesANewMapModel() throws {
        let defaults = try Self.defaults()
        let first = try Self.model(defaults: defaults)
        first.select(level: 4)
        XCTAssertEqual(try Self.model(defaults: defaults).venueLevel, 4)

        first.select(level: 3)  // no such level
        XCTAssertEqual(first.venueLevel, 4)
        first.select(level: 2)
        XCTAssertEqual(try Self.model(defaults: defaults).venueLevel, 2)
    }

    func testAStoredLevelThatDoesNotExistOpensOnOneF() throws {
        let defaults = try Self.defaults()
        defaults.set(3, forKey: MapScreenModel.venueLevelDefaultsKey)
        XCTAssertEqual(try Self.model(defaults: defaults).venueLevel, 1)
    }

    /// Only a Comiket with a registration has a map, and so levels (#91).
    func testOnlyARegisteredCatalogHasALevelSwitcher() {
        XCTAssertNotNil(VenueLevelResolver(registration: TableRegistration.bundled(comiketNo: 104)))
        XCTAssertNil(VenueLevelResolver(registration: TableRegistration.bundled(comiketNo: 105)))
    }

    // MARK: Vertical features

    func testStairsSayWhereTheyLead() {
        XCTAssertEqual(VenueLevels.destinationText(on: 1, levels: [1, 4]), "to 4F")
        XCTAssertEqual(VenueLevels.destinationText(on: 4, levels: [1, 4]), "to 1F")
        XCTAssertEqual(VenueLevels.destinationText(on: 2, levels: [1, 2, 4]), "to 1F/4F")
        XCTAssertNil(VenueLevels.destinationText(on: 2, levels: [1, 4]))
        XCTAssertNil(VenueLevels.destinationText(on: 1, levels: [1]))
    }

    func testEveryVerticalFeatureOfTheBaseMapCarriesItsTextOnEachLevel() throws {
        let collection = VenueLevels.withVerticalDestinations(try VenueBaseMap.load())
        let verticals = try XCTUnwrap(collection["features"] as? [[String: Any]]).compactMap {
            $0["properties"] as? [String: Any]
        }.filter { $0["class"] as? String == "vertical" }
        XCTAssertFalse(verticals.isEmpty)
        for properties in verticals {
            let levels = try XCTUnwrap(properties["levels"] as? [Int])
            for level in VenueStyleFilter.levels {
                let text = properties[VenueLevels.destinationProperty(level: level)] as? String
                XCTAssertEqual(text != nil, levels.contains(level), "\(properties["id"] ?? "") on \(level)")
            }
        }
        let atrium = try XCTUnwrap(verticals.first { $0["id"] as? String == "vertical.atrium-escalator" })
        XCTAssertEqual(atrium[VenueLevels.destinationProperty(level: 1)] as? String, "to 4F")
        XCTAssertEqual(atrium[VenueLevels.destinationProperty(level: 4)] as? String, "to 1F")
    }

    /// A badge and its "to 2F" are one symbol, so they are placed or
    /// dropped together (#233 review: a "2Fへ" was left without its badge).
    func testTheBadgeCarriesItsTextOnTheLevel() throws {
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let layers = VectorVenueStyle.withVerticalDestinationLayer(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
        let ids = layers.compactMap { $0["id"] as? String }
        XCTAssertEqual(ids.count, (venue["layers"] as? [[String: Any]])?.count)
        let icon = try XCTUnwrap(ids.firstIndex(of: VectorVenueStyle.verticalIconLayerID))
        XCTAssertEqual(VectorVenueStyle.verticalDestinationLayerID, VectorVenueStyle.verticalIconLayerID)

        let composed = VectorVenueStyle.layer(layer: layers[icon], level: 4, day: nil)
        let filter = try JSONSerialization.data(withJSONObject: try XCTUnwrap(composed["filter"]))
        XCTAssertTrue(String(decoding: filter, as: UTF8.self).contains(#"["in",4,["get","levels"]]"#))
        let layout = try XCTUnwrap(composed["layout"] as? [String: Any])
        XCTAssertNotNil(layout["icon-image"])
        XCTAssertEqual(layout["icon-allow-overlap"] as? Bool, false)
        XCTAssertEqual(layout["text-optional"] as? Bool, true)
        XCTAssertNil(layout["icon-optional"])
        let text = try JSONSerialization.data(withJSONObject: try XCTUnwrap(layout["text-field"]))
        XCTAssertEqual(String(decoding: text, as: UTF8.self), #"["coalesce",["get","toLevel4"],""]"#)
    }

    // MARK: Fixtures

    private static func westRegistration() throws -> TableRegistration {
        try TableRegistration.load(from: Data(#"""
            {"schema": "cominavi.registration", "schemaVersion": 1, "comiketNo": 999, "catalogSha256": "",
             "halls": [
               {"area": "西1", "areaId": 1, "mapId": 1, "hall": "hall.w1",
                "transform": [0.00001, 0, 139.794, 0, -0.00001, 35.6305]},
               {"area": "西3", "areaId": 3, "mapId": 1, "hall": "hall.w3",
                "transform": [0.00001, 0, 139.794, 0, -0.00001, 35.6305]}]}
            """#.utf8))
    }

    private static func table(hallID: Int, block: Int = 1, x: CGFloat = 0, y: CGFloat = 0) -> CatalogMapTable {
        CatalogMapTable(
            id: .init(blockID: block * 100 + hallID, spaceNumber: 1),
            blockName: "A",
            origin: CGPoint(x: x, y: y),
            orientation: .aLeft,
            hallID: hallID
        )
    }

    private static func result(_ table: CatalogMapTable) -> MapScreenModel.SearchResult {
        MapScreenModel.SearchResult(
            id: "result-\(table.id.blockID)",
            day: 1,
            mapID: 1,
            table: table,
            subspace: 0,
            circleID: nil,
            circleName: "Circle",
            penName: "",
            isSpaceCodeMatch: false,
            address: ComiketSpaceAddress(day: 1, hallName: "West", blockName: "A", spaceNumber: 1, subspace: 0)
        )
    }

    private static func defaults() throws -> UserDefaults {
        let suite = "VenueLevelTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private static func model(defaults: UserDefaults) throws -> MapScreenModel {
        MapScreenModel(
            days: [
                UFDSchema.Day(
                    id: "level-fixture-1",
                    dayIndex: 1,
                    date: DateComponents(year: 2026, month: 12, day: 29),
                    halls: [
                        UFDSchema.DayHall(
                            id: "level-fixture-west",
                            name: "西1234",
                            mapName: "W1234",
                            externalMapId: 1,
                            externalCorrespondingFloorId: 1,
                            areas: []
                        )
                    ]
                )
            ],
            eventNumber: 999,
            selectedMapID: 1,
            initialScope: .venue,
            catalog: FixtureMapCatalog(),
            userPlanStore: InMemoryUserPlanStore(),
            levelResolver: VenueLevelResolver(registration: try westRegistration(), hallLevels: VenueLevels.bundledHallLevels),
            levelDefaults: defaults
        )
    }
}
