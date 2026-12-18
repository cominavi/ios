import Foundation

/// The bundled base map, `MapData/BigSight/base.geojson` (cominavi/cominavi#78,
/// `docs/design/map-vector.md`), prepared for MapLibre.
///
/// The file is kept as plain JSON objects: MapLibre reads GeoJSON itself, and
/// the app adds only the flat `label` property that symbol layers draw.
enum VenueBaseMap {
    enum LoadError: Error, Equatable {
        case missingResource(String)
        case notAFeatureCollection
    }

    static let resourceName = "base"
    static let resourceSubdirectory = "MapData/BigSight"
    /// The languages a feature `name` may hold, in the design's spelling.
    static let languages = ["ja", "en", "ko", "zh-Hans", "zh-Hant"]

    static func load(bundle: Bundle = .main) throws -> [String: Any] {
        guard let url = BundledMapResource.url(
            named: resourceName,
            extension: "geojson",
            subdirectory: resourceSubdirectory,
            bundle: bundle
        ) else {
            throw LoadError.missingResource("\(resourceName).geojson")
        }
        return try load(from: Data(contentsOf: url))
    }

    static func load(from data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["type"] as? String == "FeatureCollection",
            object["features"] is [Any]
        else {
            throw LoadError.notAFeatureCollection
        }
        return object
    }

    /// The `name` key for the app's display language: `ja`, `en`, `ko`,
    /// `zh-Hans` or `zh-Hant`. `preferredLocalizations` is
    /// `Bundle.main.preferredLocalizations`.
    static func displayLanguage(preferredLocalizations: [String]) -> String {
        for identifier in preferredLocalizations {
            let parts = identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
            guard let language = parts.first?.lowercased() else { continue }
            if language == "zh" {
                let rest = Set(parts.dropFirst().map { $0.lowercased() })
                let traditional = rest.contains("hant") || !rest.isDisjoint(with: ["tw", "hk", "mo"])
                return traditional ? "zh-Hant" : "zh-Hans"
            }
            if languages.contains(language) { return language }
        }
        return "en"
    }

    /// The text of a `name` in `language`, falling back to `en`, then `ja`.
    static func label(for name: [String: Any], language: String) -> String? {
        for key in [language, "en", "ja"] {
            if let text = name[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }

    /// A name as the map writes it. A name longer than `mapLabelBreak`
    /// characters drops its parenthetical ("救護室（会議棟1階）" becomes
    /// "救護室"): the place on the map says what the parenthetical says. A
    /// long name in CJK script breaks at the space nearest its middle
    /// ("スターバックス コーヒー"). MapLibre would otherwise wrap either
    /// inside a word ("救護室（会 / 議棟1階）", "スターバック / ス コーヒー").
    /// The callout and VoiceOver read the whole name (`label(for:language:)`).
    /// A hyphen between two letters becomes a non-breaking hyphen (U+2011,
    /// in the bundled Americana glyphs): MapLibre breaks a line after a
    /// hyphen, and "Kokusai- / tenjijo Station" split the station's name.
    static func mapLabel(_ text: String) -> String {
        var text = joiningHyphenatedWords(text)
        guard text.count > mapLabelBreak else { return text }
        // A full-width parenthesis (U+FF08), a Latin one after a space, or
        // one right after a word, as Korean writes it: "국제전시장역(린카이선)".
        for opener in ["\u{FF08}", " (", "("] {
            if let range = text.range(of: opener), range.lowerBound > text.startIndex {
                text = String(text[..<range.lowerBound])
                break
            }
        }
        guard text.count > mapLabelBreak, text.unicodeScalars.contains(where: isCJK) else { return text }
        let middle = text.count / 2
        let spaces = text.indices.filter { text[$0] == " " || text[$0] == "\u{3000}" }
        guard let space = spaces.min(by: {
            abs(text.distance(from: text.startIndex, to: $0) - middle)
                < abs(text.distance(from: text.startIndex, to: $1) - middle)
        }) else { return text }
        return text.replacingCharacters(in: space...space, with: "\n")
    }

    /// `text` with each ASCII hyphen that stands between two letters
    /// replaced by U+2011, so a line never breaks inside the word.
    static func joiningHyphenatedWords(_ text: String) -> String {
        guard text.contains("-") else { return text }
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character == "-", index > 0, index + 1 < characters.count,
                characters[index - 1].isLetter, characters[index + 1].isLetter
            {
                result.append("\u{2011}")
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xFF00...0xFFEF: true
        default: false
        }
    }

    static let mapLabelBreak = 8

    /// A copy of the collection in which every feature with a `name` has a
    /// flat `label` in `language`, as the map writes it (`mapLabel`). Nested objects do not reach MapLibre style
    /// expressions, so symbol layers draw `["get", "label"]`.
    static func withLabels(_ collection: [String: Any], language: String) -> [String: Any] {
        var result = collection
        let features = (collection["features"] as? [Any]) ?? []
        result["features"] = features.map { item -> Any in
            guard var feature = item as? [String: Any],
                var properties = feature["properties"] as? [String: Any],
                let name = properties["name"] as? [String: Any],
                let label = label(for: name, language: language)
            else { return item }
            properties["label"] = mapLabel(label)
            feature["properties"] = properties
            return feature
        }
        return result
    }

    /// Whether the bundled base map has `facility` features. Until it does,
    /// the scene keeps its curated facility icons with the vector map.
    static let bundledHasFacilities: Bool = (try? load()).map(hasFacilities) ?? false

    /// The names of the bundled base map's halls (`hall.w3` → its `name`),
    /// read once.
    static let bundledHallNames: [String: [String: String]] = (try? load()).map(hallNames(in:)) ?? [:]

    static func hallNames(in collection: [String: Any]) -> [String: [String: String]] {
        var names: [String: [String: String]] = [:]
        for item in (collection["features"] as? [Any]) ?? [] {
            guard let properties = (item as? [String: Any])?["properties"] as? [String: Any],
                properties["class"] as? String == "hall",
                let id = properties["id"] as? String,
                let name = properties["name"] as? [String: String]
            else { continue }
            names[id] = name
        }
        return names
    }

    static func hasFacilities(_ collection: [String: Any]) -> Bool {
        ((collection["features"] as? [Any]) ?? []).contains {
            (($0 as? [String: Any])?["properties"] as? [String: Any])?["class"] as? String == "facility"
        }
    }

    /// The geometry of the venue boundary (`class: site`), which covers
    /// OpenStreetMap.
    static func siteGeometry(in collection: [String: Any]) -> [String: Any]? {
        for item in (collection["features"] as? [Any]) ?? [] {
            guard let feature = item as? [String: Any],
                let properties = feature["properties"] as? [String: Any],
                properties["class"] as? String == "site",
                let geometry = feature["geometry"] as? [String: Any],
                ["Polygon", "MultiPolygon"].contains(geometry["type"] as? String ?? "")
            else { continue }
            return geometry
        }
        return nil
    }
}

/// Finds a bundled map file. Xcode may copy a synchronized folder's files to
/// the bundle root or keep the folder, so both places are tried.
enum BundledMapResource {
    static func url(named name: String, extension ext: String, subdirectory: String, bundle: Bundle) -> URL? {
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
            ?? bundle.url(forResource: name, withExtension: ext)
        {
            return url
        }
        let fileName = "\(name).\(ext)"
        guard let resourceURL = bundle.resourceURL,
            let enumerator = FileManager.default.enumerator(
                at: resourceURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else { return nil }
        for case let url as URL in enumerator
        where url.lastPathComponent == fileName && url.path.contains(subdirectory) {
            return url
        }
        return nil
    }
}
