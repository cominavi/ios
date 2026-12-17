import Foundation

/// What the map shows about an event layer feature that the user tapped:
/// what it is, when it applies, and its official source. A base map facility
/// on the vector map has the same callout (`VenueFacilityDetails`), with its
/// level in `when`.
struct EventLayerFeatureDetail: Equatable, Identifiable {
    let id: String
    let title: String
    /// What the feature is: "Entrance", "Queue area", "Route", the purpose
    /// of a hall.
    let kind: String
    /// One line per ticket, with its entry time.
    let tickets: [String]
    /// The event days and the time window, e.g. "Day 1, 2 · 10:30–16:30".
    /// On the map of one day, only the time window (cominavi/cominavi#106
    /// W4.1): the other days only confused there.
    let when: String?
    /// The time window within the day, `HH:MM`, when the source gives one.
    let from: String?
    let until: String?
    /// The source: its site or document and page. The callout shows no
    /// source note: a note says how the feature was mapped, for the people
    /// who check the data, not for the attendee (cominavi/cominavi#106 W4.2).
    let source: String
    let sourceURL: URL?
    /// `YYYY-MM-DD`, as the file has it. The callout does not show it: one
    /// date, the layer's `information`, is enough (cominavi/cominavi#106
    /// W2.2); the map data credits keep it.
    let checkedOn: String
    /// For an event layer feature: the date of the layer's official
    /// information and that staff directions on the day take priority
    /// (`EventLayerFeatures.informationText`). Nil for a base map facility.
    let information: String?

    init(
        id: String,
        title: String,
        kind: String,
        tickets: [String] = [],
        when: String?,
        from: String? = nil,
        until: String? = nil,
        source: String,
        sourceURL: URL?,
        checkedOn: String,
        information: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.tickets = tickets
        self.when = when
        self.from = from
        self.until = until
        self.source = source
        self.sourceURL = sourceURL
        self.checkedOn = checkedOn
        self.information = information
    }

    init?(
        featureID: String,
        layer: EventLayer,
        day: Int? = nil,
        hallNames: [String: [String: String]] = [:],
        language: String,
        locale: Locale = .current
    ) {
        guard let feature = layer.feature(id: featureID) else { return nil }
        id = feature.id
        kind = Self.kindText(feature, language: language)
        title =
            feature.name.flatMap { VenueBaseMap.label(for: $0, language: language) }
            ?? feature.hall.flatMap { hallNames[$0] }.flatMap { VenueBaseMap.label(for: $0, language: language) }
            ?? kind
        tickets = EventLayerFeatures.ticketLines(feature.tickets, layer: layer, language: language)
        when = Self.whenText(feature, layer: layer, shownDay: day)
        from = feature.from
        until = feature.until
        source = Self.sourceText(feature.source)
        sourceURL = feature.source.link
        checkedOn = feature.checkedOn
        information = EventLayerFeatures.informationText(asOf: layer.informationAsOf, locale: locale)
    }

    static func kindText(_ feature: EventLayer.Feature, language: String) -> String {
        switch feature.featureClass {
        case .hallUse:
            return EventLayerFeatures.purposeText(feature.purpose ?? "other", name: nil, language: language)
        case .area:
            switch feature.kind {
            case "cosplay", "changingRoom", "corporate":
                return EventLayerFeatures.purposeText(feature.kind ?? "other", name: nil, language: language)
            case "ticketExchange":
                return String(localized: "Ticket Exchange", comment: "Kind of an area on the event map")
            case EventLayerFeatures.firstAidKind:
                return String(localized: "First Aid")
            case EventLayerFeatures.closedKind:
                return String(localized: "Closed Area", comment: "Kind of an area on the event map: a part of the venue that is closed for the event")
            default:
                return String(localized: "Event Area", comment: "Kind of an area on the event map")
            }
        case .entrance:
            return String(localized: "Entrance", comment: "Kind of a point on the event map: where visitors enter")
        case .queueArea:
            return String(localized: "Waiting Area", comment: "Kind of an area on the event map: where visitors queue before entry")
        case .route:
            switch feature.kind {
            case "exit":
                return String(localized: "Exit Route", comment: "Kind of a line on the event map: the official way out")
            case "transfer":
                return String(localized: "Transfer Route", comment: "Kind of a line on the event map: the official way between two places")
            default:
                return String(localized: "Entry Route", comment: "Kind of a line on the event map: the official way in")
            }
        }
    }

    /// `shownDay`: the day the map shows. A feature of that day then gets
    /// no day list.
    static func whenText(_ feature: EventLayer.Feature, layer: EventLayer, shownDay: Int? = nil) -> String? {
        var parts: [String] = []
        let days = feature.days.sorted()
        let isOnShownDay = shownDay.map { days.isEmpty || days.contains($0) } ?? false
        if !isOnShownDay, !days.isEmpty, Set(days) != Set(layer.days.map(\.day)) {
            let list = days.map(String.init).joined(separator: ", ")
            parts.append(String(localized: "Day \(list)", comment: "The event days a map feature applies to, e.g. Day 1, 2"))
        }
        switch (feature.from, feature.until) {
        case let (from?, until?):
            parts.append("\(from)–\(until)")
        case let (from?, nil):
            parts.append(String(localized: "From \(from)", comment: "A time window on the event map that has only a start, e.g. From 12:30"))
        case let (nil, until?):
            parts.append(String(localized: "Until \(until)", comment: "A time window on the event map that has only an end, e.g. Until 12:00"))
        case (nil, nil):
            break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "comiket.co.jp, p. 18" or "<document>, p. 3".
    static func sourceText(_ source: EventLayer.Source) -> String {
        let origin =
            source.link.flatMap { $0.host() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            ?? source.document
            ?? source.url
            ?? ""
        guard let page = source.page else { return origin }
        return String(localized: "\(origin), p. \(page)", comment: "A source on the event map: a site or document and its page, e.g. comiket.co.jp, p. 18")
    }

    /// The order of a time line: by start, a feature without a start first
    /// (it runs from the morning), then by end, one without an end last.
    static func timeOrder(_ lhs: EventLayerFeatureDetail, _ rhs: EventLayerFeatureDetail) -> Bool {
        let left = (lhs.from ?? "", lhs.until ?? "~"), right = (rhs.from ?? "", rhs.until ?? "~")
        return left < right
    }

    /// The time window alone, e.g. "Until 10:30", "12:00–16:30" or
    /// "All Day", for a row of the time line.
    var windowText: String {
        switch (from, until) {
        case let (from?, until?):
            "\(from)–\(until)"
        case let (from?, nil):
            String(localized: "From \(from)", comment: "A time window on the event map that has only a start, e.g. From 12:30")
        case let (nil, until?):
            String(localized: "Until \(until)", comment: "A time window on the event map that has only an end, e.g. Until 12:00")
        case (nil, nil):
            String(localized: "All Day", comment: "A row of the time line in a map callout: the feature applies the whole event day")
        }
    }
}
