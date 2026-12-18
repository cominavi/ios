import Foundation
import MapLibre

/// The MapLibre style of the interactive map with the vector venue: a plain
/// street map (OpenStreetMap; `StreetsLight.json` / `StreetsDark.json`) with
/// the venue style (`VenueLight.json` / `VenueDark.json`) on top, and the base
/// map as the `venue-base` source. `Tools/MapPreview/make_styles.py` writes
/// all four files.
///
/// The street map has about a dozen layers and no symbols: the venue's own
/// symbol layers name what the map shows. `venue-site-fill`, an opaque fill
/// above every street layer, covers OpenStreetMap inside the site polygon.
/// MapLibre still draws the streets under it, so a street layer also costs
/// time in a view that shows none of it (cominavi/cominavi#100).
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
    /// The street tiles, the only source that the network serves.
    static let streetSourceID = "openmaptiles"
    static let tablesSourceID = "venue-tables"
    static let spaceNumbersSourceID = "venue-space-numbers"
    static let blockLabelsSourceID = "venue-block-labels"
    static let venueLayerPrefix = "venue-"
    /// The pictograms of the stairs, escalators and elevators
    /// (`VerticalIcons`).
    static let verticalIconLayerID = "venue-vertical"
    /// The layer of the "to 4F" text under each of those pictograms
    /// (`docs/design/map-vector.md`, "Base map classes"): the pictograms'
    /// own layer. The app adds the text to it, because the text depends on
    /// the level, which a style file cannot hold. A badge and its text are
    /// placed or dropped together.
    static let verticalDestinationLayerID = verticalIconLayerID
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
    /// from: `FirstAidIcon.accent`.
    static let firstAidColor = "hsl(144, 100%, 30%)"
    /// The base map facility layers, which hide the facilities in a closed
    /// area. The icons hold their own collision boxes, so a hidden facility
    /// does not keep the place of an open one's label.
    static let facilityLayerIDs: Set<String> = [facilityIconLayerID, "venue-facility-label"]
    /// The base map facilities' icons, one per group (`FacilityIcons`).
    static let facilityIconLayerID = "venue-facility"
    /// The base map's stairs, escalators and elevators, with their "to 2F".
    static let verticalLayerID = "venue-vertical"
    /// The stations' dots and names.
    static let stationLayerIDs: Set<String> = ["venue-station", "venue-station-label"]
    /// The base map layers whose features a tap or a VoiceOver button opens
    /// in the callout: the facility icons, the stairs, escalators and
    /// elevators, and the stations.
    static let calloutLayerIDs: Set<String> = stationLayerIDs.union([facilityIconLayerID, verticalLayerID])

    // MARK: Composition (pure; tested)

    /// The merged style object. `baseMap` must already carry `label`s.
    static func compose(
        streets: [String: Any],
        venue: [String: Any],
        baseMap: [String: Any],
        level: Int,
        day: Int? = nil,
        time: String? = nil
    ) throws -> [String: Any] {
        guard var sources = streets["sources"] as? [String: Any],
            let streetLayers = streets["layers"] as? [[String: Any]]
        else { throw ComposeError.malformedStyle("streets") }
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

        var style = streets
        style["sources"] = sources
        // The style names no sprite: the images are added at run time
        // (`FacilityIcons`). A sprite that fails to load (a weak signal, the
        // sprite server down) fails the whole map in
        // `mapViewDidFailLoadingMap`.
        style["layers"] =
            streetLayers
            + withRuntimeLayers(venueLayers).map {
                LocalCJKBaseline.applied(to: layer(layer: $0, level: level, day: day, time: time))
            }
        return style
    }

    /// The venue layers with the layers whose content the style files cannot
    /// hold: the level-dependent "to 4F" text, the event layer's route
    /// links and hall purposes, and the outline of the open callout's
    /// features.
    static func withRuntimeLayers(_ layers: [[String: Any]]) -> [[String: Any]] {
        withSelectionLayers(withEventLayers(withVerticalDestinationLayer(layers)))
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
                // Clear of the stairs' mark and the route
                // (`EventLayerFeatures.linkPlacement`).
                "text-anchor": ["coalesce", ["get", EventLayerFeatures.linkAnchorProperty], "bottom"],
                "text-offset": ["coalesce", ["get", EventLayerFeatures.linkOffsetProperty], ["literal", [0, -0.6]]] as [Any],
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
    /// filled, and haloed. It keeps the text's opacity (a conditional route
    /// is dimmer) and its place on the left of the route line.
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
        // The route line's `line-offset` (make_styles.py `ROUTE_OFFSET`,
        // -1.75 points at zoom 15.5 to -3.5 at 19) over the icon size.
        layout["icon-offset"] = [0, -2.2]
        layout["icon-rotation-alignment"] = "map"
        layout["icon-keep-upright"] = false
        layout["icon-allow-overlap"] = true
        layout["icon-ignore-placement"] = true
        result["layout"] = layout
        let paint = (layer["paint"] as? [String: Any]) ?? [:]
        var iconPaint: [String: Any] = [
            "icon-color": paint["text-color"] ?? "hsl(145, 63%, 32%)",
            "icon-halo-color": paint["text-halo-color"] ?? "hsl(0, 0%, 100%)",
            "icon-halo-width": 1.5,
        ]
        iconPaint["icon-opacity"] = paint["text-opacity"]
        result["paint"] = iconPaint
        return result
    }

    /// The venue layers with the "to 2F" text added to `venue-vertical`,
    /// under each pictogram, in its colour (`cominavi:textColor`) on the
    /// halo of the facility names. One symbol holds the badge and its text,
    /// so a badge that gives way to another takes its text with it, and no
    /// "to 2F" is left without its badge (#233 review). The text starts 12
    /// points below the badge's centre, clear of the badge's 9-point half;
    /// it is optional, so a badge whose text has no room still shows.
    static func withVerticalDestinationLayer(_ layers: [[String: Any]]) -> [[String: Any]] {
        guard let index = layers.firstIndex(where: { $0["id"] as? String == verticalIconLayerID }) else {
            return layers
        }
        var icon = layers[index]
        let textColor = (icon["metadata"] as? [String: Any])?["cominavi:textColor"]
        let labelPaint = layers.first { $0["id"] as? String == "venue-facility-label" }?["paint"] as? [String: Any]
        var layout = (icon["layout"] as? [String: Any]) ?? [:]
        layout["text-field"] = verticalDestinationText(level: VenueStyleFilter.defaultLevel)
        layout["text-font"] = verticalDestinationFonts
        layout["text-size"] = 10
        layout["text-offset"] = [0, 1.2]
        layout["text-anchor"] = "top"
        layout["text-optional"] = true
        layout["text-rotation-alignment"] = "viewport"
        layout["text-pitch-alignment"] = "viewport"
        icon["layout"] = layout
        var paint = (icon["paint"] as? [String: Any]) ?? [:]
        paint["text-color"] = textColor ?? "hsl(220, 62%, 42%)"
        paint["text-halo-color"] = labelPaint?["text-halo-color"] ?? "hsl(0, 0%, 100%)"
        paint["text-halo-width"] = 1.4
        icon["paint"] = paint
        var result = layers
        result[index] = icon
        return result
    }

    /// The "to 2F" text of `venue-vertical` on `level`: the property
    /// that `VenueLevels.withVerticalDestinations` wrote, or none.
    /// `hiding`: the stairs where a route link names the other level
    /// (`EventLayerFeatures.linkedVerticalIDs`); they keep their pictogram
    /// and draw no text of their own.
    static func verticalDestinationText(level: Int, hiding linkedVerticalIDs: [String] = []) -> [Any] {
        let text: [Any] = ["coalesce", ["get", VenueLevels.destinationProperty(level: level)], ""]
        guard !linkedVerticalIDs.isEmpty else { return text }
        return ["case", ["in", ["get", "id"], ["literal", linkedVerticalIDs]], "", text]
    }

    static let verticalDestinationFonts = ["Americana-Bold"]

    /// The font of the "to 2F" text on `level`, which tests the
    /// local-glyph flag of that level's property, as `LocalCJKBaseline`
    /// gives it at composition. A floor change sets it with the text.
    static func verticalDestinationFont(level: Int, hiding linkedVerticalIDs: [String] = []) -> Any {
        LocalCJKBaseline.textFont(
            verticalDestinationFonts, field: verticalDestinationText(level: level, hiding: linkedVerticalIDs))
            ?? verticalDestinationFonts
    }

    /// A venue layer with its filter for `level`, `day` and `time`.
    static func layer(layer: [String: Any], level: Int, day: Int?, time: String? = nil) -> [String: Any] {
        guard let metadata = layer["metadata"] as? [String: Any] else { return layer }
        var result = layer
        let filter = VenueStyleFilter.filter(metadata: metadata, level: level, day: day, time: time)
        // A selection layer starts with nothing selected.
        result["filter"] = selectionFilter(metadata: metadata, base: filter, selection: Selection()) ?? filter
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
    /// facility layers leave out. `selection`: what the selection layers
    /// outline.
    static func filters(
        venue: [String: Any],
        level: Int,
        day: Int?,
        time: String? = nil,
        hiddenFacilityIDs: [String] = [],
        openPartitions: Set<String> = [],
        selection: Selection = Selection()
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
            return (id, selectionFilter(metadata: metadata, base: filter, selection: selection) ?? filter)
        }
    }

    // MARK: Selection

    /// What the open callout describes (cominavi/cominavi#106 W2.1): the
    /// map outlines these features, so the callout at the bottom says
    /// which place it is about.
    struct Selection: Equatable {
        var eventFeatureIDs: [String] = []
        var facilityIDs: [String] = []

        var isEmpty: Bool { eventFeatureIDs.isEmpty && facilityIDs.isEmpty }
    }

    /// An area, a queue or a route of the event layer: a line along it.
    static let selectionEventLineLayerID = "venue-selection-event-line"
    /// A hall with a purpose: a line along its walls.
    static let selectionHallLayerID = "venue-selection-hall"
    /// An entrance: a ring around its dot.
    static let selectionEntranceLayerID = "venue-selection-entrance"
    /// A base map facility: a ring around its icon.
    static let selectionFacilityLayerID = "venue-selection-facility"
    static let selectionLayerIDs = [
        selectionEventLineLayerID, selectionHallLayerID, selectionEntranceLayerID, selectionFacilityLayerID,
    ]
    /// Which ids a selection layer takes: `event` or `facility`.
    private static let selectionMetadataKey = "cominavi:selection"

    /// The venue layers with the four selection layers. Each is a line or
    /// a circle layer, not a symbol layer, and is hidden while no callout
    /// is open, so it costs the map nothing then; open, it draws one to a
    /// few features. The lines go above the tables and under the routes, so
    /// a selected route keeps its colour inside a wider outline; the rings
    /// go under the dot or the icon they surround.
    static func withSelectionLayers(_ layers: [[String: Any]]) -> [[String: Any]] {
        guard !layers.contains(where: { $0["id"] as? String == selectionEventLineLayerID }) else { return layers }
        let siteFill = layers.first { $0["id"] as? String == "venue-site-fill" }?["paint"] as? [String: Any]
        // The accent colour of the app on the site's light or dark fill.
        let isDark = (siteFill?["fill-color"] as? String).flatMap(hslLightness).map { $0 < 50 } ?? false
        let color = isDark ? "hsl(76, 77%, 46%)" : "hsl(76, 100%, 21%)"
        let routeOffset = layers.first { $0["id"] as? String == "venue-event-route-line" }
            .flatMap { ($0["paint"] as? [String: Any])?["line-offset"] }
        var lineOffset: Any = 0
        if let offset = routeOffset as? [Any], offset.count == 7,
            let low = offset[4] as? Double, let high = offset[6] as? Double
        {
            // A route's line sits beside its centre line; its outline too.
            let isRoute: [Any] = ["==", ["get", "class"], "route"]
            lineOffset = ["interpolate", ["linear"], ["zoom"], offset[3], ["case", isRoute, low, 0], offset[5], ["case", isRoute, high, 0]]
        }
        func ids(_ property: String) -> [Any] { ["in", ["get", property], ["literal", [String]()]] }
        let hidden: [String: Any] = ["visibility": "none", "line-join": "round", "line-cap": "round"]
        let eventLine: [String: Any] = [
            "id": selectionEventLineLayerID,
            "type": "line",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15.5,
            "metadata": [
                "cominavi:filter": ["!=", ["get", "class"], "entrance"],
                "cominavi:level": "on",
                "cominavi:day": true,
                selectionMetadataKey: "event",
            ] as [String: Any],
            "filter": ids(EventLayerFeatures.featureIDProperty),
            "layout": hidden,
            "paint": [
                "line-color": color,
                "line-width": ["interpolate", ["linear"], ["zoom"], 15.5, 5, 19, 11],
                "line-offset": lineOffset,
                "line-opacity": 0.9,
            ] as [String: Any],
        ]
        let hall: [String: Any] = [
            "id": selectionHallLayerID,
            "type": "line",
            "source": EventLayerFeatures.hallUseSourceID,
            "minzoom": 15.5,
            "metadata": [
                "cominavi:filter": ["==", ["get", "class"], "hall"],
                "cominavi:level": "on",
                selectionMetadataKey: "event",
            ] as [String: Any],
            "filter": ids(EventLayerFeatures.featureIDProperty),
            "layout": hidden,
            "paint": [
                "line-color": color,
                "line-width": ["interpolate", ["linear"], ["zoom"], 15.5, 3, 19, 6],
                "line-opacity": 0.9,
            ] as [String: Any],
        ]
        let entrance: [String: Any] = [
            "id": selectionEntranceLayerID,
            "type": "circle",
            "source": EventLayerFeatures.eventSourceID,
            "minzoom": 15,
            "metadata": [
                // A first-aid room's 26 pt icon covers the outline of a
                // small room: its icon point gets the ring too.
                "cominavi:filter": [
                    "match", ["get", "class"], ["entrance", EventLayerFeatures.firstAidLabelClass], true, false,
                ] as [Any],
                "cominavi:level": "on",
                "cominavi:day": true,
                selectionMetadataKey: "event",
            ] as [String: Any],
            "filter": ids(EventLayerFeatures.featureIDProperty),
            "layout": ["visibility": "none"],
            "paint": [
                // 4 pt clear of the entrance dot's 6 pt and of the first-aid
                // icon's 13 pt.
                "circle-radius": ["match", ["get", "class"], EventLayerFeatures.firstAidLabelClass, 17, 12] as [Any],
                "circle-color": "rgba(0, 0, 0, 0)",
                "circle-stroke-color": color,
                "circle-stroke-width": 3,
            ] as [String: Any],
        ]
        let facility: [String: Any] = [
            "id": selectionFacilityLayerID,
            "type": "circle",
            "source": baseSourceID,
            "minzoom": 16.5,
            "metadata": [
                // A stair, escalator or elevator opens the same callout
                // and takes the same ring (cominavi/cominavi#110).
                "cominavi:filter": [
                    "all", ["in", ["get", "class"], ["literal", ["facility", "vertical"]]],
                    ["!=", ["get", "facilityGroup"], "member"],
                ],
                "cominavi:level": "on",
                selectionMetadataKey: "facility",
            ] as [String: Any],
            "filter": ids("id"),
            "layout": ["visibility": "none"],
            "paint": [
                // The icon's plate is 22 pt at 0.75 to 1 times; the ring
                // keeps 4 pt clear of it.
                "circle-radius": ["interpolate", ["linear"], ["zoom"], 16.5, 12.5, 18, 15],
                "circle-color": "rgba(0, 0, 0, 0)",
                "circle-stroke-color": color,
                "circle-stroke-width": 3,
            ] as [String: Any],
        ]
        var result = layers
        func insert(_ layer: [String: Any], before id: String) {
            let index = result.firstIndex { $0["id"] as? String == id } ?? result.endIndex
            result.insert(layer, at: index)
        }
        insert(eventLine, before: "venue-event-route-other-level")
        insert(hall, before: selectionEventLineLayerID)
        insert(entrance, before: "venue-event-entrance")
        insert(facility, before: facilityIconLayerID)
        return result
    }

    /// The filter of a selection layer: its class filter for the level and
    /// day, and the selected ids.
    static func selectionFilter(metadata: [String: Any], base: [Any], selection: Selection) -> [Any]? {
        guard let kind = metadata[selectionMetadataKey] as? String else { return nil }
        let isFacility = kind == "facility"
        let property = isFacility ? "id" : EventLayerFeatures.featureIDProperty
        return base + [["in", ["get", property], ["literal", isFacility ? selection.facilityIDs : selection.eventFeatureIDs]]]
    }

    /// The lightness of an `hsl(h, s%, l%)` colour, in percent.
    static func hslLightness(_ color: String) -> Double? {
        guard color.hasPrefix("hsl("), let last = color.split(separator: ",").last else { return nil }
        return Double(last.trimmingCharacters(in: CharacterSet(charactersIn: " %)")))
    }

    /// Outlines `selection` on a loaded style: sets the selection layers'
    /// filters and shows only the layers that have something to draw. The
    /// other layers keep their filters.
    static func applySelection(
        _ selection: Selection,
        level: Int,
        day: Int?,
        time: String?,
        to style: MLNStyle
    ) {
        for (id, filter) in selectionFilters(selection, level: level, day: day, time: time) {
            guard let layer = style.layer(withIdentifier: id) as? MLNVectorStyleLayer else { continue }
            layer.predicate = NSPredicate(mglJSONObject: filter)
            let isFacility = id == selectionFacilityLayerID
            layer.isVisible = !(isFacility ? selection.facilityIDs.isEmpty : selection.eventFeatureIDs.isEmpty)
        }
    }

    /// The selection layers' filters for `selection` on `level`, `day` and
    /// `time` (pure; tested).
    static func selectionFilters(
        _ selection: Selection, level: Int, day: Int?, time: String?
    ) -> [(id: String, filter: [Any])] {
        withSelectionLayers([]).compactMap { layer in
            guard let id = layer["id"] as? String, let metadata = layer["metadata"] as? [String: Any],
                let filter = selectionFilter(
                    metadata: metadata,
                    base: VenueStyleFilter.filter(metadata: metadata, level: level, day: day, time: time),
                    selection: selection)
            else { return nil }
            return (id, filter)
        }
    }

    // MARK: Bundle

    static func venueStyleName(for appearance: UnifiedMapAppearance) -> String {
        appearance == .dark ? "VenueDark" : "VenueLight"
    }

    static func streetStyleName(for appearance: UnifiedMapAppearance) -> String {
        appearance == .dark ? "StreetsDark" : "StreetsLight"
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
        var streets = try loadStyle(named: streetStyleName(for: appearance), bundle: bundle)
        #if DEBUG
        streets = BlankBasemapForUITesting.streets(streets)
        #endif
        let style = try compose(
            streets: streets,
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
        linkedVerticalIDs: [String] = [],
        openPartitions: Set<String> = [],
        selection: Selection = Selection(),
        to style: MLNStyle,
        bundle: Bundle = .main
    ) {
        let name = venueStyleName(for: .light)
        guard var venue = try? (bundle == .main ? cachedVenueStyle(named: name) : loadStyle(named: name, bundle: bundle))
        else { return }
        venue["layers"] = withRuntimeLayers((venue["layers"] as? [[String: Any]]) ?? [])
        for (id, filter) in filters(
            venue: venue, level: level, day: day, time: time,
            hiddenFacilityIDs: hiddenFacilityIDs, openPartitions: openPartitions, selection: selection)
        {
            guard let layer = style.layer(withIdentifier: id) as? MLNVectorStyleLayer else { continue }
            layer.predicate = NSPredicate(mglJSONObject: filter)
        }
        for id in selectionLayerIDs {
            let ids = id == selectionFacilityLayerID ? selection.facilityIDs : selection.eventFeatureIDs
            style.layer(withIdentifier: id)?.isVisible = !ids.isEmpty
        }
        if let destination = style.layer(withIdentifier: verticalDestinationLayerID) as? MLNSymbolStyleLayer {
            // A stairs under a route link draws no "to 2F" text of its own.
            destination.text = NSExpression(
                mglJSONObject: verticalDestinationText(level: level, hiding: linkedVerticalIDs))
            destination.textFontNames = NSExpression(
                mglJSONObject: verticalDestinationFont(level: level, hiding: linkedVerticalIDs))
        }
    }
}
