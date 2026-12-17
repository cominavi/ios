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

    /// Every stairs, escalator and elevator kind of the base map has a
    /// pictogram in both styles, and each style names only its own.
    func testEveryVerticalKindHasAPictogramInBothStyles() throws {
        let baseMap = try VenueBaseMap.load()
        let kinds = Set(((baseMap["features"] as? [[String: Any]]) ?? []).compactMap { feature -> String? in
            guard let properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "vertical"
            else { return nil }
            return properties["kind"] as? String
        })
        XCTAssertEqual(kinds, ["stairs", "escalator", "elevator"])
        XCTAssertEqual(VerticalIcons.tables.count, 2)
        for dark in [false, true] {
            let style = try VectorVenueStyle.loadStyle(named: dark ? "VenueDark" : "VenueLight", bundle: .main)
            let layer = try XCTUnwrap((style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == VectorVenueStyle.verticalIconLayerID })
            let images = String(decoding: try JSONSerialization.data(withJSONObject: try XCTUnwrap((layer["layout"] as? [String: Any])?["icon-image"])), as: UTF8.self)
            for kind in kinds {
                let name = VerticalIcons.name(kind: kind, dark: dark)
                XCTAssertTrue(images.contains("\"\(name)\""), images)
                XCTAssertFalse(images.contains(VerticalIcons.name(kind: kind, dark: !dark)), images)
                let image = try XCTUnwrap(FacilityIcons.image(named: name), name)
                XCTAssertEqual(image.size, CGSize(width: 18, height: 18))
                XCTAssertTrue(VerticalIcons.names.contains(name))
            }
        }
        XCTAssertNil(VerticalIcons.image(named: "vertical-light-ramp"))
    }

    func testAToiletBlockDrawsOneIconWithItsNamesUnderTheAccessibleToilet() throws {
        func point(_ id: String, _ kind: String, east metres: Double, north: Double = 0, levels: [Int] = [1]) -> [String: Any] {
            // 1 m east is about 1.1e-5 degrees at the venue's latitude, 1 m
            // north about 9e-6.
            [
                "type": "Feature",
                "geometry": ["type": "Point", "coordinates": [139.79 + metres * 1.1e-5, 35.63 + north / 111_320]] as [String: Any],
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
                // 13 m apart north to south: one group.
                point("n-south", "smoking", east: 100),
                point("n-north", "smoking", east: 100, north: 13),
                // 18 m apart across: two.
                point("f-a", "food", east: 200),
                point("f-b", "food", east: 210, north: 15),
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
        XCTAssertEqual(properties["t-men"]?["groupLeader"] as? String, "t-accessible")
        XCTAssertEqual(properties["n-south"]?["facilityGroup"] as? String, "member")
        XCTAssertNil(properties["n-north"]?["facilityGroup"])
        for id in ["f-a", "f-b"] { XCTAssertNil(properties[id]?["facilityGroup"], id) }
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
            // MapLibre draws the higher key on top: the accessible toilet.
            XCTAssertGreaterThan(try XCTUnwrap(key[accessible + 1] as? Double), try XCTUnwrap(key[toilet + 1] as? Double))
            // Above every venue symbol layer, so it is placed first.
            let venueSymbols = layers.enumerated().filter {
                $0.element["type"] as? String == "symbol" && $0.element["source"] as? String == VectorVenueStyle.baseSourceID
            }
            XCTAssertEqual(venueSymbols.last?.offset, index, name)
            // The tap order (`UnifiedMapHostView.hasEventFeatureOverFacilities`):
            // which event layers are drawn over the icons.
            let over = ids[(index + 1)...].filter { $0.hasPrefix("venue-event") && !$0.hasSuffix("-blocker") }
            XCTAssertEqual(Set(over), UnifiedMapHostView.eventLayerIDsOverFacilities, name)
        }
    }

    func testAClosedLeaderLetsItsOpenMembersDraw() throws {
        let style = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        let filters = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.filters(
                venue: style, level: 1, day: 1, hiddenFacilityIDs: ["facility.leader"]
            ).map { ($0.id, String(decoding: try! JSONSerialization.data(withJSONObject: $0.filter), as: UTF8.self)) })
        for id in ["venue-facility", "venue-facility-label"] {
            let filter = try XCTUnwrap(filters[id])
            XCTAssertTrue(
                filter.contains(#"["any",["!=",["get","facilityGroup"],"member"],["in",["get","groupLeader"],["literal",["facility.leader"]]]]"#),
                filter)
            XCTAssertTrue(filter.contains(#"["!",["in",["get","id"],["literal",["facility.leader"]]]]"#), filter)
        }
        // Without hidden facilities, the members stay out.
        let open = try XCTUnwrap(VectorVenueStyle.filters(venue: style, level: 1, day: 1).first { $0.id == "venue-facility" })
        let json = String(decoding: try JSONSerialization.data(withJSONObject: open.filter), as: UTF8.self)
        XCTAssertTrue(json.contains(#"["!=",["get","facilityGroup"],"member"]"#), json)
        XCTAssertFalse(json.contains("groupLeader"), json)
    }
}
