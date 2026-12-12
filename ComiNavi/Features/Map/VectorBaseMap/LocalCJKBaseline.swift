import Foundation

/// Puts the PBF glyphs of a venue label on the baseline of the kana and
/// kanji next to them.
///
/// MapLibre Native draws CJK ideographs, kana, Hangul and CJK punctuation
/// with the device's font (`LocalGlyphRasterizer`), and the rest of the
/// label (digits, Latin letters) from the PBF glyphs. Version 7.1 places a
/// local glyph's baseline about 5/24 em below a PBF glyph's (6.27: half an
/// em), so in "東4ホール" the 4 stood above the kana.
///
/// A label with a local glyph draws its PBF glyphs from its font stack with
/// `fontStackSuffix`: the same glyphs moved down by that amount (`shiftEm`;
/// `Tools/MapGlyphs/make_baseline_glyphs.py`), onto the baseline of the
/// local glyphs. The label keeps its offset. Its collision box comes from the
/// line height, not from the glyphs, so the box and the local glyphs stay
/// where they were, and the moved digits land inside the box with them.
/// (Moving the label up instead would move its box up too, into the
/// boxes above it: the label of a station or an entrance then hid behind
/// the blocker of its own dot.)
///
/// A label without a local glyph keeps its font stack, so a Latin label
/// does not move. MapLibre's expressions cannot look inside a string, so
/// each feature carries a flag per text property (`prepared`), and a layer
/// tests the flags of the properties its `text-field` reads (`applied`).
enum LocalCJKBaseline {
    static let fontStackSuffix = "-LocalCJK"
    /// How far the `-LocalCJK` glyphs sit below the Americana glyphs. Measured
    /// on screen against the kanji of "議棟1階" with MapLibre 7.1, whose
    /// local glyphs share one baseline (`glyphTop` minus a fixed
    /// `kLocalGlyphTopAdjustment`).
    static let shiftEm = 5.0 / 24
    /// The font stacks that have bundled `-LocalCJK` copies.
    static let fontStacks: Set<String> = ["Americana-Bold", "Americana-Regular"]
    /// `<property>` + this is `true` on a feature whose `<property>` has a
    /// local glyph.
    static let flagSuffix = "@localCJK"

    /// Whether MapLibre Native draws a character of `text` with the device's
    /// font: `util::i18n::allowsFixedWidthGlyphGeneration` in 7.1, every
    /// CJK-related block of the Basic Multilingual Plane (`localRanges`).
    static func hasLocalGlyph(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in localRanges.contains { $0.contains(scalar.value) } }
    }

    /// The code points that MapLibre Native 7.1 draws with the device's
    /// font. `Tools/MapGlyphs/make_baseline_glyphs.py` has the same list.
    static let localRanges: [ClosedRange<UInt32>] = [
        0x02EA...0x02EB,
        0x1100...0x11FF,
        0x2E80...0x2EFF,
        0x2F00...0x2FDF,
        0x3000...0x303F,
        0x3040...0x309F,
        0x30A0...0x30FF,
        0x3105...0x312F,
        0x3131...0x318E,
        0x31A0...0x31BF,
        0x31C0...0x31EF,
        0x31F0...0x31FF,
        0x3200...0x32FF,
        0x3300...0x33FF,
        0x3400...0x4DBF,
        0x4E00...0x9FFF,
        0xA000...0xA48C,
        0xA490...0xA4C6,
        0xA960...0xA97C,
        0xAC00...0xD7AF,
        0xD7B0...0xD7C6,
        0xD7CB...0xD7FB,
        0xF900...0xFA6D,
        0xFA70...0xFAD9,
        0xFE10...0xFE1F,
        0xFE30...0xFE4F,
        0xFF00...0xFFEF,
    ]

    /// A copy of the feature collection as MapLibre should draw it: every
    /// string property with a local glyph has its flag. (MapLibre 6 had no
    /// glyph for 〜、。 and the app drew Americana lookalikes in their place;
    /// 7.1 draws them with the device's font.)
    static func prepared(_ collection: [String: Any]) -> [String: Any] {
        guard let features = collection["features"] as? [Any] else { return collection }
        var result = collection
        result["features"] = features.map { item -> Any in
            guard var feature = item as? [String: Any],
                var properties = feature["properties"] as? [String: Any]
            else { return item }
            var changed = false
            for (key, value) in properties {
                guard let text = value as? String else { continue }
                if hasLocalGlyph(text) {
                    properties[key + flagSuffix] = true
                    changed = true
                }
            }
            guard changed else { return item }
            feature["properties"] = properties
            return feature
        }
        return result
    }

    /// `layer` with the `-LocalCJK` font stack for the features whose text
    /// has a local glyph, or unchanged if its text cannot have one.
    static func applied(to layer: [String: Any]) -> [String: Any] {
        guard var layout = layer["layout"] as? [String: Any],
            let fonts = layout["text-font"] as? [String],
            let field = layout["text-field"],
            let font = textFont(fonts, field: field)
        else { return layer }
        layout["text-font"] = font
        var result = layer
        result["layout"] = layout
        return result
    }

    /// The `text-font` of a label in `fonts` that draws `field`: the
    /// `-LocalCJK` stacks where the text has a local glyph. Nil where it
    /// cannot have one, or where `fonts` has no `-LocalCJK` copy.
    static func textFont(_ fonts: [String], field: Any) -> Any? {
        guard !fonts.isEmpty, fonts.allSatisfy(fontStacks.contains) else { return nil }
        let localFonts = fonts.map { $0 + fontStackSuffix }
        let reads = textReads(field)
        if reads.literalHasLocalGlyph { return localFonts }
        guard !reads.properties.isEmpty else { return nil }
        let flags: [Any] = reads.properties.sorted().map { ["==", ["get", $0 + flagSuffix], true] as [Any] }
        let condition: Any = flags.count == 1 ? flags[0] : ["any"] + flags
        return ["case", condition, ["literal", localFonts], ["literal", fonts]] as [Any]
    }

    /// The properties that a `text-field` expression reads with `get`, and
    /// whether one of its string literals has a local glyph.
    static func textReads(_ expression: Any) -> (properties: Set<String>, literalHasLocalGlyph: Bool) {
        if let text = expression as? String { return ([], hasLocalGlyph(text)) }
        guard let array = expression as? [Any] else { return ([], false) }
        if array.count == 2, array[0] as? String == "get", let key = array[1] as? String {
            return ([key], false)
        }
        var properties: Set<String> = []
        var literal = false
        // The first element names the operator, not text.
        for element in array.dropFirst() {
            let reads = textReads(element)
            properties.formUnion(reads.properties)
            literal = literal || reads.literalHasLocalGlyph
        }
        return (properties, literal)
    }
}
