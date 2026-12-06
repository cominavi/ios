import XCTest

@testable import ComiNavi

final class FacilityIconsTests: XCTestCase {
    func testEveryBaseMapFacilityKindHasAnIconWithAGlyph() throws {
        let baseMap = try VenueBaseMap.load()
        let kinds = Set(((baseMap["features"] as? [[String: Any]]) ?? []).compactMap { feature -> String? in
            guard let properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "facility",
                let kind = properties["kind"] as? String,
                kind != "station", kind != "stationExit"
            else { return nil }
            return kind
        })
        XCTAssertTrue(kinds.contains("toilet"))
        for kind in kinds {
            let icon = try XCTUnwrap(FacilityIcons.table.kinds[kind], kind)
            XCTAssertNotNil(UIImage(named: icon.image), icon.image)
            let image = try XCTUnwrap(FacilityIcons.image(named: "facility-\(kind)"), kind)
            XCTAssertEqual(image.size, CGSize(width: FacilityIcons.table.size, height: FacilityIcons.table.size))
        }
        XCTAssertNotNil(FacilityIcons.image(named: FacilityIcons.otherName))
        XCTAssertNil(FacilityIcons.image(named: "facility-unknown"))
        XCTAssertNil(FacilityIcons.image(named: "cominavi-first-aid"))
    }

    func testAToiletBlockDrawsOneIconWithItsNamesUnderTheAccessibleToilet() throws {
        func point(_ id: String, _ kind: String, east metres: Double, levels: [Int] = [1]) -> [String: Any] {
            // 1 m east is about 1.1e-5 degrees at the venue's latitude.
            [
                "type": "Feature",
                "geometry": ["type": "Point", "coordinates": [139.79 + metres * 1.1e-5, 35.63]] as [String: Any],
                "properties": ["id": id, "class": "facility", "kind": kind, "levels": levels, "label": id] as [String: Any],
            ]
        }
        let collection: [String: Any] = [
            "type": "FeatureCollection",
            "features": [
                point("t-men", "toilet", east: 0),
                point("t-women", "toilet", east: 8),
                point("t-accessible", "accessibleToilet", east: 16),
                point("food", "food", east: 4),
                point("t-far", "toilet", east: 40),
                point("t-upstairs", "toilet", east: 2, levels: [2]),
                point("station", "station", east: 1),
            ],
        ]
        let grouped = FacilityIcons.withGroups(collection)
        let properties = Dictionary(
            uniqueKeysWithValues: try XCTUnwrap(grouped["features"] as? [[String: Any]]).map {
                let p = $0["properties"] as! [String: Any]
                return (p["id"] as! String, p)
            })
        // A chain of toilets 8 m apart is one group; the accessible toilet
        // leads it and lists every name.
        XCTAssertEqual(properties["t-accessible"]?["groupLabel"] as? String, "t-accessible\nt-men\nt-women")
        XCTAssertNil(properties["t-accessible"]?["facilityGroup"])
        XCTAssertEqual(properties["t-men"]?["facilityGroup"] as? String, "member")
        XCTAssertEqual(properties["t-women"]?["facilityGroup"] as? String, "member")
        // Another kind, another level, a far toilet and a station stay alone.
        for id in ["food", "t-far", "t-upstairs", "station"] {
            XCTAssertNil(properties[id]?["facilityGroup"], id)
            XCTAssertNil(properties[id]?["groupLabel"], id)
        }

        // The bundled map: every group has one leader, and no leader is a
        // plain toilet while its group has an accessible one.
        let bundled = FacilityIcons.withGroups(VenueBaseMap.withLabels(try VenueBaseMap.load(), language: "en"))
        let features = try XCTUnwrap(bundled["features"] as? [[String: Any]]).compactMap { $0["properties"] as? [String: Any] }
        let members = features.filter { $0["facilityGroup"] as? String == "member" }
        let leaders = features.filter { $0["groupLabel"] != nil }
        XCTAssertFalse(members.isEmpty)
        XCTAssertFalse(leaders.isEmpty)
        for leader in leaders where (leader["groupLabel"] as? String)?.contains("Accessible") == true {
            XCTAssertEqual(leader["kind"] as? String, "accessibleToilet", leader["id"] as? String ?? "")
        }
    }

    func testFacilityLayerDrawsOneIconPerGroupAboveTheOtherSymbols() throws {
        for name in ["VenueLight", "VenueDark"] {
            let style = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let layers = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(style["layers"] as? [[String: Any]]))
            let ids = layers.compactMap { $0["id"] as? String }
            let index = try XCTUnwrap(ids.firstIndex(of: "venue-facility"), name)
            let layer = layers[index]
            XCTAssertEqual(layer["type"] as? String, "symbol", name)
            let layout = try XCTUnwrap(layer["layout"] as? [String: Any])
            let image = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(layout["icon-image"])), as: UTF8.self)
            XCTAssertTrue(image.contains(#""toilet","facility-toilet""#), image)
            XCTAssertTrue(image.contains(FacilityIcons.otherName), image)
            XCTAssertEqual(layout["icon-allow-overlap"] as? Bool, true)
            let filter = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(layer["filter"])), as: UTF8.self)
            XCTAssertTrue(filter.contains(#"["!=",["get","facilityGroup"],"member"]"#), filter)
            let key = try XCTUnwrap(layout["symbol-sort-key"] as? [Any])
            let accessible = try XCTUnwrap(key.firstIndex { $0 as? String == "accessibleToilet" })
            let toilet = try XCTUnwrap(key.firstIndex { $0 as? String == "toilet" })
            XCTAssertLessThan(try XCTUnwrap(key[accessible + 1] as? Double), try XCTUnwrap(key[toilet + 1] as? Double))
            // Above every venue symbol layer, so it is placed first.
            let venueSymbols = layers.enumerated().filter {
                $0.element["type"] as? String == "symbol" && $0.element["source"] as? String == VectorVenueStyle.baseSourceID
            }
            XCTAssertEqual(venueSymbols.last?.offset, index, name)
        }
    }
}
