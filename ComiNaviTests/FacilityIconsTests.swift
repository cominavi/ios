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

    /// A tap right on a facility icon hits the plate as it is drawn: the
    /// wheelchair half of a two-glyph toilet plate too, and less of each
    /// plate where the layer draws it smaller.
    func testTheDirectHitAreaIsThePlateAsDrawn() throws {
        let table = FacilityIcons.table
        for icon in table.kinds.keys {
            let image = try XCTUnwrap(FacilityIcons.image(named: FacilityIcons.prefix + icon), icon)
            // The renderer rounds the image up to whole pixels.
            XCTAssertEqual(table.plateSize(forIcon: icon).width, image.size.width, accuracy: 0.5, icon)
            XCTAssertEqual(table.plateSize(forIcon: icon).height, image.size.height, accuracy: 0.5, icon)
        }
        XCTAssertEqual(table.plateSize(forIcon: nil), CGSize(width: table.size, height: table.size))
        let wide = table.plateSize(forIcon: "toilet-men-accessible")
        XCTAssertGreaterThan(wide.width, table.size * 1.5)

        XCTAssertEqual(table.iconScale(atZoom: 15), 0.75, accuracy: 0.001)
        XCTAssertEqual(table.iconScale(atZoom: 16.5), 0.75, accuracy: 0.001)
        XCTAssertEqual(table.iconScale(atZoom: 17.25), 0.875, accuracy: 0.001)
        XCTAssertEqual(table.iconScale(atZoom: 18), 1, accuracy: 0.001)
        XCTAssertEqual(table.iconScale(atZoom: 20), 1, accuracy: 0.001)

        let center = CGPoint(x: 100, y: 100)
        // On the wheelchair, 15 pt right of the centre, at zoom 18.
        let wheelchair = CGPoint(x: 115, y: 100)
        XCTAssertTrue(table.plateContains(wheelchair, center: center, icon: "toilet-men-accessible", zoom: 18))
        XCTAssertTrue(table.plateContains(wheelchair, center: center, icon: "toilet-accessible", zoom: 18))
        XCTAssertFalse(table.plateContains(wheelchair, center: center, icon: "toilet-men", zoom: 18))
        XCTAssertFalse(table.plateContains(wheelchair, center: center, icon: "food", zoom: 18))
        // Past the right edge of the wide plate.
        let edge = wide.width / 2
        XCTAssertFalse(
            table.plateContains(CGPoint(x: 100 + edge + 1, y: 100), center: center, icon: "toilet-men-accessible", zoom: 18))
        // At zoom 16.5 the plate is drawn at 0.75.
        XCTAssertFalse(
            table.plateContains(CGPoint(x: 100 + edge - 1, y: 100), center: center, icon: "toilet-men-accessible", zoom: 16.5))
        XCTAssertTrue(
            table.plateContains(CGPoint(x: 100 + edge * 0.75 - 1, y: 100), center: center, icon: "toilet-men-accessible", zoom: 16.5))
        // Above and below, the plate is one side high.
        XCTAssertFalse(table.plateContains(CGPoint(x: 100, y: 100 + table.size / 2 + 1), center: center, icon: "toilet-men-accessible", zoom: 18))
    }

    func testIconSizeStopsReadTheLayerValue() {
        let stops = FacilityIcons.iconSizeStops(["interpolate", ["linear"], ["zoom"], 16.5, 0.75, 18.0, 1.0] as [Any])
        XCTAssertEqual(stops.map(\.zoom), [16.5, 18])
        XCTAssertEqual(stops.map(\.scale), [0.75, 1])
        XCTAssertEqual(FacilityIcons.iconSizeStops(0.5).map(\.scale), [0.5])
        XCTAssertTrue(FacilityIcons.iconSizeStops(["step", ["zoom"], 1.0, 17.0, 2.0] as [Any]).isEmpty)
        XCTAssertTrue(FacilityIcons.iconSizeStops(nil).isEmpty)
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

    /// A toilet block shows its rooms as its icon, not as its name
    /// (cominavi/cominavi#104 item W1.7).
    func testAToiletDrawsItsRoomsAsItsIconAndNoName() throws {
        func toilet(_ rooms: String?) -> [String: Any] {
            var properties: [String: Any] = ["kind": "toilet"]
            properties["toilet"] = rooms
            return properties
        }
        let accessible: [String: Any] = ["kind": "accessibleToilet"]
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet("men")]), "toilet-men")
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet("women")]), "toilet-women")
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet("men"), toilet("women")]), "toilet")
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet("both")]), "toilet")
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet(nil)]), "toilet")
        XCTAssertEqual(FacilityIcons.toiletIcon([toilet("women"), accessible]), "toilet-women-accessible")
        XCTAssertEqual(FacilityIcons.toiletIcon([accessible, toilet("men"), toilet("women")]), "toilet-accessible")
        XCTAssertEqual(FacilityIcons.toiletIcon([accessible]), "accessibleToilet")
        XCTAssertNil(FacilityIcons.toiletIcon([["kind": "food"]]))

        // Every toilet of the bundled map has an icon with an image; a
        // leader's icon covers its whole group.
        let bundled = FacilityIcons.withGroups(VenueBaseMap.withLabels(try VenueBaseMap.load(), language: "en"))
        let features = try XCTUnwrap(bundled["features"] as? [[String: Any]]).compactMap { $0["properties"] as? [String: Any] }
        let toilets = features.filter { ["toilet", "accessibleToilet"].contains($0["kind"] as? String) }
        XCTAssertFalse(toilets.isEmpty)
        var icons: Set<String> = []
        for properties in toilets {
            let icon = try XCTUnwrap(properties["facilityIcon"] as? String, properties["id"] as? String ?? "")
            icons.insert(icon)
            let image = try XCTUnwrap(FacilityIcons.image(named: FacilityIcons.prefix + icon), icon)
            XCTAssertEqual(image.size.height, FacilityIcons.table.size)
            XCTAssertEqual(image.size.width > FacilityIcons.table.size, icon.hasSuffix("-accessible"), icon)
        }
        XCTAssertTrue(icons.isSuperset(of: ["toilet-men", "toilet-women", "toilet-accessible"]), "\(icons)")
        let byID = Dictionary(uniqueKeysWithValues: features.compactMap { p in (p["id"] as? String).map { ($0, p) } })
        for leader in toilets where leader["groupLabel"] != nil {
            let id = try XCTUnwrap(leader["id"] as? String)
            let group = [leader] + toilets.filter { $0["groupLeader"] as? String == id }
            XCTAssertEqual(leader["facilityIcon"] as? String, FacilityIcons.toiletIcon(group), id)
        }
        XCTAssertNotNil(byID["facility.toilet-garden"])

        for name in ["VenueLight", "VenueDark"] {
            let style = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
            let label = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-facility-label" })
            let filter = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(label["filter"])), as: UTF8.self)
            XCTAssertTrue(filter.contains(#"["match",["get","kind"],["toilet","accessibleToilet"],false,true]"#), filter)
            let icon = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-facility" })
            let image = String(
                decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap((icon["layout"] as? [String: Any])?["icon-image"])),
                as: UTF8.self)
            XCTAssertTrue(image.hasPrefix(#"["match",["coalesce",["get","facilityIcon"],["get","kind"]]"#), image)
        }
    }

    /// A doorway is a gap in its wall from zoom 18, turned along the wall,
    /// not an orange dot (cominavi/cominavi#104 item W1.8).
    func testADoorwayIsAGapInItsWall() throws {
        let doorways = try XCTUnwrap(VenueBaseMap.load()["features"] as? [[String: Any]])
            .compactMap { $0["properties"] as? [String: Any] }
            .filter { $0["class"] as? String == "doorway" }
        XCTAssertFalse(doorways.isEmpty)
        for doorway in doorways {
            let bearing = try XCTUnwrap(doorway["wallBearing"] as? Int, doorway["id"] as? String ?? "")
            XCTAssertTrue((0..<180).contains(bearing))
        }
        XCTAssertEqual(DoorwayIcon.tables.count, 2)
        for (name, theme) in [("VenueLight", "light"), ("VenueDark", "dark")] {
            let style = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
            let layer = try XCTUnwrap(layers.first { $0["id"] as? String == "venue-doorway" })
            XCTAssertEqual(layer["type"] as? String, "symbol")
            XCTAssertEqual(layer["minzoom"] as? Double, 18)
            let layout = try XCTUnwrap(layer["layout"] as? [String: Any])
            XCTAssertEqual(layout["icon-image"] as? String, "doorway-\(theme)")
            XCTAssertEqual(layout["icon-rotation-alignment"] as? String, "map")
            let image = try XCTUnwrap(FacilityIcons.image(named: "doorway-\(theme)"))
            XCTAssertGreaterThan(image.size.width, image.size.height)
            XCTAssertTrue(DoorwayIcon.names.contains("doorway-\(theme)"))
            // Under the routes that pass through it.
            let ids = layers.compactMap { $0["id"] as? String }
            XCTAssertLessThan(try XCTUnwrap(ids.firstIndex(of: "venue-doorway")), try XCTUnwrap(ids.firstIndex(of: "venue-event-route-line")))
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
