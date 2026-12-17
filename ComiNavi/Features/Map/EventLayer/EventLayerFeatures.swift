import Foundation

/// The run-time sources of the event layer (`docs/design/map-vector.md`,
/// "Style"): `venue-event`, the file's features with a flat `label`, and
/// `venue-hall-use`, the base map halls joined with the selected day's
/// `hallUse` features.
///
/// Every feature carries `eventFeatureID`, the event layer `id` that a tap
/// on it opens.
enum EventLayerFeatures {
    static let eventSourceID = "venue-event"
    static let hallUseSourceID = "venue-hall-use"
    static let featureIDProperty = "eventFeatureID"
    /// An entrance's tickets with their entry times, one per line, which the
    /// entrance label draws under the name (`VectorVenueStyle`).
    static let ticketTextProperty = "ticketText"
    /// The class of the "Stairs to 2F" / "Stairs from 1F" points of a route
    /// that changes level, made here from `continuesTo` and `via`.
    static let routeLinkClass = "routeLink"
    /// A route link's other level, where a tap on it takes the map, and the
    /// route segment there, whose detail the tap opens.
    static let linkLevelProperty = "linkLevel"
    static let linkFeatureIDProperty = "linkFeatureID"
    /// Where a route link's text sits around its point (`text-anchor` and
    /// `text-offset`), clear of the stairs' own mark and of the route
    /// (`linkPlacement`).
    static let linkAnchorProperty = "linkAnchor"
    static let linkOffsetProperty = "linkOffset"
    /// The class of the purpose text beside a hall name.
    static let hallUseLabelClass = "hallUseLabel"
    /// A feature's `shortName` in the app's language, which the map draws
    /// without a tap: along a route (`venue-event-route-label`), and on a
    /// point of class `areaLabel` inside an area (`venue-event-area-label`).
    static let shortLabelProperty = "shortLabel"
    static let areaLabelClass = "areaLabel"

    // MARK: venue-event

    /// The `venue-event` collection: every feature with geometry, with its
    /// `label`, and one "to 2F" point on the level a route segment leaves
    /// and one "from 1F" point on the level the next segment runs on.
    static func eventCollection(
        layer: EventLayer,
        data: [String: Any],
        baseMap: [String: Any],
        language: String
    ) -> [String: Any] {
        let items = (data["features"] as? [[String: Any]]) ?? []
        var features: [[String: Any]] = []
        for item in items {
            guard var properties = item["properties"] as? [String: Any],
                let id = properties["id"] as? String,
                let feature = layer.feature(id: id),
                feature.featureClass != .hallUse,
                item["geometry"] is [String: Any]
            else { continue }
            properties[featureIDProperty] = id
            if let label = feature.name.flatMap({ VenueBaseMap.label(for: $0, language: language) }) {
                properties["label"] = VenueBaseMap.mapLabel(label)
            }
            let shortLabel = feature.shortName.flatMap { VenueBaseMap.label(for: $0, language: language) }
            properties[shortLabelProperty] = shortLabel
            let tickets = ticketLines(feature.tickets, layer: layer, language: language)
            if feature.featureClass == .entrance, !tickets.isEmpty {
                properties[ticketTextProperty] = tickets.joined(separator: "\n")
            }
            var copy = item
            copy["properties"] = properties
            features.append(copy)
            // One label point per closed area, first-aid room and area with
            // a short name: MapLibre labels each tile-clipped piece of a
            // polygon on its own.
            let hasAreaLabel = feature.featureClass == .area && shortLabel != nil
            if feature.isClosedArea || feature.isFirstAid || hasAreaLabel,
                let rings = (item["geometry"] as? [String: Any])?["coordinates"] as? [[[Double]]],
                let point = labelPoint(rings)
            {
                var label = properties
                if feature.isClosedArea {
                    label["class"] = closedLabelClass
                    label[closedTextProperty] = closedText
                } else if feature.isFirstAid {
                    label["class"] = firstAidLabelClass
                } else {
                    label["class"] = areaLabelClass
                }
                features.append([
                    "type": "Feature",
                    "geometry": ["type": "Point", "coordinates": point] as [String: Any],
                    "properties": label,
                ])
            }
        }
        features += routeLinks(layer: layer, data: data, baseMap: baseMap)
        return ["type": "FeatureCollection", "features": features]
    }

    /// "Early Entry (East) 10:30" for each ticket id.
    static func ticketLines(_ ids: [String], layer: EventLayer, language: String) -> [String] {
        ids.compactMap { id in
            guard let ticket = layer.ticket(id: id) else { return nil }
            let name = ticket.name.flatMap { VenueBaseMap.label(for: $0, language: language) } ?? id
            return [name, ticket.entryTime].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// The "Stairs to 2F" and "Stairs from 1F" points of the routes that
    /// change level: one mark where the route meets the stairs on each
    /// level, the landing of that level when the base map gives one.
    static func routeLinks(layer: EventLayer, data: [String: Any], baseMap: [String: Any]) -> [[String: Any]] {
        let coordinates = lineCoordinates(in: data)
        let verticals = verticalPlaces(in: baseMap)
        var links: [String: [String: Any]] = [:]
        var order: [String] = []

        func add(
            key: String, point: [Double]?, level: Int, days: [Int], from: String?, until: String?, text: String?,
            routeID: String, linkLevel: Int, linkFeatureID: String, away: [[Double]]
        ) {
            guard let point, let text else { return }
            if var existing = links[key] {
                // Two segments that meet at the same stairs share one mark.
                var properties = existing["properties"] as? [String: Any] ?? [:]
                let union = Set((properties["days"] as? [Int]) ?? []).union(days)
                properties["days"] = union.sorted()
                if properties["from"] as? String != from { properties["from"] = nil }
                if properties["until"] as? String != until { properties["until"] = nil }
                existing["properties"] = properties
                links[key] = existing
                return
            }
            var properties: [String: Any] = [
                "id": key,
                "class": routeLinkClass,
                "levels": [level],
                "days": days,
                "label": text,
                featureIDProperty: routeID,
                linkLevelProperty: linkLevel,
                linkFeatureIDProperty: linkFeatureID,
            ]
            let placement = linkPlacement(at: point, awayFrom: away)
            properties[linkAnchorProperty] = placement.anchor
            properties[linkOffsetProperty] = placement.offset
            properties["from"] = from
            properties["until"] = until
            links[key] = [
                "type": "Feature",
                "geometry": ["type": "Point", "coordinates": point],
                "properties": properties,
            ]
            order.append(key)
        }

        for segment in layer.features where segment.featureClass == .route {
            guard let nextID = segment.continuesTo,
                let next = layer.feature(id: nextID),
                let level = segment.levels.first,
                let nextLevel = next.levels.first,
                level != nextLevel
            else { continue }
            let via = segment.via.flatMap { verticals[$0] }
            add(
                key: "link.\(segment.via ?? segment.id).to-\(nextLevel).on-\(level)",
                point: via?.point(on: level) ?? coordinates[segment.id]?.last,
                level: level,
                days: segment.days,
                from: segment.from,
                until: segment.until,
                text: linkText(kind: via?.kind, to: nextLevel)
                    ?? VenueLevels.destinationText(on: level, levels: [level, nextLevel]),
                routeID: segment.id,
                linkLevel: nextLevel,
                linkFeatureID: next.id,
                away: [via?.point, coordinates[segment.id].flatMap { $0.count > 1 ? $0[$0.count - 2] : nil }]
                    .compactMap { $0 }
            )
            add(
                key: "link.\(segment.via ?? next.id).from-\(level).on-\(nextLevel)",
                point: via?.point(on: nextLevel) ?? coordinates[next.id]?.first,
                level: nextLevel,
                days: next.days,
                from: next.from,
                until: next.until,
                text: linkText(kind: via?.kind, from: level) ?? originText(level: level),
                routeID: next.id,
                linkLevel: level,
                linkFeatureID: segment.id,
                away: [via?.point, coordinates[next.id].flatMap { $0.count > 1 ? $0[1] : nil }].compactMap { $0 }
            )
        }
        return order.compactMap { links[$0] }
    }

    /// Where a route link's text goes around `point`: over it, unless the
    /// stairs' own mark or the route's first leg lies that way (`away`,
    /// the points to keep clear of); then the side furthest from both.
    static func linkPlacement(at point: [Double], awayFrom away: [[Double]]) -> (anchor: String, offset: [Double]) {
        // East and north, the anchor that puts the text that way, its offset in ems.
        let sides: [(east: Double, north: Double, anchor: String, offset: [Double])] = [
            (0, 1, "bottom", [0, -0.6]),
            (1, 1, "bottom-left", [0.4, -0.4]),
            (-1, 1, "bottom-right", [-0.4, -0.4]),
            (1, -1, "top-left", [0.4, 0.4]),
            (-1, -1, "top-right", [-0.4, 0.4]),
            (0, -1, "top", [0, 0.6]),
        ]
        guard point.count >= 2 else { return (sides[0].anchor, sides[0].offset) }
        let scale = cos(point[1] * .pi / 180)
        let blocked = away.compactMap { other -> Double? in
            guard other.count >= 2 else { return nil }
            let east = (other[0] - point[0]) * scale, north = other[1] - point[1]
            return east == 0 && north == 0 ? nil : atan2(north, east)
        }
        func clearance(_ side: (east: Double, north: Double, anchor: String, offset: [Double])) -> Double {
            let angle = atan2(side.north, side.east)
            return blocked.map { abs(remainder(angle - $0, 2 * .pi)) }.min() ?? .pi
        }
        // Over the point while nothing is within 60° of it; else the clearest side.
        let best = clearance(sides[0]) >= .pi / 3 ? sides[0] : sides.max { clearance($0) < clearance($1) } ?? sides[0]
        return (best.anchor, best.offset)
    }

    /// The base map stairs, escalators and elevators that the event
    /// layer's routes on `level` change level by on `day` (nil: any day).
    /// Their route link names their other level, so their own "to 2F" text
    /// would only repeat it (`VectorVenueStyle.filters`).
    static func linkedVerticalIDs(layer: EventLayer, level: Int, day: Int?) -> [String] {
        var ids: Set<String> = []
        for segment in layer.features where segment.featureClass == .route {
            guard let via = segment.via,
                let nextID = segment.continuesTo,
                let next = layer.feature(id: nextID),
                let segmentLevel = segment.levels.first,
                let nextLevel = next.levels.first,
                segmentLevel != nextLevel
            else { continue }
            let onLevel = [(segmentLevel, segment.days), (nextLevel, next.days)].contains { linkLevel, days in
                linkLevel == level && (day.map { days.contains($0) } ?? true)
            }
            if onLevel { ids.insert(via) }
        }
        return ids.sorted()
    }

    /// "Stairs to 2F", where a route goes on by stairs, an escalator or an
    /// elevator to another level; nil for another kind.
    static func linkText(kind: String?, to level: Int) -> String? {
        let name = VenueLevels.name(level)
        switch kind {
        case "stairs":
            return String(
                localized: "Stairs to \(name)",
                comment: "On the map where an entry route goes on up or down stairs to another floor, e.g. Stairs to 2F")
        case "escalator":
            return String(
                localized: "Escalator to \(name)",
                comment: "On the map where an entry route goes on by an escalator to another floor, e.g. Escalator to 2F")
        case "elevator":
            return String(
                localized: "Elevator to \(name)",
                comment: "On the map where an entry route goes on by an elevator to another floor, e.g. Elevator to 2F")
        default:
            return nil
        }
    }

    /// "Stairs from 1F", where a route arrives from another level by stairs,
    /// an escalator or an elevator; nil for another kind.
    static func linkText(kind: String?, from level: Int) -> String? {
        let name = VenueLevels.name(level)
        switch kind {
        case "stairs":
            return String(
                localized: "Stairs from \(name)",
                comment: "On the map where an entry route arrives by stairs from another floor, e.g. Stairs from 1F")
        case "escalator":
            return String(
                localized: "Escalator from \(name)",
                comment: "On the map where an entry route arrives by an escalator from another floor, e.g. Escalator from 1F")
        case "elevator":
            return String(
                localized: "Elevator from \(name)",
                comment: "On the map where an entry route arrives by an elevator from another floor, e.g. Elevator from 1F")
        default:
            return nil
        }
    }

    /// "from 1F", beside the start of a route segment that continues one on
    /// another level, when its stairs are not on the base map.
    static func originText(level: Int) -> String {
        let name = VenueLevels.name(level)
        return String(
            localized: "from \(name)",
            comment: "On the map where an entry route arrives from another floor by stairs or an escalator, e.g. from 1F"
        )
    }

    // MARK: venue-hall-use

    /// The `venue-hall-use` collection for an event day: each base map hall
    /// with a `hallUse` on that day (and, with `time`, in its window) and its
    /// `purpose`, and a point under the hall's name with the purpose text for
    /// halls not used by circles.
    static func hallUseCollection(
        layer: EventLayer,
        baseMap: [String: Any],
        day: Int?,
        time: String?,
        language: String
    ) -> [String: Any] {
        let baseFeatures = (baseMap["features"] as? [[String: Any]]) ?? []
        var halls: [String: [String: Any]] = [:]
        var labelPoints: [String: Any] = [:]
        for item in baseFeatures {
            guard let properties = item["properties"] as? [String: Any] else { continue }
            if properties["class"] as? String == "hall", let id = properties["id"] as? String {
                halls[id] = item
            } else if properties["class"] as? String == "label", let hall = properties["labelFor"] as? String {
                labelPoints[hall] = item["geometry"]
            }
        }

        var features: [[String: Any]] = []
        for use in layer.features where use.featureClass == .hallUse {
            guard let hallID = use.hall, let hall = halls[hallID], let purpose = use.purpose,
                isDrawn(use, day: day, time: time)
            else { continue }
            var properties = (hall["properties"] as? [String: Any]) ?? [:]
            properties["purpose"] = purpose
            properties[featureIDProperty] = use.id
            properties["label"] = nil
            properties["name"] = nil
            features.append(["type": "Feature", "geometry": hall["geometry"] ?? NSNull(), "properties": properties])

            if purpose != "circles", let point = labelPoints[hallID] {
                features.append([
                    "type": "Feature",
                    "geometry": point,
                    "properties": [
                        "id": "\(use.id).label",
                        "class": hallUseLabelClass,
                        "levels": properties["levels"] ?? use.levels,
                        "purpose": purpose,
                        "label": purposeText(purpose, name: use.name, language: language),
                        featureIDProperty: use.id,
                    ] as [String: Any],
                ])
            }
        }
        return ["type": "FeatureCollection", "features": features]
    }

    // MARK: Closed areas

    /// The `kind` of an area that the venue closes for the event.
    static let closedKind = "closed"
    /// "Closed" over a closed area's name (`venue-event-closed-label`), on
    /// a point of class `closedLabel` inside the area.
    static let closedTextProperty = "closedText"
    static let closedLabelClass = "closedLabel"

    /// The `kind` of a first-aid room that the organizer opens for the
    /// event, and the class of its icon point (`venue-event-first-aid`).
    static let firstAidKind = "firstAid"
    static let firstAidLabelClass = "firstAidLabel"
    static var closedText: String {
        String(localized: "Closed", comment: "On the event map: over the name of a part of the venue that is closed for the event")
    }

    /// The ids of the base map facilities on `level` that the map hides on
    /// `day` at `time`:
    /// - each facility whose point lies in a closed area that the map shows
    ///   on `level`: a toilet in a closed upper floor cannot be used;
    /// - the venue's own first-aid rooms on a day with first-aid rooms in
    ///   the layer: the organizer staffs only its own rooms (C109: not the room
    ///   by East Hall 4), and two first-aid marks would send people to the
    ///   wrong one.
    static func closedFacilityIDs(
        layer: EventLayer,
        data: [String: Any],
        baseMap: [String: Any],
        level: Int,
        day: Int?,
        time: String?
    ) -> [String] {
        let polygons = polygonCoordinates(in: data)
        let areas = layer.features
            .filter { $0.isClosedArea && isShown($0, level: level, day: day, time: time) }
            .compactMap { polygons[$0.id] }
        // On the room's days, all day: the venue's room is not staffed
        // before or after the organizer's hours either.
        let replacesFirstAid = layer.features.contains { $0.isFirstAid && isDrawn($0, day: day, time: nil) }
        guard !areas.isEmpty || replacesFirstAid else { return [] }
        var ids: [String] = []
        for item in (baseMap["features"] as? [[String: Any]]) ?? [] {
            guard let properties = item["properties"] as? [String: Any],
                properties["class"] as? String == "facility",
                let id = properties["id"] as? String,
                (properties["levels"] as? [Int])?.contains(level) == true,
                let geometry = item["geometry"] as? [String: Any],
                geometry["type"] as? String == "Point",
                let point = geometry["coordinates"] as? [Double], point.count >= 2
            else { continue }
            if replacesFirstAid, properties["kind"] as? String == firstAidKind {
                ids.append(id)
            } else if areas.contains(where: { polygon($0, contains: point) }) {
                ids.append(id)
            }
        }
        return ids
    }

    /// A point inside the polygon for its label: the centroid of the outer
    /// ring when it lies inside, or else the middle of the widest filled
    /// span (outside the holes) through the ring's middle latitude.
    static func labelPoint(_ rings: [[[Double]]]) -> [Double]? {
        guard let outer = rings.first, outer.count >= 4, outer.allSatisfy({ $0.count >= 2 }) else { return nil }
        var area = 0.0
        var cx = 0.0
        var cy = 0.0
        for i in 0..<(outer.count - 1) {
            let (a, b) = (outer[i], outer[i + 1])
            let cross = a[0] * b[1] - b[0] * a[1]
            area += cross
            cx += (a[0] + b[0]) * cross
            cy += (a[1] + b[1]) * cross
        }
        if area != 0 {
            let centroid = [cx / (3 * area), cy / (3 * area)]
            if polygon(rings, contains: centroid) { return centroid }
        }
        let latitudes = outer.map { $0[1] }
        let y = (latitudes.min()! + latitudes.max()!) / 2
        var crossings: [Double] = []
        for ring in rings where ring.allSatisfy({ $0.count >= 2 }) {
            for i in 0..<max(0, ring.count - 1) {
                let (a, b) = (ring[i], ring[i + 1])
                if (a[1] > y) != (b[1] > y) {
                    crossings.append(a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1]))
                }
            }
        }
        crossings.sort()
        let spans = stride(from: 0, to: crossings.count - 1, by: 2).map { (crossings[$0], crossings[$0 + 1]) }
        guard let widest = spans.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }) else { return outer[0] }
        return [(widest.0 + widest.1) / 2, y]
    }

    /// Whether `point` lies in the polygon: inside its outer ring and outside
    /// its holes. Longitude and latitude as plane coordinates, which is
    /// exact enough at the scale of a hall.
    static func polygon(_ rings: [[[Double]]], contains point: [Double]) -> Bool {
        guard let outer = rings.first, ring(outer, contains: point) else { return false }
        return !rings.dropFirst().contains { ring($0, contains: point) }
    }

    private static func ring(_ ring: [[Double]], contains point: [Double]) -> Bool {
        let (x, y) = (point[0], point[1])
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let (xi, yi, xj, yj) = (ring[i][0], ring[i][1], ring[j][0], ring[j][1])
            if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    // MARK: Filters

    /// Whether a feature draws on `day` at `time`, as the style filter
    /// decides for `venue-event` (`VenueStyleFilter`).
    static func isDrawn(_ feature: EventLayer.Feature, day: Int?, time: String?) -> Bool {
        if let day, !feature.days.contains(day) { return false }
        guard let time else { return true }
        if let from = feature.from, from > time { return false }
        if let until = feature.until, until <= time { return false }
        return true
    }

    /// Whether the map shows a feature on `level`: on one of its levels, on
    /// `day`, and at `time` (`isDrawn`).
    static func isShown(_ feature: EventLayer.Feature, level: Int, day: Int?, time: String?) -> Bool {
        feature.levels.contains(level) && isDrawn(feature, day: day, time: time)
    }

    static func purposeText(_ purpose: String, name: [String: String]?, language: String) -> String {
        if let name, let text = VenueBaseMap.label(for: name, language: language) { return text }
        switch purpose {
        case "circles":
            return String(localized: "Circles", comment: "Purpose of a hall at the event: circle tables")
        case "corporate":
            return String(localized: "Corporate Booths", comment: "Purpose of a hall at the event: companies' booths")
        case "cosplay":
            return String(localized: "Cosplay Area", comment: "Purpose of a hall or an area at the event: cosplay")
        case "changingRoom":
            return String(localized: "Changing Room", comment: "Purpose of a hall or an area at the event: cosplay changing room")
        case "closed":
            return String(localized: "Not in Use", comment: "Purpose of a hall at the event: the hall is closed")
        default:
            return String(localized: "Other Use", comment: "Purpose of a hall at the event that is none of the named ones")
        }
    }

    // MARK: Information statement

    /// "Official information as of Dec 4, 2026 · Staff directions on the day
    /// take priority". An event feature's callout and the map's data
    /// attribution menu state it; the map canvas does not.
    static func informationText(asOf date: String, locale: Locale = .current) -> String {
        let shown = dateText(date, locale: locale)
        return String(
            localized: "Official information as of \(shown) · Staff directions on the day take priority",
            comment: "In an event map feature's detail and the map data credits: the date of the official information the event map shows, and that staff on the day override it"
        )
    }

    /// A `YYYY-MM-DD` date as the locale writes it, abbreviated: "Dec 4,
    /// 2026", "2026/12/04". The text itself when it is not such a date.
    static func dateText(_ date: String, locale: Locale = .current) -> String {
        day(date).map {
            $0.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: japanTimeZone))
        } ?? date
    }

    /// A `YYYY-MM-DD` date at noon in Japan.
    static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = japanTimeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    // MARK: Time

    /// Japan time, which every event date and `from`/`until` is in.
    static let japanTimeZone = TimeZone(identifier: "Asia/Tokyo")!

    /// The `"HH:MM"` that filters the time windows: the time now in Japan
    /// when today is the selected event day, otherwise nil (every window
    /// draws).
    static func filterTime(layer: EventLayer, day: Int?, now: Date) -> String? {
        guard let day, let date = layer.date(ofDay: day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = japanTimeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day,
            let hour = parts.hour, let minute = parts.minute
        else { return nil }
        let today = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
        guard today == date else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    // MARK: Geometry helpers

    private static func lineCoordinates(in data: [String: Any]) -> [String: [[Double]]] {
        var result: [String: [[Double]]] = [:]
        for item in (data["features"] as? [[String: Any]]) ?? [] {
            guard let id = (item["properties"] as? [String: Any])?["id"] as? String,
                let geometry = item["geometry"] as? [String: Any],
                geometry["type"] as? String == "LineString",
                let coordinates = geometry["coordinates"] as? [[Double]]
            else { continue }
            result[id] = coordinates
        }
        return result
    }

    private static func polygonCoordinates(in data: [String: Any]) -> [String: [[[Double]]]] {
        var result: [String: [[[Double]]]] = [:]
        for item in (data["features"] as? [[String: Any]]) ?? [] {
            guard let id = (item["properties"] as? [String: Any])?["id"] as? String,
                let geometry = item["geometry"] as? [String: Any],
                geometry["type"] as? String == "Polygon",
                let coordinates = geometry["coordinates"] as? [[[Double]]]
            else { continue }
            result[id] = coordinates
        }
        return result
    }

    /// A base map stairs, escalator or elevator: its kind, its point, and
    /// where it meets each level (`landings`), when the base map says.
    struct VerticalPlace {
        let kind: String?
        let point: [Double]
        let landings: [Int: [Double]]

        func point(on level: Int) -> [Double] { landings[level] ?? point }
    }

    private static func verticalPlaces(in baseMap: [String: Any]) -> [String: VerticalPlace] {
        var result: [String: VerticalPlace] = [:]
        for item in (baseMap["features"] as? [[String: Any]]) ?? [] {
            guard let properties = item["properties"] as? [String: Any],
                let id = properties["id"] as? String,
                let geometry = item["geometry"] as? [String: Any],
                geometry["type"] as? String == "Point",
                let coordinates = geometry["coordinates"] as? [Double]
            else { continue }
            var landings: [Int: [Double]] = [:]
            for (key, value) in (properties["landings"] as? [String: Any]) ?? [:] {
                if let level = Int(key), let point = value as? [Double], point.count == 2 { landings[level] = point }
            }
            result[id] = VerticalPlace(kind: properties["kind"] as? String, point: coordinates, landings: landings)
        }
        return result
    }

    /// The collection as GeoJSON bytes for `MLNShape(data:encoding:)`.
    static func data(_ collection: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: LocalCJKBaseline.prepared(collection))) ?? Data()
    }
}
