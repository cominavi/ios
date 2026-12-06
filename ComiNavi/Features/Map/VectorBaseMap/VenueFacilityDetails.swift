import Foundation

/// The callout of the base map's facilities on the vector map: a tap on a
/// facility icon, or its VoiceOver button, shows the facility's group (a
/// toilet block's men's, women's and accessible toilets), the accessible
/// toilet first, each with its name, kind, level and official source.
enum VenueFacilityDetails {
    /// A base map facility point, as the callout needs it.
    struct Facility: Sendable, Equatable {
        let id: String
        let kind: String
        let levels: [Int]
        let name: [String: String]
        let sourceURL: URL?
        let checkedOn: String
        /// The id of its group's leader, for a member (`FacilityIcons`).
        let groupLeader: String?
    }

    /// The bundled base map's facilities with their groups, read once.
    static let bundled: [String: Facility] = facilities(in: FacilityIcons.withGroups((try? VenueBaseMap.load()) ?? [:]))

    /// The ids of the group whose icon is `id`: its leader, then its
    /// members in the leader order (`FacilityIcons.Table.priority`, then id).
    /// Only `id` for a facility without a group; empty for an unknown id.
    static func groupIDs(of id: String, in facilities: [String: Facility] = bundled, table: FacilityIcons.Table = FacilityIcons.table)
        -> [String]
    {
        guard let tapped = facilities[id] else { return [] }
        let leader = tapped.groupLeader ?? id
        return facilities.values
            .filter { $0.id == leader || $0.groupLeader == leader }
            .sorted { (table.priority(of: $0.kind), $0.id) < (table.priority(of: $1.kind), $1.id) }
            .map(\.id)
    }

    /// The callout details of `ids`, in their order, on `level`: a
    /// facility that is not on `level`, or that `hidden` holds (a closed
    /// area), is left out.
    static func details(
        ids: [String],
        level: Int,
        hidden: Set<String> = [],
        facilities: [String: Facility] = bundled,
        language: String,
        locale: Locale = .current
    ) -> [EventLayerFeatureDetail] {
        ids.compactMap { id in
            guard !hidden.contains(id), let facility = facilities[id], facility.levels.contains(level) else { return nil }
            let kind = kindText(facility.kind)
            let url = facility.sourceURL
            let checkedOn = facility.checkedOn
            return EventLayerFeatureDetail(
                id: id,
                title: VenueBaseMap.label(for: facility.name, language: language) ?? kind,
                kind: kind,
                when: VenueLevels.name(level),
                source: url.flatMap { $0.host() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "",
                // The base map's notes say how the point was mapped, not
                // what the attendee needs.
                sourceNote: nil,
                sourceURL: url,
                checkedOn: checkedOn,
                checkedOnText: EventLayerFeatures.dateText(checkedOn, locale: locale)
            )
        }
    }

    /// What a facility is, in a few words.
    static func kindText(_ kind: String) -> String {
        switch kind {
        case "toilet": String(localized: "Restroom")
        case "accessibleToilet":
            String(localized: "Accessible Restroom", comment: "Kind of a facility on the map: a toilet for wheelchair users")
        case "food": String(localized: "Food")
        case "convenienceStore": String(localized: "Convenience Store")
        case "smoking": String(localized: "Smoking Area")
        case "information": String(localized: "Information")
        case "firstAid": String(localized: "First Aid")
        case "atm": String(localized: "ATM")
        case "luggage":
            String(localized: "Luggage Storage", comment: "Kind of a facility on the map: where visitors leave bags or coats")
        default: String(localized: "Facility", comment: "Kind of a facility on the map that has no kind of its own")
        }
    }

    /// The facility points of a base map, by id. Run `FacilityIcons.withGroups`
    /// first for the groups.
    static func facilities(in baseMap: [String: Any]) -> [String: Facility] {
        var result: [String: Facility] = [:]
        for item in (baseMap["features"] as? [[String: Any]]) ?? [] {
            guard let properties = item["properties"] as? [String: Any],
                properties["class"] as? String == "facility",
                let id = properties["id"] as? String
            else { continue }
            result[id] = Facility(
                id: id,
                kind: (properties["kind"] as? String) ?? "",
                levels: (properties["levels"] as? [Int]) ?? [],
                name: (properties["name"] as? [String: String]) ?? [:],
                sourceURL: ((properties["source"] as? [String: Any])?["url"] as? String).flatMap(URL.init(string:)),
                checkedOn: (properties["checkedOn"] as? String) ?? "",
                groupLeader: properties["groupLeader"] as? String)
        }
        return result
    }
}
