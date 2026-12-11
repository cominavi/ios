import Foundation
import GRDB
import XCTest

@testable import ComiNavi

/// `ComiketLayoutWC` lists the tables of every day of the event. A block that
/// is not set up on a day has no `ComiketMappingWC` row for that day, and the
/// official map of the day leaves it out.
final class MapCatalogDayTablesTests: XCTestCase {
    func testASceneLeavesOutTheBlocksThatAreNotMappedOnItsDay() async throws {
        let database = try DatabaseQueue()
        try await database.write { database in
            try database.execute(
                sql: """
                    CREATE TABLE ComiketInfoWC (map2SizeW INTEGER, map2SizeH INTEGER);
                    CREATE TABLE ComiketMapWC (id INTEGER, name TEXT, filename TEXT, w2 INTEGER, h2 INTEGER, rotate INTEGER);
                    CREATE TABLE ComiketAreaWC (id INTEGER, name TEXT);
                    CREATE TABLE ComiketBlockWC (id INTEGER, name TEXT);
                    CREATE TABLE ComiketMappingWC (day INTEGER, blockId INTEGER, mapId INTEGER);
                    CREATE TABLE ComiketLayoutWC (
                        blockId INTEGER, spaceNo INTEGER, xpos2 INTEGER, ypos2 INTEGER,
                        layout INTEGER, mapId INTEGER, hallId INTEGER);
                    INSERT INTO ComiketInfoWC VALUES (40, 40);
                    INSERT INTO ComiketMapWC VALUES (1, 'E123', 'E123', 400, 400, 0);
                    INSERT INTO ComiketAreaWC VALUES (1, 'E1');
                    INSERT INTO ComiketBlockWC VALUES (1, 'A'), (2, 'B');
                    INSERT INTO ComiketMappingWC VALUES (1, 1, 1), (1, 2, 1), (2, 1, 1);
                    INSERT INTO ComiketLayoutWC VALUES
                        (1, 1, 0, 0, 1, 1, 1), (1, 2, 0, 40, 1, 1, 1), (2, 1, 80, 0, 1, 1, 1);
                    """)
        }
        let catalog = SQLiteMapCatalog(mainDatabase: database, imageDatabase: database)

        let first = try await catalog.sceneWithoutArtwork(day: 1, mapID: 1)
        XCTAssertEqual(first.tables.count, 3)
        XCTAssertEqual(Set(first.blockLabels.map(\.name)), ["A", "B"])

        // Block A keeps its tables without a circle: the official map draws them.
        let second = try await catalog.sceneWithoutArtwork(day: 2, mapID: 1)
        XCTAssertEqual(second.tables.map(\.id.blockID), [1, 1])
        XCTAssertEqual(second.blockLabels.map(\.name), ["A"])

        // A day without any mapping cannot say which blocks are absent.
        let unmapped = try await catalog.sceneWithoutArtwork(day: 3, mapID: 1)
        XCTAssertEqual(unmapped.tables.count, 3)
    }

    /// The C104 blocks whose place is empty on the official map of one day:
    /// no table and no letter on the vector map either.
    func testC104VectorMapDrawsNoAbsentBlock() async throws {
        let absent: [Int: Set<String>] = [1: ["ふ"], 2: ["つ", "B", "n", "o", "シ", "ヲ"]]
        let everyAbsent = absent.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        for (day, names) in absent {
            let (_, vector) = try await VenueTablePlacementTests.c104Campuses(day: day)
            let tables = vector.venues.flatMap(\.scene.tables)
            let drawn = Set(tables.map { VenueTableFeatures.displayName(forBlock: $0.blockName) })
            XCTAssertEqual(everyAbsent.subtracting(drawn), names, "tables, day \(day)")

            let output = VenueTableFeatures.make(venues: vector.venues, baseMap: try VenueBaseMap.load(), language: "en")
            let labels = try XCTUnwrap(output.labels["features"] as? [[String: Any]])
                .compactMap { $0["properties"] as? [String: Any] }
                .filter { $0["kind"] as? String == "block" }
                .compactMap { $0["label"] as? String }
            XCTAssertEqual(everyAbsent.subtracting(labels), names, "letters, day \(day)")
            // A polygon and a divider per table.
            XCTAssertEqual((output.tables["features"] as? [[String: Any]])?.count, tables.count * 2, "day \(day)")
        }
    }

    /// The same on C108, when the collector's seed is beside the checkout.
    func testC108SecondDayLeavesOutItsAbsentBlocks() async throws {
        let (_, first) = try await VenueTablePlacementTests.c108Campuses(day: 1)
        let (_, second) = try await VenueTablePlacementTests.c108Campuses(day: 2)
        func counts(_ campus: BigSightCampusScene) -> [String: Int] {
            Dictionary(grouping: campus.venues.flatMap(\.scene.tables), by: \.blockName).mapValues(\.count)
        }
        let absent = counts(first).filter { counts(second)[$0.key] == nil }
        XCTAssertEqual(absent, ["イ": 54, "Ｎ": 12, "Ｏ": 24])
    }
}
