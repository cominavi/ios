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
    /// `venue-base` is composed into the style; the map fills the tables,
    /// their numbers and the block labels at run time (`VenueTableFeatures`), and the event
    /// layer and hall use from the event layer (`EventLayerFeatures`).
    static let baseSourceID = "venue-base"
    /// Americana's street tiles, the only source that the network serves.
    static let streetSourceID = "openmaptiles"
    static let tablesSourceID = "venue-tables"
    static let spaceNumbersSourceID = "venue-space-numbers"
    static let blockLabelsSourceID = "venue-block-labels"
    static let venueLayerPrefix = "venue-"
    /// The "to 4F" text beside stairs, escalators and elevators
    /// (`docs/design/map-vector.md`, "Base map classes"). The app adds this
    /// layer after `venue-vertical-letter`: its text depends on the level,
    /// which a style file cannot hold.
    static let verticalDestinationLayerID = "venue-vertical-destination"
    static let verticalLetterLayerID = "venue-vertical-letter"
    /// The "to 2F" / "from 1F" text where a route changes level, after the
    /// route arrows (`EventLayerFeatures.routeLinks`).
    static let routeLinkLayerID = "venue-event-route-link"
    static let routeArrowLayerID = "venue-event-route-arrow"
    static let entranceLabelLayerID = "venue-event-entrance-label"
    /// The arrowhead image of the route arrows (`RouteArrowImage`), which
    /// the app adds to the style.
    static let routeArrowImageName = "cominavi-route-arrow"
    /// The purpose of a hall not used by circles, under its name.
    static let hallUseLabelLayerID = "venue-hall-use-label"
    static let hallUseFillLayerID = "venue-hall-use-fill"
    /// A closed area's hatch and its "Closed" label, and the hatch image.
    static let closedFillLayerID = "venue-event-closed-fill"
    static let closedLabelLayerID = "venue-event-closed-label"
    static let closedHatchImageName = "cominavi-closed-hatch"
    /// A first-aid room's icon and name, and the icon image.
    static let firstAidLayerID = "venue-event-first-aid"
    static let firstAidIconName = "cominavi-first-aid"
    /// The first-aid green when a style has no entrance label to take it
    /// from: the raster map's facility marker.
    static let firstAidColor = "hsl(144, 100%, 30%)"
    /// The base map facility layers, which hide the facilities in a closed
    /// area. The icons hold their own collision boxes, so a hidden facility
    /// does not keep the place of an open one's label.
    static let facilityLayerIDs: Set<String> = [facilityIconLayerID, "venue-facility-label"]
    /// The base map facilities' icons, one per group (`FacilityIcons`).
    static let facilityIconLayerID = "venue-facility"

    // MARK: Composition (pure; tested)

    /// The merged style object. `baseMap` must already carry `label`s.
    static func compose(
        americana: [String: Any],
        venue: [String: Any],
        baseMap: [String: Any],
        level: Int,
        day: Int? = nil,
        time: String? = nil
    ) throws -> [String: Any] {
        guard var sources = americana["sources"] as? [String: Any],
            let americanaLayers = americana["layers"] as? [[String: Any]]
        else { throw ComposeError.malformedStyle("Americana") }
        guard let venueSources = venue["sources"] as? [String: Any],
            let venueLayers = venue["layers"] as? [[String: Any]]
        else { throw ComposeError.malformedStyle("venue") }
        guard VenueBaseMap.siteGeometry(in: baseMap) != nil else { throw ComposeError.missingSite }

        for (id, source) in venueSources {
            sources[id] = source
        }
        if var base = sources[baseSourceID] as? [String: Any] {
            base["data"] = LocalCJKBaseline.prepared(baseMap)
            sources[baseSourceID] = base
        } else {
            sources[baseSourceID] = ["type": "geojson", "data": LocalCJKBaseline.prepared(baseMap)]
        }
        // Tiled to the map's deepest zoom: an overzoomed tile scales the
        // closed-area hatch up with the map, to stripes too wide to read.
        if var event = sources[EventLayerFeatures.eventSourceID] as? [String: Any] {
            event["maxzoom"] = 22
            sources[EventLayerFeatures.eventSourceID] = event
        }

        var style = americana
        style["sources"] = sources
        // No layer that the map keeps reads the Americana sprite: its icons
        // are on the symbol layers that `withoutOpenStreetMapSymbols` drops,
        // and the facility icons are added at run time (`FacilityIcons`).
        // A sprite that fails to load (a weak signal, the sprite server
        // down) fails the whole map in `mapViewDidFailLoadingMap`, and the
        // map said the street map was unavailable while it drew it.
        style.removeValue(forKey: "sprite")
        style["layers"] =
            withoutOpenStreetMapSymbols(americanaLayers)
            + withRuntimeLayers(venueLayers).map {
                LocalCJKBaseline.applied(to: layer(layer: $0, level: level, day: day, time: time))
            }
        return style
    }

    /// The venue layers with the layers whose content the style files cannot
    /// hold: the level-dependent "to 4F" text and the event layer's route
    /// links and hall purposes.
    static func withRuntimeLayers(_ layers: [[String: Any]]) -> [[String: Any]] {
        withEventLayers(withVerticalDestinationLayer(layers))
    }

    /// The venue layers with the route arrows drawn as arrowheads, and with
    /// `venue-event-route-link` after them, in their colour, and
    /// `venue-hall-use-label` after it, in the colour of the hall's purpose.
    static func withEventLayers(_ layers: [[String: Any]]) -> [[String: Any]] {
        guard let arrowIndex = layers.firstIndex(where: { $0["id"] as? String == routeArrowLayerID }) else {
            return layers
        }
        let arrowPaint = layers[arrowIndex]["paint"] as? [String: Any]
        var result = layers
        result[arrowIndex] = withArrowheads(layers[arrowIndex])
        if let entranceIndex = result.firstIndex(where: { $0["id"] as? String == entranceLabelLayerID }) {
            result[entranceIndex] = withTickets(result[entranceIndex])
        }
        let labelPaint = layers.first { $0["id"] as? String == "venue-facility-label" }?["paint"] as? [String: Any]
        let fillPaint = layers.first { $0["id"] as? String == hallUseFillLayerID }?["paint"] as? [String: Any]
        let halo = labelPaint?["text-halo-color"] ?? "hsl(0, 0%, 100%)"
        let upright: [String: Any] = [
            "text-font": ["Americana-Bold"],
            "text-rotation-alignment": "viewport",
            "text-pitch-alignment": "viewport",
        ]
        let link: [String: Any] = [
            "id": routeLinkLayerID,
            "type": "symbol",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15.5,
            "metadata": [
                "cominavi:filter": ["==", ["get", "class"], EventLayerFeatures.routeLinkClass],
                "cominavi:level": "on",
                "cominavi:day": true,
            ] as [String: Any],
            "layout": upright.merging([
                "text-field": ["get", "label"],
                "text-size": 12,
                "text-anchor": "bottom",
                "text-offset": [0, -0.6],
                "text-allow-overlap": true,
            ]) { $1 },
            "paint": [
                "text-color": arrowPaint?["text-color"] ?? "hsl(145, 63%, 32%)",
                "text-halo-color": halo,
                "text-halo-width": 1.6,
            ] as [String: Any],
        ]
        let purpose: [String: Any] = [
            "id": hallUseLabelLayerID,
            "type": "symbol",
            "source": EventLayerFeatures.hallUseSourceID,
            "minzoom": 15.5,
            "metadata": [
                "cominavi:filter": ["==", ["get", "class"], EventLayerFeatures.hallUseLabelClass],
                "cominavi:level": "on",
            ] as [String: Any],
            "layout": upright.merging([
                "text-field": ["get", "label"],
                "text-size": 11,
                "text-anchor": "top",
                // Clear of the hall name centred on the same point.
                "text-offset": [0, 1.5],
            ]) { $1 },
            "paint": [
                // The fill's purpose colours, which it draws at 16 % opacity.
                "text-color": fillPaint?["fill-color"] ?? "hsl(220, 18%, 30%)",
                "text-halo-color": halo,
                "text-halo-width": 1.4,
            ] as [String: Any],
        ]
        result.insert(contentsOf: [link, purpose], at: arrowIndex + 1)
        return withClosedAreas(result)
    }

    /// The venue layers with closed areas hatched over the event areas, and
    /// their "Closed" label and name above every other venue label, so a
    /// hall name does not hide it. From z15.5, as the hall purposes: the
    /// hatch tells why a floor has no facilities.
    static func withClosedAreas(_ layers: [[String: Any]]) -> [[String: Any]] {
        guard let areaIndex = layers.firstIndex(where: { $0["id"] as? String == "venue-event-area-outline" }) else {
            return layers
        }
        let labelPaint = layers.first { $0["id"] as? String == "venue-hall-other-level-label" }?["paint"] as? [String: Any]
        // The entrance green of the style, for light and dark alike.
        let green = (layers.first { $0["id"] as? String == "venue-event-entrance-label" }?["paint"]
            as? [String: Any])?["text-color"] ?? firstAidColor
        func metadata(_ filter: [Any]) -> [String: Any] {
            ["cominavi:filter": filter, "cominavi:level": "on", "cominavi:day": true]
        }
        let fill: [String: Any] = [
            "id": closedFillLayerID,
            "type": "fill",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15.5,
            "metadata": metadata([
                "all", ["==", ["get", "class"], "area"], ["==", ["get", "kind"], EventLayerFeatures.closedKind],
            ]),
            "paint": ["fill-pattern": closedHatchImageName] as [String: Any],
        ]
        let label: [String: Any] = [
            "id": closedLabelLayerID,
            "type": "symbol",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15.5,
            "metadata": metadata(["==", ["get", "class"], EventLayerFeatures.closedLabelClass]),
            "layout": [
                "text-field": [
                    "format",
                    ["get", EventLayerFeatures.closedTextProperty], ["font-scale": 1.0] as [String: Any],
                    "\n", [:] as [String: Any],
                    ["get", "label"], ["font-scale": 0.85] as [String: Any],
                ] as [Any],
                "text-font": ["Americana-Bold"],
                "text-size": 12,
                "text-max-width": 10,
                "text-rotation-alignment": "viewport",
                "text-pitch-alignment": "viewport",
            ] as [String: Any],
            "paint": [
                "text-color": labelPaint?["text-color"] ?? "hsl(220, 8%, 44%)",
                "text-halo-color": labelPaint?["text-halo-color"] ?? "hsl(0, 0%, 100%)",
                "text-halo-width": 1.6,
            ] as [String: Any],
        ]
        let firstAid: [String: Any] = [
            "id": firstAidLayerID,
            "type": "symbol",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15.5,
            "metadata": metadata(["==", ["get", "class"], EventLayerFeatures.firstAidLabelClass]),
            "layout": [
                "icon-image": firstAidIconName,
                "icon-allow-overlap": true,
                "text-field": ["get", "label"],
                "text-font": ["Americana-Bold"],
                "text-size": 11,
                "text-max-width": 8,
                "text-anchor": "top",
                "text-offset": [0, 1.3],
                "text-optional": true,
                "text-rotation-alignment": "viewport",
                "text-pitch-alignment": "viewport",
            ] as [String: Any],
            "paint": [
                "text-color": green,
                "text-halo-color": labelPaint?["text-halo-color"] ?? "hsl(0, 0%, 100%)",
                "text-halo-width": 1.6,
            ] as [String: Any],
        ]
        var result = layers.map { withFirstAidColor($0, green) }
        result.insert(fill, at: areaIndex + 1)
        result.append(firstAid)
        result.append(label)
        return result
    }

    /// An event area layer whose colour matches on `kind`, with first-aid
    /// rooms in `green`; other layers as they are.
    static func withFirstAidColor(_ layer: [String: Any], _ green: Any) -> [String: Any] {
        guard layer["source"] as? String == EventLayerFeatures.eventSourceID,
            var paint = layer["paint"] as? [String: Any]
        else { return layer }
        var changed = false
        for key in ["fill-color", "line-color"] {
            guard var match = paint[key] as? [Any], match.count >= 4,
                match.first as? String == "match",
                (match[1] as? [Any]).flatMap({ $0.last as? String }) == "kind",
                !match.contains(where: { $0 as? String == EventLayerFeatures.firstAidKind })
            else { continue }
            match.insert(contentsOf: [EventLayerFeatures.firstAidKind, green], at: match.count - 1)
            paint[key] = match
            changed = true
        }
        guard changed else { return layer }
        var result = layer
        result["paint"] = paint
        return result
    }

    /// The entrance label with the entrance's tickets and entry times under
    /// its name, smaller (`EventLayerFeatures.ticketTextProperty`).
    static func withTickets(_ layer: [String: Any]) -> [String: Any] {
        var result = layer
        var layout = (layer["layout"] as? [String: Any]) ?? [:]
        let name = layout["text-field"] ?? ["get", "label"]
        let tickets = EventLayerFeatures.ticketTextProperty
        layout["text-field"] = [
            "case", ["has", tickets],
            ["format", name, [:] as [String: Any], "\n", [:] as [String: Any], ["get", tickets], ["font-scale": 0.85]],
            name,
        ] as [Any]
        layout["text-max-width"] = 12
        result["layout"] = layout
        return result
    }

    /// The route arrow layer with a filled arrowhead image in place of the
    /// `>` text of the style files. The text, 11 points at zoom 15.5, reads
    /// as a tick at the zoom where routes appear and looks like
    /// OpenStreetMap's one-way arrows beside it; the arrowhead is larger,
    /// filled, and haloed.
    static func withArrowheads(_ layer: [String: Any]) -> [String: Any] {
        var result = layer
        var layout = (layer["layout"] as? [String: Any]) ?? [:]
        for key in layout.keys where key.hasPrefix("text-") {
            layout[key] = nil
        }
        layout["symbol-placement"] = "line"
        layout["symbol-spacing"] = 56
        layout["icon-image"] = routeArrowImageName
        layout["icon-size"] = ["interpolate", ["linear"], ["zoom"], 15.5, 0.9, 17, 1.1, 19, 1.4]
        layout["icon-rotation-alignment"] = "map"
        layout["icon-keep-upright"] = false
        layout["icon-allow-overlap"] = true
        layout["icon-ignore-placement"] = true
        result["layout"] = layout
        let paint = (layer["paint"] as? [String: Any]) ?? [:]
        result["paint"] = [
            "icon-color": paint["text-color"] ?? "hsl(145, 63%, 32%)",
            "icon-halo-color": paint["text-halo-color"] ?? "hsl(0, 0%, 100%)",
            "icon-halo-width": 1.5,
        ] as [String: Any]
        return result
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
                "text-font": verticalDestinationFonts,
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

    static let verticalDestinationFonts = ["Americana-Bold"]

    /// The font of `venue-vertical-destination` on `level`, which tests the
    /// local-glyph flag of that level's property, as `LocalCJKBaseline`
    /// gives it at composition. A floor change sets it with the text.
    static func verticalDestinationFont(level: Int) -> Any {
        LocalCJKBaseline.textFont(verticalDestinationFonts, field: verticalDestinationText(level: level))
            ?? verticalDestinationFonts
    }

    /// Americana layers without its symbol layers: the street map draws no
    /// labels, icons or shields on the New Map; the venue's own symbol
    /// layers name what the map shows. MapLibre 6 dropped the street
    /// map's Japanese labels (a glyph range failed to load), and the owner
    /// chose to keep that look when 7.1 drew them; every symbol on screen
    /// also costs main-thread time in each frame's placement
    /// (cominavi/cominavi#100, finding 3).
    static func withoutOpenStreetMapSymbols(_ layers: [[String: Any]]) -> [[String: Any]] {
        layers.filter { $0["type"] as? String != "symbol" }
    }

    /// A venue layer with its filter for `level`, `day` and `time`.
    static func layer(layer: [String: Any], level: Int, day: Int?, time: String? = nil) -> [String: Any] {
        guard let metadata = layer["metadata"] as? [String: Any] else { return layer }
        var result = layer
        result["filter"] = VenueStyleFilter.filter(metadata: metadata, level: level, day: day, time: time)
        // The "to 4F" text is the level's own property, like the filter.
        if layer["id"] as? String == verticalDestinationLayerID, var layout = layer["layout"] as? [String: Any] {
            layout["text-field"] = verticalDestinationText(level: level)
            result["layout"] = layout
        }
        return result
    }

    /// Every venue layer id with its filter for `level`, `day` and `time`,
    /// for changing the level of a loaded style without reloading it.
    /// `hiddenFacilityIDs`: the facilities in a closed area, which the
    /// facility layers leave out.
    static func filters(
        venue: [String: Any],
        level: Int,
        day: Int?,
        time: String? = nil,
        hiddenFacilityIDs: [String] = [],
        openPartitions: Set<String> = []
    ) -> [(id: String, filter: [Any])] {
        ((venue["layers"] as? [[String: Any]]) ?? []).compactMap { layer in
            guard let id = layer["id"] as? String,
                let metadata = layer["metadata"] as? [String: Any]
            else { return nil }
            var filter = VenueStyleFilter.filter(
                metadata: metadata, level: level, day: day, time: time, openPartitions: openPartitions)
            if facilityLayerIDs.contains(id), !hiddenFacilityIDs.isEmpty {
                // A hidden group leader's open members draw on their own.
                filter = FacilityIcons.filter(filter, showingMembersOf: hiddenFacilityIDs)
                filter.append(["!", ["in", ["get", "id"], ["literal", hiddenFacilityIDs]]])
            }
            return (id, filter)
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
                FacilityIcons.withGroups(
                    VenueBaseMap.withLabels(VenueBaseMap.load(bundle: bundle), language: language))
            ),
            level: level
        )
        let data = try JSONSerialization.data(withJSONObject: style)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Cache

    /// What a composed style depends on.
    private struct StyleKey: Hashable {
        let appearance: UnifiedMapAppearance
        let level: Int
        let language: String
    }

    /// Composing the style reads 2.3 MB of bundled JSON and writes 1.4 MB.
    /// It ran on the main thread each time the map opened or the appearance
    /// changed. The result depends only on the key, so it is kept, and
    /// `prewarm` makes it off the main thread before the map needs it.
    private static let cacheLock = NSCondition()
    nonisolated(unsafe) private static var styleCache: [StyleKey: String] = [:]
    /// Keys being composed: a second caller waits for the first instead of
    /// composing again.
    nonisolated(unsafe) private static var stylesInProgress: Set<StyleKey> = []
    /// Parsed venue styles (53 kB each), which `apply` reads on every level,
    /// day and time change.
    nonisolated(unsafe) private static var venueStyleCache: [String: [String: Any]] = [:]
    /// Light and dark at two levels at most; each style is about 1.4 MB.
    private static let styleCacheLimit = 4

    /// `styleJSON(for:level:language:)` for the main bundle, composed once.
    static func cachedStyleJSON(
        for appearance: UnifiedMapAppearance,
        level: Int,
        language: String = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
    ) throws -> String {
        let key = StyleKey(appearance: appearance, level: level, language: language)
        cacheLock.lock()
        while stylesInProgress.contains(key) { cacheLock.wait() }
        if let json = styleCache[key] {
            cacheLock.unlock()
            return json
        }
        stylesInProgress.insert(key)
        cacheLock.unlock()

        let result = Result { try styleJSON(for: appearance, level: level, language: language, bundle: .main) }

        cacheLock.lock()
        if case .success(let json) = result {
            if styleCache.count >= styleCacheLimit { styleCache.removeAll() }
            styleCache[key] = json
        }
        stylesInProgress.remove(key)
        cacheLock.broadcast()
        cacheLock.unlock()
        return try result.get()
    }

    /// Composes the style for `appearance` on a background thread, so the
    /// map finds it ready when it opens.
    static func prewarm(_ appearance: UnifiedMapAppearance, level: Int = VenueStyleFilter.defaultLevel) {
        let language = VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
        // User-initiated: the map may wait for it.
        Task.detached(priority: .userInitiated) {
            _ = try? cachedStyleJSON(for: appearance, level: level, language: language)
        }
    }

    /// `loadStyle(named:bundle:)` for the main bundle's venue styles, parsed
    /// once.
    static func cachedVenueStyle(named name: String) throws -> [String: Any] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let style = venueStyleCache[name] { return style }
        let style = try loadStyle(named: name, bundle: .main)
        venueStyleCache[name] = style
        return style
    }

    // MARK: MapLibre

    /// Sets the level, day and time filter of every venue layer in a loaded
    /// style. Light and dark have the same layer ids and metadata, so either
    /// venue style gives the filters.
    @MainActor
    static func apply(
        level: Int,
        day: Int? = nil,
        time: String? = nil,
        hiddenFacilityIDs: [String] = [],
        openPartitions: Set<String> = [],
        to style: MLNStyle,
        bundle: Bundle = .main
    ) {
        let name = venueStyleName(for: .light)
        guard var venue = try? (bundle == .main ? cachedVenueStyle(named: name) : loadStyle(named: name, bundle: bundle))
        else { return }
        venue["layers"] = withRuntimeLayers((venue["layers"] as? [[String: Any]]) ?? [])
        for (id, filter) in filters(
            venue: venue, level: level, day: day, time: time,
            hiddenFacilityIDs: hiddenFacilityIDs, openPartitions: openPartitions)
        {
            guard let layer = style.layer(withIdentifier: id) as? MLNVectorStyleLayer else { continue }
            layer.predicate = NSPredicate(mglJSONObject: filter)
        }
        if let destination = style.layer(withIdentifier: verticalDestinationLayerID) as? MLNSymbolStyleLayer {
            destination.text = NSExpression(mglJSONObject: verticalDestinationText(level: level))
            destination.textFontNames = NSExpression(mglJSONObject: verticalDestinationFont(level: level))
        }
    }
}
