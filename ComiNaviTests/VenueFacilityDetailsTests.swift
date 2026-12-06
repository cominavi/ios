import XCTest

@testable import ComiNavi

final class VenueFacilityDetailsTests: XCTestCase {
    private func point(_ id: String, _ kind: String, east metres: Double, levels: [Int] = [1]) -> [String: Any] {
        [
            "type": "Feature",
            "geometry": ["type": "Point", "coordinates": [139.79 + metres * 1.1e-5, 35.63]] as [String: Any],
            "properties": [
                "id": id, "class": "facility", "kind": kind, "levels": levels,
                "name": ["ja": "トイレ \(id)", "en": "Toilet \(id)"],
                "source": ["kind": "official", "url": "https://www.bigsight.jp/visitor/floor/", "note": "Leader end of the label"],
                "checkedOn": "2026-12-06",
            ] as [String: Any],
        ]
    }

    private var baseMap: [String: VenueFacilityDetails.Facility] {
        VenueFacilityDetails.facilities(in: FacilityIcons.withGroups([
            "type": "FeatureCollection",
            "features": [
                point("t-men", "toilet", east: 0),
                point("t-women", "toilet", east: 8),
                point("t-accessible", "accessibleToilet", east: 16),
                point("food", "food", east: 4),
                point("t-up", "toilet", east: 0, levels: [2]),
            ],
        ]))
    }

    func testATapOnAToiletBlockOpensItsGroupWithTheAccessibleToiletFirst() {
        // The icon is the leader's; a member's id opens the same group.
        XCTAssertEqual(VenueFacilityDetails.groupIDs(of: "t-accessible", in: baseMap), ["t-accessible", "t-men", "t-women"])
        XCTAssertEqual(VenueFacilityDetails.groupIDs(of: "t-men", in: baseMap), ["t-accessible", "t-men", "t-women"])
        XCTAssertEqual(VenueFacilityDetails.groupIDs(of: "food", in: baseMap), ["food"])
        XCTAssertEqual(VenueFacilityDetails.groupIDs(of: "unknown", in: baseMap), [])
    }

    func testTheDetailHasTheNameKindLevelAndSource() throws {
        let details = VenueFacilityDetails.details(
            ids: ["t-accessible", "t-men", "t-up"], level: 1, hidden: ["t-men"], facilities: baseMap,
            language: "ja", locale: Locale(identifier: "en_US"))
        // Not on level 1, or hidden by a closed area: left out.
        XCTAssertEqual(details.map(\.id), ["t-accessible"])
        let detail = try XCTUnwrap(details.first)
        XCTAssertEqual(detail.title, "トイレ t-accessible")
        XCTAssertEqual(detail.kind, VenueFacilityDetails.kindText("accessibleToilet"))
        XCTAssertEqual(detail.when, "1F")
        XCTAssertEqual(detail.source, "bigsight.jp")
        XCTAssertEqual(detail.sourceURL, URL(string: "https://www.bigsight.jp/visitor/floor/"))
        XCTAssertNil(detail.sourceNote)
        XCTAssertEqual(detail.checkedOnText, "Dec 6, 2026")
        XCTAssertTrue(detail.tickets.isEmpty)
    }

    func testEveryBundledFacilityKindHasItsOwnKindText() throws {
        let other = VenueFacilityDetails.kindText("unknown")
        let kinds = Set(VenueFacilityDetails.bundled.values.map(\.kind)).subtracting(["station", "stationExit"])
        XCTAssertFalse(kinds.isEmpty)
        for kind in kinds { XCTAssertNotEqual(VenueFacilityDetails.kindText(kind), other, kind) }
        // The bundled map has groups led by an accessible toilet.
        let leaders = Set(VenueFacilityDetails.bundled.values.compactMap(\.groupLeader))
        let leader = try XCTUnwrap(
            VenueFacilityDetails.bundled.values.first { $0.kind == "accessibleToilet" && leaders.contains($0.id) }?.id)
        let group = VenueFacilityDetails.groupIDs(of: leader)
        XCTAssertEqual(group.first, leader)
        XCTAssertGreaterThan(group.count, 1)
    }
}
