import Foundation

/// One Comiket's event layer (`docs/design/map-vector.md`, "Event layer"):
/// halls in use, event areas, entrances by ticket, queue areas and official
/// routes, each with its official source.
///
/// The app keeps the file's bytes as served: MapLibre reads the GeoJSON
/// itself (`EventLayerFeatures`), and the cache writes the same bytes back.
/// The typed members below are what the app reads, and decoding them is the
/// check that a file is usable.
struct EventLayer: Sendable, Equatable {
    /// The highest `schemaVersion` this app reads. A file with a higher one
    /// is rejected, so an old app never draws a file it cannot read.
    static let knownSchemaVersion = 1

    enum DecodeError: Error, Equatable {
        case notJSON
        case wrongSchema
        case newerSchema(Int)
        case wrongComiket(Int)
        case malformed(String)
    }

    struct Day: Sendable, Equatable, Decodable {
        let day: Int
        /// `YYYY-MM-DD`, the day's date in Japan.
        let date: String
    }

    struct Source: Sendable, Equatable, Decodable {
        let kind: String
        let url: String?
        let document: String?
        let page: Int?
        let note: String?

        /// The `https` link of the source, or nil for a document.
        var link: URL? {
            guard let url, let link = URL(string: url), link.scheme == "https", link.host() != nil else { return nil }
            return link
        }
    }

    struct Ticket: Sendable, Equatable, Decodable {
        let id: String
        let name: [String: String]?
        /// `HH:MM` in Japan time.
        let entryTime: String?
        let source: Source
        let checkedOn: String
    }

    /// A `kind` that this app does not know (a newer file can add one in the
    /// same `schemaVersion`) decodes, and draws as a plain area or route.
    struct Feature: Sendable, Equatable, Identifiable {
        enum Class: String, Sendable, CaseIterable {
            case hallUse, area, entrance, queueArea, route
        }

        let id: String
        let featureClass: Class
        let levels: [Int]
        let name: [String: String]?
        let source: Source
        let checkedOn: String
        let days: [Int]
        let tickets: [String]
        /// `kind` of an area or a route.
        let kind: String?
        /// `purpose` and `hall` of a hall use.
        let purpose: String?
        let hall: String?
        /// The time window within the day, `HH:MM` in Japan time.
        let from: String?
        let until: String?
        /// A route segment's next segment and the stairs, escalator or
        /// elevator between them.
        let continuesTo: String?
        let via: String?
        /// A short name that the map draws on the feature without a tap:
        /// "QR exchange" on a small area, a note along a route.
        let shortName: [String: String]?
        /// A route that staff use only at some times, as a detour when the
        /// waiting line is long. The map draws it dashed and dimmer.
        let conditional: Bool

        /// An area that the venue closes for the event. Its facilities are
        /// hidden.
        var isClosedArea: Bool { featureClass == .area && kind == EventLayerFeatures.closedKind }

        /// A first-aid room that the organizer opens for the event.
        var isFirstAid: Bool { featureClass == .area && kind == EventLayerFeatures.firstAidKind }
    }

    let comiketNo: Int
    let schemaVersion: Int
    let publishedAt: Date
    /// `YYYY-MM-DD`: the date of the newest official information in the file.
    let informationAsOf: String
    let days: [Day]
    let tickets: [Ticket]
    let features: [Feature]
    /// The file as served.
    let data: Data

    static func == (lhs: EventLayer, rhs: EventLayer) -> Bool {
        lhs.data == rhs.data
    }

    func feature(id: String) -> Feature? {
        features.first { $0.id == id }
    }

    func ticket(id: String) -> Ticket? {
        tickets.first { $0.id == id }
    }

    /// The date of event day `day`, `YYYY-MM-DD`.
    func date(ofDay day: Int) -> String? {
        days.first { $0.day == day }?.date
    }

    // MARK: Decoding

    /// The layer in `data`, or an error when the file is not one this app
    /// can draw: not JSON, another schema, a newer `schemaVersion`, another
    /// Comiket, or a member or feature that does not match the schema.
    static func decode(_ data: Data, comiketNo expected: Int? = nil) throws -> EventLayer {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DecodeError.notJSON
        }
        guard object["type"] as? String == "FeatureCollection", object["schema"] as? String == "cominavi.event-layer"
        else { throw DecodeError.wrongSchema }
        // The version first: a newer file may differ in any other member.
        guard let version = object["schemaVersion"] as? Int, version >= 1 else {
            throw DecodeError.malformed("schemaVersion")
        }
        guard version <= knownSchemaVersion else { throw DecodeError.newerSchema(version) }

        let wire: Wire
        do {
            wire = try JSONDecoder().decode(Wire.self, from: data)
        } catch {
            throw DecodeError.malformed(String(describing: error))
        }
        if let expected, wire.comiketNo != expected { throw DecodeError.wrongComiket(wire.comiketNo) }
        guard let publishedAt = parseDateTime(wire.publishedAt) else { throw DecodeError.malformed("publishedAt") }
        guard isDate(wire.informationAsOf) else { throw DecodeError.malformed("informationAsOf") }
        guard wire.days.allSatisfy({ isDate($0.date) }) else { throw DecodeError.malformed("days") }
        guard wire.tickets.allSatisfy({ $0.entryTime.map(isTime) ?? true }) else {
            throw DecodeError.malformed("tickets")
        }

        var ids = Set<String>()
        let features = try wire.features.map { item -> Feature in
            let feature = try item.feature()
            guard ids.insert(feature.id).inserted else { throw DecodeError.malformed("duplicate id \(feature.id)") }
            return feature
        }
        return EventLayer(
            comiketNo: wire.comiketNo,
            schemaVersion: version,
            publishedAt: publishedAt,
            informationAsOf: wire.informationAsOf,
            days: wire.days,
            tickets: wire.tickets,
            features: features,
            data: data
        )
    }

    static func parseDateTime(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return ISO8601DateFormatter().date(from: text) ?? withFraction.date(from: text)
    }

    /// A real calendar date written `YYYY-MM-DD`: not `2026-02-31`.
    static func isDate(_ text: String) -> Bool {
        guard let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/),
            let year = Int(match.1), let month = Int(match.2), let day = Int(match.3)
        else { return false }
        let calendar = Calendar(identifier: .gregorian)
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else { return false }
        let parsed = calendar.dateComponents([.year, .month, .day], from: date)
        return parsed.year == year && parsed.month == month && parsed.day == day
    }

    static func isTime(_ text: String) -> Bool {
        guard let match = text.wholeMatch(of: /(\d{2}):(\d{2})/),
            let hour = Int(match.1), let minute = Int(match.2)
        else { return false }
        return hour < 24 && minute < 60
    }

    private struct Wire: Decodable {
        let comiketNo: Int
        let publishedAt: String
        let informationAsOf: String
        let days: [Day]
        let tickets: [Ticket]
        let features: [WireFeature]
    }

    private struct WireFeature: Decodable {
        /// The geometry's type, and whether MapLibre can draw its
        /// coordinates: a position, a line of two or more, or closed rings
        /// of four or more, in longitude and latitude.
        struct Geometry: Decodable {
            enum CodingKeys: String, CodingKey { case type, coordinates }

            let type: String
            let isDrawable: Bool

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                type = try container.decode(String.self, forKey: .type)
                switch type {
                case "Point":
                    isDrawable = (try? container.decode([Double].self, forKey: .coordinates)).map(Self.isPosition) ?? false
                case "LineString":
                    let line = (try? container.decode([[Double]].self, forKey: .coordinates)) ?? []
                    isDrawable = line.count >= 2 && line.allSatisfy(Self.isPosition)
                case "Polygon":
                    let rings = (try? container.decode([[[Double]]].self, forKey: .coordinates)) ?? []
                    isDrawable =
                        !rings.isEmpty
                        && rings.allSatisfy { ring in
                            ring.count >= 4 && ring.first == ring.last && ring.allSatisfy(Self.isPosition)
                        }
                default:
                    isDrawable = false
                }
            }

            static func isPosition(_ position: [Double]) -> Bool {
                position.count >= 2 && (-180...180).contains(position[0]) && (-90...90).contains(position[1])
            }
        }

        struct Properties: Decodable {
            let id: String
            let `class`: String
            let levels: [Int]
            let name: [String: String]?
            let source: Source
            let checkedOn: String
            let days: [Int]?
            let tickets: [String]?
            let kind: String?
            let purpose: String?
            let hall: String?
            let from: String?
            let until: String?
            let continuesTo: String?
            let via: String?
            let shortName: [String: String]?
            let conditional: Bool?
        }

        let geometry: Geometry?
        let properties: Properties

        func feature() throws -> Feature {
            let p = properties
            guard let featureClass = Feature.Class(rawValue: p.class) else {
                throw DecodeError.malformed("\(p.id): class \(p.class)")
            }
            guard !p.levels.isEmpty, p.levels.allSatisfy(VenueStyleFilter.levels.contains) else {
                throw DecodeError.malformed("\(p.id): levels")
            }
            guard ["official", "officialX"].contains(p.source.kind),
                p.source.url != nil || (p.source.document != nil && p.source.page != nil)
            else { throw DecodeError.malformed("\(p.id): source") }
            guard EventLayer.isDate(p.checkedOn) else { throw DecodeError.malformed("\(p.id): checkedOn") }
            guard [p.from, p.until].allSatisfy({ $0.map(EventLayer.isTime) ?? true }) else {
                throw DecodeError.malformed("\(p.id): from/until")
            }
            let expectedGeometry: String? =
                switch featureClass {
                case .hallUse: nil
                case .entrance: "Point"
                case .area, .queueArea: "Polygon"
                case .route: "LineString"
                }
            guard geometry?.type == expectedGeometry, geometry?.isDrawable ?? true else {
                throw DecodeError.malformed("\(p.id): geometry")
            }
            if featureClass == .hallUse, p.hall == nil || p.purpose == nil {
                throw DecodeError.malformed("\(p.id): hall")
            }
            if featureClass == .route, p.levels.count != 1 {
                throw DecodeError.malformed("\(p.id): a route segment has one level")
            }
            return Feature(
                id: p.id,
                featureClass: featureClass,
                levels: p.levels,
                name: p.name,
                source: p.source,
                checkedOn: p.checkedOn,
                days: p.days ?? [],
                tickets: p.tickets ?? [],
                kind: p.kind,
                purpose: p.purpose,
                hall: p.hall,
                from: p.from,
                until: p.until,
                continuesTo: p.continuesTo,
                via: p.via,
                shortName: p.shortName,
                conditional: p.conditional ?? false
            )
        }
    }
}
