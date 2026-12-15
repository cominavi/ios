import Foundation
import XCTest

@testable import ComiNavi

/// The table sources go to MapLibre as GeoJSON files, so it parses them off
/// the main thread. The files must hold exactly what the shapes held.
final class VenueTableFilesTests: XCTestCase {
    func testTheFilesHoldTheSourcesAndEveryWriteHasNewNames() throws {
        let output = VenueTableFeatures.Output(
            tables: Self.collection(kind: "table", label: nil),
            numbers: Self.collection(kind: "number", label: "07"),
            labels: Self.collection(kind: "hallCode", label: "E1")
        )

        let first = try XCTUnwrap(VenueTableFeatures.writeFiles(output))
        for (url, collection) in [
            (first.tables, output.tables), (first.numbers, output.numbers), (first.labels, output.labels),
        ] {
            let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
            let expected = try JSONSerialization.jsonObject(with: VenueTableFeatures.data(collection)) as? NSDictionary
            XCTAssertEqual(written, expected, url.lastPathComponent)
        }

        let second = try XCTUnwrap(VenueTableFeatures.writeFiles(output))
        XCTAssertNotEqual(first.tables, second.tables, "MapLibre would keep a file it read before under the same URL")
        XCTAssertEqual(first.tables.deletingLastPathComponent(), second.tables.deletingLastPathComponent())
    }

    private static func collection(kind: String, label: String?) -> [String: Any] {
        var properties: [String: Any] = ["kind": kind, "levels": [1]]
        properties["label"] = label
        return [
            "type": "FeatureCollection",
            "features": [
                [
                    "type": "Feature",
                    "geometry": ["type": "Point", "coordinates": [139.7946, 35.6304]],
                    "properties": properties,
                ]
            ],
        ]
    }
}
