import CoreGraphics
import SpriteKit
import XCTest

@testable import ComiNavi

final class BigSightCampusLayoutTests: XCTestCase {
    func testProjectionKeepsEastRightAndNorthUp() {
        let east = BigSightCampusLayout.project(
            GeographicCoordinate(latitude: 35.6304, longitude: 139.7970)
        )
        let north = BigSightCampusLayout.project(
            GeographicCoordinate(latitude: 35.6314, longitude: 139.7960)
        )

        XCTAssertEqual(east.x, 90.7, accuracy: 1)
        XCTAssertEqual(east.y, 0, accuracy: 0.1)
        XCTAssertEqual(north.x, 0, accuracy: 0.1)
        XCTAssertEqual(north.y, -111.3, accuracy: 1)
    }

    func testGeographicProjectionRoundTripsForBasemapCamera() {
        let coordinate = GeographicCoordinate(latitude: 35.6331039, longitude: 139.7991998)
        let projected = BigSightCampusLayout.project(coordinate)
        let restored = BigSightCampusLayout.coordinate(from: projected)

        XCTAssertEqual(restored.latitude, coordinate.latitude, accuracy: 0.000_000_001)
        XCTAssertEqual(restored.longitude, coordinate.longitude, accuracy: 0.000_000_001)
    }

    func testC108VenuesUseTheirRealGeographicOrdering() throws {
        let campus = try makeCampus()
        let venues = Dictionary(uniqueKeysWithValues: campus.venues.map { ($0.kind, $0) })

        XCTAssertEqual(campus.venues.count, 4)
        XCTAssertGreaterThan(
            try XCTUnwrap(venues[.east7]).center.x, try XCTUnwrap(venues[.east123]).center.x)
        XCTAssertLessThan(
            try XCTUnwrap(venues[.east7]).center.y, try XCTUnwrap(venues[.east123]).center.y)
        XCTAssertGreaterThan(
            try XCTUnwrap(venues[.south]).center.y, try XCTUnwrap(venues[.west]).center.y)
        XCTAssertTrue(campus.venues.allSatisfy { campus.bounds.contains($0.bounds) })
    }

    func testCampusFacilitiesUseUniqueRealCoordinatesAndExpandBounds() throws {
        let campus = try makeCampus()

        XCTAssertEqual(campus.facilities.count, BigSightMapContextCatalog.permanentFacilities.count)
        XCTAssertEqual(Set(campus.facilities.map(\.id)).count, campus.facilities.count)
        XCTAssertTrue(campus.facilities.allSatisfy { campus.bounds.contains($0.center) })
        XCTAssertEqual(
            campus.facilities.first { $0.id == "tokyo-big-sight-station" }?.kind,
            .train
        )
        XCTAssertEqual(
            campus.facilities.first { $0.id == "general-information" }?.kind,
            .information
        )
        XCTAssertNotNil(campus.facilities.first { $0.id == "kokusai-tenjijo-station" })
        XCTAssertNotNil(campus.facilities.first { $0.id == "lawson-kokusai-station" })
        XCTAssertNotNil(campus.facilities.first { $0.id == "big-sight-atm" })
        XCTAssertFalse(campus.facilities.contains { $0.id.hasPrefix("c108-") })
    }

    func testTaxiStandRemainsOutsideTheVenueFootprints() throws {
        let campus = try makeCampus()
        let taxiStand = try XCTUnwrap(
            campus.facilities.first { $0.id == "taxi-stand" }
        )

        XCTAssertFalse(
            campus.venues.contains { $0.contains(campusPoint: taxiStand.center) }
        )
    }

    /// The four C108 halls, placed by the C108 registration.
    private func makeCampus() throws -> BigSightCampusScene {
        let (halls, scenes) = VenueTablePlacementTests.c108Scenes()
        return try XCTUnwrap(
            BigSightCampusLayout.make(
                day: 1, halls: halls, scenes: scenes,
                registration: try XCTUnwrap(TableRegistration.bundled(comiketNo: 108))
            )
        )
    }

}
