import XCTest

@testable import ComiNavi

/// The outline of the open callout's features (cominavi/cominavi#106 W2.1).
final class MapSelectionStyleTests: XCTestCase {
    private func json(_ object: Any?) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(object)), as: UTF8.self)
    }

    func testTheSelectionLayersAreHiddenAndSitUnderWhatTheySurround() throws {
        var colors: [String: String] = [:]
        for name in ["VenueLight", "VenueDark"] {
            let venue = try VectorVenueStyle.loadStyle(named: name, bundle: .main)
            let layers = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
            let ids = layers.compactMap { $0["id"] as? String }
            func index(_ id: String) throws -> Int { try XCTUnwrap(ids.firstIndex(of: id), "\(name) \(id)") }
            for id in VectorVenueStyle.selectionLayerIDs {
                let layer = layers[try index(id)]
                XCTAssertNotEqual(layer["type"] as? String, "symbol", "\(name) \(id)")
                XCTAssertEqual((layer["layout"] as? [String: Any])?["visibility"] as? String, "none", "\(name) \(id)")
            }
            // Over the tables and the areas, under the routes, so a route
            // keeps its colour inside the outline.
            let line = try index(VectorVenueStyle.selectionEventLineLayerID)
            XCTAssertGreaterThan(line, try index("venue-table-fill"), name)
            XCTAssertGreaterThan(line, try index("venue-event-area-fill"), name)
            XCTAssertLessThan(line, try index("venue-event-route-line"), name)
            XCTAssertLessThan(try index(VectorVenueStyle.selectionHallLayerID), line, name)
            XCTAssertEqual(try index(VectorVenueStyle.selectionEntranceLayerID) + 1, try index("venue-event-entrance"), name)
            XCTAssertEqual(try index(VectorVenueStyle.selectionFacilityLayerID) + 1, try index("venue-facility"), name)
            // Composing twice adds them once.
            XCTAssertEqual(VectorVenueStyle.withSelectionLayers(layers).count, layers.count, name)
            colors[name] = (layers[line]["paint"] as? [String: Any])?["line-color"] as? String
        }
        // The accent of each appearance: dark on the light map, light on the dark one.
        let light = try XCTUnwrap(colors["VenueLight"].flatMap(VectorVenueStyle.hslLightness))
        let dark = try XCTUnwrap(colors["VenueDark"].flatMap(VectorVenueStyle.hslLightness))
        XCTAssertLessThan(light, dark)
    }

    func testTheFiltersTakeTheSelectedIDsOnTheLevelAndDay() throws {
        let selection = VectorVenueStyle.Selection(eventFeatureIDs: ["area.cosplay-rooftop-d12"], facilityIDs: ["t-1", "t-2"])
        let filters = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.selectionFilters(selection, level: 4, day: 1, time: "12:30")
                .map { ($0.id, $0.filter) })
        XCTAssertEqual(Set(filters.keys), Set(VectorVenueStyle.selectionLayerIDs))
        let line = try json(filters[VectorVenueStyle.selectionEventLineLayerID])
        XCTAssertTrue(line.contains(#"["in",["get","eventFeatureID"],["literal",["area.cosplay-rooftop-d12"]]]"#), line)
        XCTAssertTrue(line.contains(#"["in",4,["get","levels"]]"#), line)
        XCTAssertTrue(line.contains(#"["in",1,["get","days"]]"#), line)
        // A first-aid room's icon point gets a ring: the icon covers a small room's outline.
        let ring = try json(filters[VectorVenueStyle.selectionEntranceLayerID])
        XCTAssertTrue(ring.contains(#"["entrance","firstAidLabel"]"#), ring)
        let facility = try json(filters[VectorVenueStyle.selectionFacilityLayerID])
        XCTAssertTrue(facility.contains(#"["in",["get","id"],["literal",["t-1","t-2"]]]"#), facility)
        XCTAssertFalse(facility.contains("days"), facility)
        // Stairs, escalators and elevators open the callout, so they take the ring too.
        XCTAssertTrue(facility.contains(#"["literal",["facility","vertical"]]"#), facility)

        // The level filters of a loaded style keep the selection.
        let venue = try VectorVenueStyle.loadStyle(named: "VenueLight", bundle: .main)
        var withRuntime = venue
        withRuntime["layers"] = VectorVenueStyle.withRuntimeLayers(try XCTUnwrap(venue["layers"] as? [[String: Any]]))
        let all = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.filters(venue: withRuntime, level: 4, day: 1, selection: selection)
                .map { ($0.id, $0.filter) })
        XCTAssertTrue(try json(all[VectorVenueStyle.selectionHallLayerID]).contains("area.cosplay-rooftop-d12"))
        // With nothing selected, a selection layer matches nothing.
        let none = Dictionary(
            uniqueKeysWithValues: VectorVenueStyle.filters(venue: withRuntime, level: 4, day: 1).map { ($0.id, $0.filter) })
        XCTAssertTrue(try json(none[VectorVenueStyle.selectionEventLineLayerID]).contains(#"["literal",[]]"#))
    }
}
