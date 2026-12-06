import Foundation
import MapLibre

/// The MapLibre style of the interactive map with the vector venue: the
/// bundled Americana style (OpenStreetMap) with the venue style
/// (`VenueLight.json` / `VenueDark.json`, written by
/// `Tools/MapPreview/make_styles.py`) on top, and the base map as the
/// `venue-base` source.
///
/// Inside the venue nothing from OpenStreetMap shows:
/// - `venue-site-fill`, an opaque fill above every Americana layer, covers
///   OpenStreetMap's fills and lines inside the site polygon;
/// - every Americana symbol layer (labels, POI icons, shields, one-way
///   arrows) takes `["!", ["within", <site>]]`, so a label or icon whose
///   point or whole line lies inside the site is not placed at all. Without
///   it, a POI icon at the venue edge would show cut in half, and a hidden
///   OpenStreetMap label would still take part in collision and could push
///   out our hall names.
enum VectorVenueStyle {
    enum ComposeError: Error, Equatable {
        case missingResource(String)
        case malformedStyle(String)
        case missingSite
    }

    /// Sources the venue style names (`docs/design/map-vector.md`, "Style").
    /// `venue-base` is composed into the style; the map fills the tables
    /// and block labels at run time (`VenueTableFeatures`). The event layer
    /// and hall use come with #83.
    static let baseSourceID = "venue-base"
    static let tablesSourceID = "venue-tables"
    static let blockLabelsSourceID = "venue-block-labels"
    static let venueLayerPrefix = "venue-"
    /// The "to 4F" text beside stairs, escalators and elevators
    /// (`docs/design/map-vector.md`, "Base map classes"). The app adds this
    /// layer after `venue-vertical-letter`: its text depends on the level,
    /// which a style file cannot hold.
    static let verticalDestinationLayerID = "venue-vertical-destination"
    static let verticalLetterLayerID = "venue-vertical-letter"

    // MARK: Composition (pure; tested)

    /// The merged style object. `baseMap` must already carry `label`s.
    static func compose(
        americana: [String: Any],
        venue: [String: Any],
        baseMap: [String: Any],
        level: Int,
        day: Int? = nil
    ) throws -> [String: Any] {
        guard var sources = americana["sources"] as? [String: Any],
            let americanaLayers = americana["layers"] as? [[String: Any]]
        else { throw ComposeError.malformedStyle("Americana") }
        guard let venueSources = venue["sources"] as? [String: Any],
            let venueLayers = venue["layers"] as? [[String: Any]]
        else { throw ComposeError.malformedStyle("venue") }
        guard let site = VenueBaseMap.siteGeometry(in: baseMap) else { throw ComposeError.missingSite }

        for (id, source) in venueSources {
            sources[id] = source
        }
        if var base = sources[baseSourceID] as? [String: Any] {
            base["data"] = baseMap
            sources[baseSourceID] = base
        } else {
            sources[baseSourceID] = ["type": "geojson", "data": baseMap]
        }

        var style = americana
        style["sources"] = sources
        style["layers"] =
            maskingOpenStreetMapSymbols(americanaLayers, site: site)
            + withVerticalDestinationLayer(venueLayers).map { layer(layer: $0, level: level, day: day) }
        return style
    }

    /// The venue layers with `venue-vertical-destination` after the
    /// letters of the stairs, escalators and elevators, in their colour on
    /// the halo of the facility names.
    static func withVerticalDestinationLayer(_ layers: [[String: Any]]) -> [[String: Any]] {
        guard let index = layers.firstIndex(where: { $0["id"] as? String == verticalLetterLayerID }) else {
            return layers
        }
        let letter = layers[index]
        let circlePaint = layers.first { $0["id"] as? String == "venue-vertical" }?["paint"] as? [String: Any]
        let labelPaint = layers.first { $0["id"] as? String == "venue-facility-label" }?["paint"] as? [String: Any]
        let destination: [String: Any] = [
            "id": verticalDestinationLayerID,
            "type": "symbol",
            "source": letter["source"] ?? baseSourceID,
            "minzoom": letter["minzoom"] ?? 16.5,
            "metadata": letter["metadata"] ?? [:],
            "layout": [
                "text-field": verticalDestinationText(level: VenueStyleFilter.defaultLevel),
                "text-font": ["Americana-Bold"],
                "text-size": 10,
                "text-offset": [0, 1.1],
                "text-anchor": "top",
                "text-rotation-alignment": "viewport",
                "text-pitch-alignment": "viewport",
            ] as [String: Any],
            "paint": [
                "text-color": circlePaint?["circle-color"] ?? "hsl(220, 62%, 42%)",
                "text-halo-color": labelPaint?["text-halo-color"] ?? "hsl(0, 0%, 100%)",
                "text-halo-width": 1.4,
            ] as [String: Any],
        ]
        var result = layers
        result.insert(destination, at: index + 1)
        return result
    }

    /// The text of `venue-vertical-destination` on `level`: the property
    /// that `VenueLevels.withVerticalDestinations` wrote, or none.
    static func verticalDestinationText(level: Int) -> [Any] {
        ["coalesce", ["get", VenueLevels.destinationProperty(level: level)], ""]
    }

    /// Americana layers with every symbol layer kept out of the site.
    static func maskingOpenStreetMapSymbols(_ layers: [[String: Any]], site: [String: Any]) -> [[String: Any]] {
        let outsideSite: [Any] = ["!", ["within", site]]
        return layers.map { layer in
            guard layer["type"] as? String == "symbol" else { return layer }
            var masked = layer
            if let filter = layer["filter"] {
                masked["filter"] = ["all", filter, outsideSite]
            } else {
                masked["filter"] = outsideSite
            }
            return masked
        }
    }

    /// A venue layer with its filter for `level` and `day`.
    static func layer(layer: [String: Any], level: Int, day: Int?) -> [String: Any] {
        guard let metadata = layer["metadata"] as? [String: Any] else { return layer }
        var result = layer
        result["filter"] = VenueStyleFilter.filter(metadata: metadata, level: level, day: day)
        // The "to 4F" text is the level's own property, like the filter.
        if layer["id"] as? String == verticalDestinationLayerID, var layout = layer["layout"] as? [String: Any] {
            layout["text-field"] = verticalDestinationText(level: level)
            result["layout"] = layout
        }
        return result
    }

    /// Every venue layer id with its filter for `level` and `day`, for
    /// changing the level of a loaded style without reloading it.
    static func filters(venue: [String: Any], level: Int, day: Int?) -> [(id: String, filter: [Any])] {
        ((venue["layers"] as? [[String: Any]]) ?? []).compactMap { layer in
            guard let id = layer["id"] as? String,
                let metadata = layer["metadata"] as? [String: Any]
            else { return nil }
            return (id, VenueStyleFilter.filter(metadata: metadata, level: level, day: day))
        }
    }

    // MARK: Bundle

    static func venueStyleName(for appearance: UnifiedMapAppearance) -> String {
        appearance == .dark ? "VenueDark" : "VenueLight"
    }

    static func americanaStyleName(for appearance: UnifiedMapAppearance) -> String {
        appearance == .dark ? "AmericanaDark" : "AmericanaLight"
    }

    static func loadStyle(named name: String, bundle: Bundle) throws -> [String: Any] {
        guard let url = BundledMapResource.url(named: name, extension: "json", subdirectory: "MapStyles", bundle: bundle)
        else { throw ComposeError.missingResource("\(name).json") }
        guard let style = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        else { throw ComposeError.malformedStyle(name) }
        return style
    }

    /// The merged style as JSON, for `MLNMapView.styleJSON`.
    static func styleJSON(
        for appearance: UnifiedMapAppearance,
        level: Int,
        language: String = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations),
        bundle: Bundle = .main
    ) throws -> String {
        let style = try compose(
            americana: loadStyle(named: americanaStyleName(for: appearance), bundle: bundle),
            venue: loadStyle(named: venueStyleName(for: appearance), bundle: bundle),
            baseMap: VenueLevels.withVerticalDestinations(
                VenueBaseMap.withLabels(VenueBaseMap.load(bundle: bundle), language: language)
            ),
            level: level
        )
        let data = try JSONSerialization.data(withJSONObject: style)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: MapLibre

    /// Sets the level (and day) filter of every venue layer in a loaded
    /// style. Light and dark have the same layer ids and metadata, so either
    /// venue style gives the filters.
    @MainActor
    static func apply(level: Int, day: Int? = nil, to style: MLNStyle, bundle: Bundle = .main) {
        guard var venue = try? loadStyle(named: venueStyleName(for: .light), bundle: bundle) else { return }
        venue["layers"] = withVerticalDestinationLayer((venue["layers"] as? [[String: Any]]) ?? [])
        for (id, filter) in filters(venue: venue, level: level, day: day) {
            guard let layer = style.layer(withIdentifier: id) as? MLNVectorStyleLayer else { continue }
            layer.predicate = NSPredicate(mglJSONObject: filter)
        }
        if let destination = style.layer(withIdentifier: verticalDestinationLayerID) as? MLNSymbolStyleLayer {
            destination.text = NSExpression(mglJSONObject: verticalDestinationText(level: level))
        }
    }
}
