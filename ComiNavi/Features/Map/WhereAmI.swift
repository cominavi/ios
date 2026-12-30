import CoreGraphics
import Foundation

struct WhereAmIVenueOption: Identifiable, Equatable, Sendable {
    var id: Int { placement.id }

    let displayName: String
    let placement: BigSightVenuePlacement
}

struct WhereAmILocationReading: Equatable, Sendable {
    let coordinate: GeographicCoordinate
    let horizontalAccuracy: Double
    let timestamp: Date

    func isLive(at date: Date = .now) -> Bool {
        horizontalAccuracy >= 0 && abs(date.timeIntervalSince(timestamp)) <= 15
    }
}

struct ComiketSpaceAddress: Equatable, Sendable {
    let day: Int
    let hallName: String
    let blockName: String
    let spaceNumber: Int
    let subspace: Int?
    let isCombinedAB: Bool

    init(
        day: Int,
        hallName: String,
        blockName: String,
        spaceNumber: Int,
        subspace: Int?,
        isCombinedAB: Bool = false
    ) {
        self.day = day
        self.hallName = hallName
        self.blockName = blockName
        self.spaceNumber = spaceNumber
        self.subspace = subspace
        self.isCombinedAB = isCombinedAB
    }

    var spaceCode: String {
        Self.spaceCode(
            blockName: blockName,
            spaceNumber: spaceNumber,
            subspace: subspace,
            isCombinedAB: isCombinedAB
        )
    }

    var canonicalDayText: String { "\(day)日目" }

    var venueLocationText: String {
        "\(Self.canonicalHallName(hallName)) \(spaceCode)"
    }

    /// The space as one unit, in the same short format as the rest of the
    /// app ("East Ａ01a"), not the staff-facing hall and code.
    var navigationSubtitle: String {
        formatted(.short)
    }

    var canonicalText: String {
        "\(canonicalDayText) \(venueLocationText)"
    }

    var nearbyText: String { "\(canonicalText)付近" }

    /// How a space address is shown to attendees. Every screen that names a
    /// space (Explore cards, circle details, map search, the location sheet)
    /// uses these styles, so one address reads the same everywhere. The
    /// Japanese `canonicalText` remains the copy and staff-facing form.
    enum DisplayStyle: Sendable {
        /// Hall direction and space code: "West あ02a".
        case short
        /// Day, hall, and space code: "Day 1 · West 1 · あ02a".
        case full
    }

    /// The English-first hall name, e.g. "East 1" or "West Halls".
    var localizedHallName: String {
        BigSightVenue.localizedHallName(forCatalogName: hallName)
    }

    func formatted(_ style: DisplayStyle) -> String {
        switch style {
        case .short:
            guard let direction = BigSightVenue.direction(matching: hallName) else {
                return spaceCode
            }
            let name = direction.localizedName
            // A kanji direction joins the code with no space ("西あ01a"),
            // like the venue signs, so the address reads as one unit.
            // Latin and Hangul names keep the space ("West あ01a").
            let isIdeographic =
                name.unicodeScalars.last?.properties.isIdeographic ?? false
            return isIdeographic ? "\(name)\(spaceCode)" : "\(name) \(spaceCode)"
        case .full:
            return String(
                localized: "Day \(day) · \(localizedHallName) · \(spaceCode)",
                comment: "Full space address: event day, hall name, and space code"
            )
        }
    }

    func selecting(subspace: Int?) -> Self {
        Self(
            day: day,
            hallName: hallName,
            blockName: blockName,
            spaceNumber: spaceNumber,
            subspace: subspace,
            isCombinedAB: false
        )
    }

    static func canonicalHallName(_ value: String) -> String {
        "\(compactHallName(value))ホール"
    }

    static func compactHallName(_ value: String) -> String {
        let compact = value.folding(
            options: [.widthInsensitive],
            locale: Locale(identifier: "ja_JP")
        ).filter { !$0.isWhitespace }
        return compact.hasSuffix("ホール") ? String(compact.dropLast(3)) : compact
    }

    static func spaceCode(
        blockName: String,
        spaceNumber: Int,
        subspace: Int?,
        isCombinedAB: Bool
    ) -> String {
        let number = String(format: "%02d", spaceNumber)
        let side = isCombinedAB ? "a+b" : (subspace.map { $0 == 0 ? "a" : "b" } ?? "")
        return "\(blockName)\(number)\(side)"
    }
}

/// A space code typed into map search, such as "東A01a", "1日目 西あ12",
/// "Day 2 East ア-34b", or a bare "シ01".
///
/// Attendees usually know a circle by its space code, so search resolves the
/// code directly instead of sending them through the block-and-number flow.
struct ComiketSpaceCodeQuery: Equatable, Sendable {
    let day: Int?
    let direction: BigSightVenue.Direction?
    /// The block character with full-width Latin letters folded to ASCII.
    let blockName: String
    let spaceNumber: Int
    /// 0 for the a side, 1 for the b side, `nil` for the whole table.
    let subspace: Int?

    static func parse(_ query: String) -> Self? {
        let rest = Substring(normalized(query))
        guard !rest.isEmpty else { return nil }

        if let direct = parseBody(rest) {
            return direct
        }
        return parseAfterEventPrefix(rest)
    }

    private static func parseAfterEventPrefix(_ rest: Substring) -> Self? {
        let prefixes = ["コミックマーケット", "コミケ", "c"] // l10n-allow-cjk
        let lowered = rest.lowercased()
        for prefix in prefixes where lowered.hasPrefix(prefix) {
            let afterPrefix = rest.dropFirst(prefix.count)
            let digits = afterPrefix.prefix(while: { $0.isASCII && $0.isNumber })
            guard digits.count >= 2 else { continue }
            // Try longest event number first, while allowing an adjacent day
            // digit after whitespace stripping (e.g. "C109 3日目" -> "C1093日目").
            for length in stride(from: min(digits.count, 4), through: 2, by: -1) {
                let candidate = afterPrefix.dropFirst(length)
                if let parsed = parseBody(candidate) {
                    return parsed
                }
            }
        }
        return nil
    }

    private static func parseBody(_ value: Substring) -> Self? {
        var rest = value
        let day = consumeDay(from: &rest)
        var afterDirection = rest
        if let direction = consumeDirection(from: &afterDirection) {
            var afterHall = afterDirection
            consumeHall(from: &afterHall)
            if let code = parseSpace(afterHall, day: day, direction: direction) {
                return code
            }
            if let code = parseSpace(afterDirection, day: day, direction: direction) {
                return code
            }
        }
        return parseSpace(rest, day: day, direction: nil)
    }

    private static func parseSpace(
        _ value: Substring,
        day: Int?,
        direction: BigSightVenue.Direction?
    ) -> Self? {
        var rest = value
        guard let first = rest.first, let block = blockCharacter(first) else { return nil }
        rest.removeFirst()

        if rest.hasPrefix("ブロック") { // l10n-allow-cjk
            rest.removeFirst(4)
        } else if rest.lowercased().hasPrefix("block"),
            let next = rest.dropFirst(5).first,
            next.isASCII,
            next.isNumber
        {
            rest.removeFirst(5)
        }

        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard (1...2).contains(digits.count), let spaceNumber = Int(digits), spaceNumber > 0
        else {
            return nil
        }
        rest.removeFirst(digits.count)

        let resolvedDirection: BigSightVenue.Direction?
        switch consumeTrailingParenthesizedHall(from: &rest) {
        case .invalid:
            return nil
        case .none:
            resolvedDirection = direction
        case .parsed(let parenDirection):
            if let direction, direction != parenDirection {
                return nil
            }
            resolvedDirection = direction ?? parenDirection
        }

        let subspace: Int?
        switch rest.lowercased() {
        case "": subspace = nil
        case "a": subspace = 0
        case "b": subspace = 1
        case "ab", "a+b": subspace = nil
        default: return nil
        }

        return Self(
            day: day,
            direction: resolvedDirection,
            blockName: block,
            spaceNumber: spaceNumber,
            subspace: subspace
        )
    }

    private enum TrailingHallResult {
        case none
        case parsed(BigSightVenue.Direction)
        case invalid
    }

    private static func consumeTrailingParenthesizedHall(from rest: inout Substring) -> TrailingHallResult {
        guard rest.hasSuffix(")"), let openIndex = rest.lastIndex(of: "(") else {
            return .none
        }
        let closeIndex = rest.index(before: rest.endIndex)
        var inside = rest[rest.index(after: openIndex)..<closeIndex]
        guard let parenDirection = consumeDirection(from: &inside) else {
            return .invalid
        }
        consumeHall(from: &inside)
        guard inside.isEmpty else {
            return .invalid
        }
        rest = rest[..<openIndex]
        return .parsed(parenDirection)
    }

    /// Whether a catalog block name is the block this query names. Block
    /// letters are case-sensitive at Comiket, so `ignoringCase` is only a
    /// fallback when no exact block exists.
    func matches(blockName candidate: String, ignoringCase: Bool = false) -> Bool {
        let folded = Self.foldingFullWidthASCII(candidate)
        return ignoringCase
            ? folded.lowercased() == blockName.lowercased()
            : folded == blockName
    }

    /// Comiket blocks are Latin letters or kana; kanji such as 西 never are.
    /// Half-width katakana is widened so "ｼ01" finds block シ.
    private static func blockCharacter(_ character: Character) -> String? {
        guard character.unicodeScalars.count == 1,
            let scalar = character.unicodeScalars.first
        else {
            return nil
        }
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0x3041...0x309F, 0x30A1...0x30FA:
            return String(character)
        case 0xFF66...0xFF9D:
            return String(character).applyingTransform(.fullwidthToHalfwidth, reverse: true)
        default:
            return nil
        }
    }

    private static func consumeDay(from rest: inout Substring) -> Int? {
        if rest.hasPrefix("(") {
            var candidate = rest.dropFirst()
            guard let day = consumeBareDay(from: &candidate), candidate.hasPrefix(")") else {
                return nil
            }
            candidate.removeFirst()
            consumeOptionalWeekday(from: &candidate)
            rest = candidate
            return day
        }
        guard let day = consumeBareDay(from: &rest) else { return nil }
        consumeOptionalWeekday(from: &rest)
        return day
    }

    private static func consumeBareDay(from rest: inout Substring) -> Int? {
        if let digit = rest.first, digit.isASCII, let day = digit.wholeNumberValue, day > 0,
            rest.dropFirst().hasPrefix("日目") // l10n-allow-cjk
        {
            rest.removeFirst(1 + "日目".count) // l10n-allow-cjk
            return day
        }
        if rest.lowercased().hasPrefix("day"),
            let digit = rest.dropFirst(3).first,
            digit.isASCII,
            let day = digit.wholeNumberValue,
            day > 0
        {
            rest.removeFirst(4)
            return day
        }
        return nil
    }

    private static func consumeOptionalWeekday(from rest: inout Substring) {
        guard rest.hasPrefix("("), let closeIndex = rest.firstIndex(of: ")") else { return }
        let inside = rest[rest.index(after: rest.startIndex)..<closeIndex]
        let jaWeekdays = ["月", "火", "水", "木", "金", "土", "日"] // l10n-allow-cjk
        let enWeekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
        let isJapaneseWeekday = jaWeekdays.contains { day in
            inside == day || inside == "\(day)曜" || inside == "\(day)曜日" // l10n-allow-cjk
        }
        let isEnglishWeekday = enWeekdays.contains(inside.lowercased())
        if isJapaneseWeekday || isEnglishWeekday {
            rest = rest[rest.index(after: closeIndex)...]
        }
    }

    private static func consumeDirection(from rest: inout Substring) -> BigSightVenue.Direction? {
        let prefixes: [(String, BigSightVenue.Direction)] = [
            ("東", .east), ("西", .west), ("南", .south), // l10n-allow-cjk
            ("east", .east), ("west", .west), ("south", .south),
        ]
        let lowered = rest.lowercased()
        for (prefix, direction) in prefixes where lowered.hasPrefix(prefix) {
            // Only whole English words count, so the block letter in a code
            // such as "E12" or "S03a" is never read as a direction.
            rest.removeFirst(prefix.count)
            if rest.hasPrefix("地区") { // l10n-allow-cjk
                rest.removeFirst(2)
            }
            return direction
        }
        return nil
    }

    private static func consumeHall(from rest: inout Substring) {
        let words = ["halls", "hall", "ホール"] // l10n-allow-cjk
        for word in words where rest.lowercased().hasPrefix(word) {
            rest.removeFirst(word.count)
            break
        }
        let digits = rest.prefix(while: { $0.isASCII && ("1"..."8").contains($0) })
        if !digits.isEmpty, digits.count <= 3 {
            rest.removeFirst(digits.count)
        }
        for word in words where rest.lowercased().hasPrefix(word) {
            rest.removeFirst(word.count)
            break
        }
        if rest.hasPrefix("壁") { // l10n-allow-cjk
            rest.removeFirst()
        }
    }

    private static func normalized(_ query: String) -> String {
        foldingFullWidthASCII(query).filter { character in
            !character.isWhitespace && !"-‐–—―−・·_\"'“”‘’「」『』".contains(character)
        }
    }

    private static func foldingFullWidthASCII(_ value: String) -> String {
        String(
            String.UnicodeScalarView(
                value.unicodeScalars.map { scalar -> Unicode.Scalar in
                    if (0xFF01...0xFF5E).contains(scalar.value),
                        let ascii = UnicodeScalar(scalar.value - 0xFEE0)
                    {
                        return ascii
                    }
                    return scalar
                }
            )
        )
    }
}

struct LocatedMapUser: Identifiable, Equatable, Sendable {
    enum Source: Hashable, Sendable {
        case guidedLocator
        case mapLongPress
        case gps
    }

    let sceneID: CatalogMapScene.ID
    let tableID: CatalogMapTable.ID
    let blockName: String
    let subspace: Int?
    let venueDisplayName: String
    let canonicalVenueName: String
    let point: CGPoint
    let headingDegrees: Double?
    let venueRotationRadians: Double
    let locationReading: WhereAmILocationReading?
    let source: Source
    let placedAt: Date
    /// With the vector map, the base map hall (`hall.w1`) that holds a GPS
    /// fix; nil for a fix outside every hall, whose table only names the
    /// nearest space, and for a space the attendee chose.
    var hallOfFix: String? = nil

    var id: Date { placedAt }

    var mapHeadingRadians: Double? {
        headingDegrees.map { $0 * .pi / 180 - venueRotationRadians }
    }

    var spaceCode: String {
        address.spaceCode
    }

    var canonicalLocationText: String {
        address.nearbyText
    }

    var address: ComiketSpaceAddress {
        ComiketSpaceAddress(
            day: sceneID.day,
            hallName: canonicalVenueName,
            blockName: blockName,
            spaceNumber: tableID.spaceNumber,
            subspace: subspace
        )
    }
}

struct MapDestination: Identifiable, Equatable, Sendable {
    let sceneID: CatalogMapScene.ID
    let tableID: CatalogMapTable.ID
    let blockName: String
    let subspace: Int?
    let venueDisplayName: String
    let canonicalVenueName: String
    let point: CGPoint
    let selectedAt: Date

    var id: Date { selectedAt }

    var spaceCode: String { address.spaceCode }

    var canonicalLocationText: String { address.canonicalText }

    var address: ComiketSpaceAddress {
        ComiketSpaceAddress(
            day: sceneID.day,
            hallName: canonicalVenueName,
            blockName: blockName,
            spaceNumber: tableID.spaceNumber,
            subspace: subspace
        )
    }
}

struct WhereAmICharacterLayout: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case kana(columns: [KanaColumn])
        case alphabet([String])
    }

    struct KanaColumn: Identifiable, Equatable, Sendable {
        let id: String
        let cells: [KanaCell]
    }

    struct KanaCell: Identifiable, Equatable, Sendable {
        let id: Int
        let character: String?
    }

    let mode: Mode

    var orderedCharacters: [String] {
        switch mode {
        case .kana(let columns):
            columns.flatMap { $0.cells.compactMap(\.character) }
        case .alphabet(let characters):
            characters
        }
    }

    var usesOnlyLatinAlphabet: Bool {
        guard case .alphabet(let characters) = mode, !characters.isEmpty else { return false }
        return characters.allSatisfy(Self.isLatinAlphabetCharacter)
    }

    static func make(availableCharacters: [String]) -> WhereAmICharacterLayout {
        let available = Set(availableCharacters.filter { !$0.isEmpty })
        let hiragana = kanaColumns(using: hiraganaColumns, available: available)
        let katakana = kanaColumns(using: katakanaColumns, available: available)

        if !hiragana.isEmpty || !katakana.isEmpty {
            return WhereAmICharacterLayout(mode: .kana(columns: hiragana + katakana))
        }

        return WhereAmICharacterLayout(
            mode: .alphabet(available.sorted(by: alphabeticallyPrecedes))
        )
    }

    private static let hiraganaColumns: [[String?]] = [
        ["あ", "い", "う", "え", "お"],
        ["か", "き", "く", "け", "こ"],
        ["さ", "し", "す", "せ", "そ"],
        ["た", "ち", "つ", "て", "と"],
        ["な", "に", "ぬ", "ね", "の"],
        ["は", "ひ", "ふ", "へ", "ほ"],
        ["ま", "み", "む", "め", "も"],
        ["や", nil, "ゆ", nil, "よ"],
        ["ら", "り", "る", "れ", "ろ"],
        ["わ", nil, nil, nil, "を"],
        ["ん", nil, nil, nil, nil],
    ]

    private static let katakanaColumns: [[String?]] = [
        ["ア", "イ", "ウ", "エ", "オ"],
        ["カ", "キ", "ク", "ケ", "コ"],
        ["サ", "シ", "ス", "セ", "ソ"],
        ["タ", "チ", "ツ", "テ", "ト"],
        ["ナ", "ニ", "ヌ", "ネ", "ノ"],
        ["ハ", "ヒ", "フ", "ヘ", "ホ"],
        ["マ", "ミ", "ム", "メ", "モ"],
        ["ヤ", nil, "ユ", nil, "ヨ"],
        ["ラ", "リ", "ル", "レ", "ロ"],
        ["ワ", nil, nil, nil, "ヲ"],
        ["ン", nil, nil, nil, nil],
    ]

    private static func kanaColumns(
        using template: [[String?]],
        available: Set<String>
    ) -> [KanaColumn] {
        template.compactMap { column in
            let filtered = column.map { character in
                character.flatMap { available.contains($0) ? $0 : nil }
            }
            guard filtered.contains(where: { $0 != nil }),
                let id = filtered.compactMap({ $0 }).first
            else {
                return nil
            }
            return KanaColumn(
                id: id,
                cells: filtered.enumerated().map { index, character in
                    KanaCell(id: index, character: character)
                }
            )
        }
    }

    private static func alphabeticallyPrecedes(_ lhs: String, _ rhs: String) -> Bool {
        normalizedLatin(lhs).localizedStandardCompare(normalizedLatin(rhs)) == .orderedAscending
    }

    private static func normalizedLatin(_ value: String) -> String {
        value.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? value
    }

    private static func isLatinAlphabetCharacter(_ value: String) -> Bool {
        let normalized = normalizedLatin(value)
        guard !normalized.isEmpty else { return false }
        return normalized.unicodeScalars.allSatisfy { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
    }
}

enum WhereAmICharacterSearch {
    static func filter(_ characters: [String], query: String) -> [String] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return characters }

        let kanaQuery = JapaneseSearchNormalizer.normalize(query)
        let romajiQuery = romanized(query)
        return characters.filter { character in
            JapaneseSearchNormalizer.normalize(character).contains(kanaQuery)
                || (!romajiQuery.isEmpty && romanized(character).hasPrefix(romajiQuery))
        }
    }

    private static func romanized(_ value: String) -> String {
        let widthFolded = value.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? value
        let latin = widthFolded.applyingTransform(.toLatin, reverse: false) ?? widthFolded
        let unaccented = latin.applyingTransform(.stripCombiningMarks, reverse: false) ?? latin
        return unaccented
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "ja_JP")
            )
            .filter { $0.isLetter || $0.isNumber }
    }
}

enum WhereAmIResolver {
    static func nearestVenue(
        to reading: WhereAmILocationReading,
        venues: [WhereAmIVenueOption]
    ) -> WhereAmIVenueOption? {
        guard isUsable(reading) else { return nil }

        let nearest = venues.min { lhs, rhs in
            distance(from: reading.coordinate, to: lhs.placement.coordinate)
                < distance(from: reading.coordinate, to: rhs.placement.coordinate)
        }
        guard let nearest else { return nil }

        let maximumUsefulDistance = max(700, reading.horizontalAccuracy * 2)
        return distance(from: reading.coordinate, to: nearest.placement.coordinate)
            <= maximumUsefulDistance
            ? nearest
            : nil
    }

    /// The space nearest a GPS fix, with the fix in that table's map units,
    /// so the marker sits where the fix is.
    ///
    /// With the vector map, a fix inside a base map hall takes a table of
    /// that hall (`VenueHallFootprints`), or one that the catalog gives to
    /// the hall beside it and that stands across their open partition. Where a hall on 4F lies above one
    /// on 1F, the hall on `shownLevel` comes first: the phone reports no
    /// floor, and the attendee can say which floor they are on with the
    /// level switcher. A fix outside every hall keeps to the tables of
    /// `shownLevel` when the venue has some, and has no `hallOfFix`, so it
    /// never changes the level: on a 2F bridge the map stays on 2F.
    static func gpsLocatedUser(
        from reading: WhereAmILocationReading,
        headingDegrees: Double?,
        venues: [WhereAmIVenueOption],
        shownLevel: Int? = nil,
        halls: VenueHallFootprints = .bundled,
        placedAt: Date = .now
    ) -> LocatedMapUser? {
        guard isUsable(reading) else { return nil }

        let campusPoint = BigSightCampusLayout.project(reading.coordinate)
        let match: (venue: WhereAmIVenueOption, table: CatalogMapTable, localPoint: CGPoint)
        var hallOfFix: String?
        if let inHall = tableInHall(at: campusPoint, venues: venues, shownLevel: shownLevel, halls: halls) {
            match = (inHall.venue, inHall.table, inHall.localPoint)
            hallOfFix = inHall.hallID
        } else {
            let venue = venues.first(where: { $0.placement.contains(campusPoint: campusPoint) })
                ?? nearestVenue(to: reading, venues: venues)
            guard let venue,
                let (table, localPoint) = venue.placement.nearestTable(toCampus: campusPoint, level: shownLevel)
                    ?? venue.placement.nearestTable(toCampus: campusPoint)
            else {
                return nil
            }
            match = (venue, table, localPoint)
        }
        let (venue, table, localPoint) = match
        let subspace = subspace(
            at: localPoint,
            in: table,
            scene: venue.placement.scene
        )
        var user = locatedUser(
            at: table,
            in: venue,
            subspace: subspace,
            point: localPoint,
            headingDegrees: headingDegrees,
            locationReading: reading,
            source: .gps,
            placedAt: placedAt
        )
        user.hallOfFix = hallOfFix
        return user
    }

    /// The nearest table that answers for the base map hall that holds the fix
    /// (`BigSightVenuePlacement.nearestTable(toCampus:in:)`), trying the
    /// halls there in `VenueHallFootprints` order; nil without registered tables,
    /// outside every hall, or when no venue places a table in those halls.
    ///
    /// A hall on `shownLevel` that has no tables ends the search: West 3 on
    /// 4F holds corporate booths in C109, and an attendee there with 4F on
    /// screen is in it, not in West 1 under it. The fix then resolves like
    /// one outside every hall and keeps the level.
    private static func tableInHall(
        at campusPoint: CGPoint,
        venues: [WhereAmIVenueOption],
        shownLevel: Int?,
        halls: VenueHallFootprints
    ) -> (venue: WhereAmIVenueOption, table: CatalogMapTable, localPoint: CGPoint, hallID: String)? {
        guard venues.contains(where: { $0.placement.registeredTables != nil }) else { return nil }
        for hall in halls.halls(containing: campusPoint, shownLevel: shownLevel) {
            for venue in venues {
                if let hit = venue.placement.nearestTable(toCampus: campusPoint, in: hall) {
                    return (venue, hit.table, hit.localPoint, hall.id)
                }
            }
            if let shownLevel, hall.levels.contains(shownLevel) { return nil }
        }
        return nil
    }

    static func table(
        blockName: String,
        number: Int,
        in scene: CatalogMapScene
    ) -> CatalogMapTable? {
        scene.tables.first {
            $0.blockName == blockName && $0.id.spaceNumber == number
        }
    }

    static func locatedUser(
        at table: CatalogMapTable,
        in venue: WhereAmIVenueOption,
        subspace: Int?,
        point: CGPoint? = nil,
        headingDegrees: Double?,
        locationReading: WhereAmILocationReading?,
        source: LocatedMapUser.Source = .guidedLocator,
        placedAt: Date = .now
    ) -> LocatedMapUser {
        LocatedMapUser(
            sceneID: venue.placement.scene.id,
            tableID: table.id,
            blockName: table.blockName,
            subspace: subspace,
            venueDisplayName: venue.displayName,
            canonicalVenueName: table.hallName
                ?? canonicalVenueName(for: venue.placement.kind),
            point: point
                ?? CGPoint(
                    x: table.origin.x + venue.placement.scene.tableSize.width / 2,
                    y: table.origin.y + venue.placement.scene.tableSize.height / 2
                ),
            headingDegrees: headingDegrees,
            venueRotationRadians: Double(venue.placement.rotation),
            locationReading: locationReading,
            source: source,
            placedAt: placedAt
        )
    }

    static func destination(
        at table: CatalogMapTable,
        in venue: WhereAmIVenueOption,
        subspace: Int? = nil,
        selectedAt: Date = .now
    ) -> MapDestination {
        MapDestination(
            sceneID: venue.placement.scene.id,
            tableID: table.id,
            blockName: table.blockName,
            subspace: subspace,
            venueDisplayName: venue.displayName,
            canonicalVenueName: table.hallName
                ?? canonicalVenueName(for: venue.placement.kind),
            point: point(at: table, subspace: subspace, in: venue.placement.scene),
            selectedAt: selectedAt
        )
    }

    private static func point(
        at table: CatalogMapTable,
        subspace: Int?,
        in scene: CatalogMapScene
    ) -> CGPoint {
        let size = scene.tableSize
        guard let subspace else {
            return CGPoint(
                x: table.origin.x + size.width / 2,
                y: table.origin.y + size.height / 2
            )
        }

        let aSide = subspace == 0
        return switch table.orientation {
        case .aLeft:
            CGPoint(
                x: table.origin.x + size.width * (aSide ? 0.25 : 0.75),
                y: table.origin.y + size.height / 2
            )
        case .aBottom:
            CGPoint(
                x: table.origin.x + size.width / 2,
                y: table.origin.y + size.height * (aSide ? 0.75 : 0.25)
            )
        case .aRight:
            CGPoint(
                x: table.origin.x + size.width * (aSide ? 0.75 : 0.25),
                y: table.origin.y + size.height / 2
            )
        case .aTop:
            CGPoint(
                x: table.origin.x + size.width / 2,
                y: table.origin.y + size.height * (aSide ? 0.25 : 0.75)
            )
        }
    }

    static func nearestTable(
        to point: CGPoint,
        in scene: CatalogMapScene
    ) -> CatalogMapTable? {
        scene.tables.min { lhs, rhs in
            distance(from: point, to: tableRect(lhs, in: scene))
                < distance(from: point, to: tableRect(rhs, in: scene))
        }
    }

    static func subspace(
        at point: CGPoint,
        in table: CatalogMapTable,
        scene: CatalogMapScene
    ) -> Int {
        let rect = tableRect(table, in: scene)
        return switch table.orientation {
        case .aLeft: point.x < rect.midX ? 0 : 1
        case .aBottom: point.y >= rect.midY ? 0 : 1
        case .aRight: point.x >= rect.midX ? 0 : 1
        case .aTop: point.y < rect.midY ? 0 : 1
        }
    }

    static func canonicalVenueName(for kind: BigSightVenuePlacement.Kind) -> String {
        switch kind {
        case .east123: "東1–3ホール"
        case .east456: "東4–6ホール"
        case .east7: "東7ホール"
        case .west: "西ホール"
        case .south: "南ホール"
        }
    }

    static func venueDisplayName(for hallName: String) -> String {
        let normalized = ComiketSpaceAddress.compactHallName(hallName)
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "ja_JP"))
        let digits = normalized.filter(\.isNumber)
        let range: String
        if let first = digits.first, let last = digits.last, digits.count > 1 {
            range = "\(first)–\(last)"
        } else {
            range = String(digits)
        }

        if normalized.contains("東") || normalized.uppercased().contains("EAST") {
            return range.isEmpty
                ? String(localized: "East Halls")
                : String(localized: "East \(range)")
        }
        if normalized.contains("西") || normalized.uppercased().contains("WEST") {
            return range.isEmpty
                ? String(localized: "West Halls")
                : String(localized: "West \(range)")
        }
        if normalized.contains("南") || normalized.uppercased().contains("SOUTH") {
            return range.isEmpty
                ? String(localized: "South Halls")
                : String(localized: "South \(range)")
        }
        return hallName
    }

    private static func distance(
        from lhs: GeographicCoordinate,
        to rhs: GeographicCoordinate
    ) -> Double {
        let earthRadius = 6_378_137.0
        let latitudeDelta = (rhs.latitude - lhs.latitude) * .pi / 180
        let longitudeDelta = (rhs.longitude - lhs.longitude) * .pi / 180
        let lhsLatitude = lhs.latitude * .pi / 180
        let rhsLatitude = rhs.latitude * .pi / 180
        let haversine =
            sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(lhsLatitude) * cos(rhsLatitude)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return earthRadius * 2 * atan2(sqrt(haversine), sqrt(1 - haversine))
    }

    private static func isUsable(_ reading: WhereAmILocationReading) -> Bool {
        reading.coordinate.latitude.isFinite
            && reading.coordinate.longitude.isFinite
            && (-90...90).contains(reading.coordinate.latitude)
            && (-180...180).contains(reading.coordinate.longitude)
            && reading.horizontalAccuracy >= 0
            && reading.horizontalAccuracy < 2_000
    }

    private static func tableRect(
        _ table: CatalogMapTable,
        in scene: CatalogMapScene
    ) -> CGRect {
        CGRect(origin: table.origin, size: scene.tableSize)
    }

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return hypot(dx, dy)
    }
}
