import CoreGraphics
import XCTest

@testable import ComiNavi

/// Where Am I beside tables that stand in the hall next to the one the
/// catalog gives them: C109's blocks ハ and ス belong to East 2 and stand
/// across its open partitions, in East 3 and East 1.
final class WhereAmIAcrossPartitionTests: XCTestCase {
    private let halls = VenueHallFootprints.bundled

    /// The bundled C109 registration with synthetic tables where the two
    /// blocks stand: one column in the neighbouring hall, one on the
    /// partition line.
    func testAFixBesideABlockAcrossAnOpenPartitionTakesItsTable() throws {
        for (block, neighbour) in [("ハ", "hall.e3"), ("ス", "hall.e1")] {
            let border = try Border(from: "hall.e2", to: neighbour, halls: halls)
            let own = Placed(block: "X", hall: neighbour, depth: 9)
            let across = Placed(block: block, hall: "hall.e2", depth: 2.2)
            let onTheLine = Placed(block: block, hall: "hall.e2", depth: -0.1)

            let beside = try locate(depth: 4.5, among: [own, across], border: border)
            XCTAssertEqual(beside.blockName, block)
            // The space code keeps the catalog's hall; the fix its own.
            XCTAssertEqual(beside.canonicalVenueName, "hall.e2")
            XCTAssertEqual(beside.hallOfFix, neighbour)

            XCTAssertEqual(try locate(depth: 2, among: [own, onTheLine], border: border).blockName, block)
            // The neighbour's own table still wins where it is nearer.
            XCTAssertEqual(try locate(depth: 7, among: [own, across], border: border).blockName, "X")
        }
    }

    /// A table that only stands near the partition, on its own side, does
    /// not answer for the other hall: most halls have a wall there.
    func testATableBehindTheWallDoesNotAnswer() throws {
        let border = try Border(from: "hall.e2", to: "hall.e3", halls: halls)
        let own = Placed(block: "X", hall: "hall.e3", depth: 9)
        let behind = Placed(block: "Y", hall: "hall.e2", depth: -1.6)
        XCTAssertEqual(try locate(depth: 1, among: [own, behind], border: border).blockName, "X")
    }

    /// No C104 or C108 table stands across a partition, so every fix in a
    /// hall takes a table of that hall.
    func testC104FixesStayInTheirHall() async throws {
        let campus = try await VenueTablePlacementTests.c104Campuses().vector
        XCTAssertEqual(try Self.crossings(campus, halls: halls), [])
    }

    func testC108FixesStayInTheirHall() async throws {
        let campus = try await VenueTablePlacementTests.c108Campuses().vector
        XCTAssertEqual(try Self.crossings(campus, halls: halls), [])
    }

    /// On the C109 catalog, every fix in the East halls takes the table that
    /// is really nearest on the floor.
    func testEveryC109EastFixTakesTheNearestTable() async throws {
        let campus = try await VenueTablePlacementTests.c109Campuses().vector
        XCTAssertEqual(try Self.crossings(campus, halls: halls), ["ハ hall.e2>hall.e3", "ス hall.e2>hall.e1"])
        let venue = try XCTUnwrap(campus.venues.first { $0.kind == .east123 })
        for hall in halls.halls where ["hall.e1", "hall.e2", "hall.e3"].contains(hall.id) {
            for point in Self.grid(in: hall, step: 8) {
                let nearest = try XCTUnwrap(venue.nearestTable(toCampus: point, level: 1))
                let inHall = try XCTUnwrap(locate(point, in: campus))
                let chosen = try XCTUnwrap(venue.scene.tableByID[inHall.tableID])
                XCTAssertEqual(
                    Self.distance(from: point, to: chosen, in: venue),
                    Self.distance(from: point, to: nearest.table, in: venue),
                    accuracy: 0.01, "\(hall.id) \(point): \(chosen.blockName)\(chosen.id.spaceNumber)")
            }
        }
    }

    // MARK: Helpers

    /// The partition of two halls: its point between their middles, and the
    /// direction into the second hall.
    private struct Border {
        let point: CGPoint
        let direction: CGVector

        init(from first: String, to second: String, halls: VenueHallFootprints) throws {
            let rings = try [first, second].map { id in try XCTUnwrap(halls.halls.first { $0.id == id }, id) }
            let middles = rings.map { hall in
                let box = hall.ring.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                return CGPoint(x: box.midX, y: box.midY)
            }
            let length = hypot(middles[1].x - middles[0].x, middles[1].y - middles[0].y)
            let unit = CGVector(dx: (middles[1].x - middles[0].x) / length, dy: (middles[1].y - middles[0].y) / length)
            var inside: CGFloat = 0
            var outside = length
            while outside - inside > 0.001 {
                let middle = (inside + outside) / 2
                let point = CGPoint(x: middles[0].x + unit.dx * middle, y: middles[0].y + unit.dy * middle)
                if rings[0].contains(point) { inside = middle } else { outside = middle }
            }
            point = CGPoint(x: middles[0].x + unit.dx * outside, y: middles[0].y + unit.dy * outside)
            direction = unit
        }

        /// The point `depth` metres into the second hall.
        func at(_ depth: CGFloat) -> CGPoint {
            CGPoint(x: point.x + direction.dx * depth, y: point.y + direction.dy * depth)
        }
    }

    private struct Placed {
        let block: String
        /// The hall that the catalog gives the table to.
        let hall: String
        let depth: CGFloat
    }

    private func locate(depth: CGFloat, among placed: [Placed], border: Border) throws -> LocatedMapUser {
        let registration = try XCTUnwrap(TableRegistration.bundled(comiketNo: 109))
        let tables = try placed.enumerated().map { index, item in
            let hall = try XCTUnwrap(registration.halls.first { $0.baseMapHallID == item.hall })
            let center = border.at(item.depth)
                .applying(hall.transform(blockName: item.block, spaceNumber: 1).campusTransform.inverted())
            return CatalogMapTable(
                id: .init(blockID: index + 1, spaceNumber: 1), blockName: item.block,
                origin: CGPoint(x: center.x - 20, y: center.y - 20), orientation: .aLeft,
                hallName: item.hall, hallID: hall.areaID)
        }
        let scene = CatalogMapScene(
            id: .init(day: 1, mapID: 1), name: "East", size: CGSize(width: 4_680, height: 1_760),
            tableSize: CGSize(width: 40, height: 40), tables: tables)
        let registered = RegisteredVenueTables(scene: scene, registration: registration)
        let venue = BigSightVenuePlacement(
            kind: .east123, scene: scene, transform: try XCTUnwrap(registered.mainTransform), registeredTables: registered)
        return try XCTUnwrap(Self.locate(border.at(depth), venues: [venue], halls: halls))
    }

    private func locate(_ point: CGPoint, in campus: BigSightCampusScene) -> LocatedMapUser? {
        Self.locate(point, venues: campus.venues, halls: halls)
    }

    private static func locate(_ point: CGPoint, venues: [BigSightVenuePlacement], halls: VenueHallFootprints) -> LocatedMapUser? {
        WhereAmIResolver.gpsLocatedUser(
            from: WhereAmILocationReading(
                coordinate: BigSightCampusLayout.coordinate(from: point), horizontalAccuracy: 5, timestamp: .now),
            headingDegrees: nil,
            venues: venues.map { WhereAmIVenueOption(displayName: $0.scene.name, placement: $0) },
            shownLevel: 1,
            halls: halls)
    }

    /// The blocks that answer for a hall the catalog does not give them to.
    private static func crossings(_ campus: BigSightCampusScene, halls: VenueHallFootprints) throws -> Set<String> {
        var result: Set<String> = []
        for hall in halls.halls where hall.levels.contains(1) {
            for point in grid(in: hall, step: 8) {
                guard let user = locate(point, venues: campus.venues, halls: halls), user.hallOfFix == hall.id else { continue }
                let venue = try XCTUnwrap(campus.venues.first { $0.scene.id == user.sceneID })
                let registered = try XCTUnwrap(venue.registeredTables)
                let own = registered.baseMapHallIDs[try XCTUnwrap(registered.groupByTable[user.tableID])]
                if own != hall.id { result.insert("\(user.blockName) \(own)>\(hall.id)") }
            }
        }
        return result
    }

    private static func grid(in hall: VenueHallFootprints.Hall, step: CGFloat) -> [CGPoint] {
        let box = hall.ring.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        return stride(from: box.minX + 0.5, to: box.maxX, by: step).flatMap { x in
            stride(from: box.minY + 0.5, to: box.maxY, by: step).map { CGPoint(x: x, y: $0) }
        }
        .filter(hall.contains)
    }

    private static func distance(from point: CGPoint, to table: CatalogMapTable, in venue: BigSightVenuePlacement) -> CGFloat {
        guard let transform = venue.transform(for: table.id) else { return .infinity }
        let rect = CGRect(origin: table.origin, size: venue.scene.tableSize)
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ].map { $0.applying(transform) }
        return PlanarGeometry.contains(corners, point) ? 0 : PlanarGeometry.distance(from: point, toRing: corners)
    }
}
