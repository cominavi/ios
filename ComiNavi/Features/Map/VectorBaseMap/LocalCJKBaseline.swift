import Foundation

/// Puts the PBF glyphs of a venue label on the baseline of the kana and
/// kanji next to them.
///
/// MapLibre Native draws CJK ideographs, kana and Hangul with the device's
/// font (`LocalGlyphRasterizer`), and the rest of the label (digits, Latin
/// letters, punctuation) from the PBF glyphs. It places a local glyph half an
/// em lower than a PBF glyph, so in "東4ホール" the 4 stood above the kana.
///
/// A label with a local glyph draws its PBF glyphs from its font stack with
/// `fontStackSuffix`: the same glyphs moved down by that half em
/// (`Tools/MapGlyphs/make_baseline_glyphs.py`), onto the baseline of the
/// local glyphs. The label keeps its offset. Its collision box comes from the
/// line height, not from the glyphs, so the box and the local glyphs stay
/// where they were, and the moved digits land inside the box with them.
/// (Moving the label up by the half em would move its box up too, into the
/// boxes above it: the label of a station or an entrance then hid behind
/// the blocker of its own dot.)
///
/// A label without a local glyph keeps its font stack, so a Latin label
/// does not move. MapLibre's expressions cannot look inside a string, so
/// each feature carries a flag per text property (`prepared`), and a layer
/// tests the flags of the properties its `text-field` reads (`applied`).
enum LocalCJKBaseline {
    static let fontStackSuffix = "-LocalCJK"
    /// How far the `-LocalCJK` glyphs sit below the Americana glyphs.
    static let shiftEm = 0.5
    /// The font stacks that have bundled `-LocalCJK` copies.
    static let fontStacks: Set<String> = ["Americana-Bold", "Americana-Regular"]
    /// `<property>` + this is `true` on a feature whose `<property>` has a
    /// local glyph.
    static let flagSuffix = "@localCJK"

    /// Whether MapLibre Native draws a character of `text` with the device's
    /// font: `util::i18n::allowsFixedWidthGlyphGeneration` in 6.27, the CJK
    /// unified ideographs, hiragana, katakana and Hangul syllables.
    static func hasLocalGlyph(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            switch $0.value {
            case 0x3040...0x30FF, 0x4E00...0x9FFF, 0xAC00...0xD7AF: true
            default: false
            }
        }
    }

    /// Characters that neither the Americana glyphs nor MapLibre's local
    /// glyphs have, so MapLibre leaves them out ("東4〜6ホール" drew as
    /// "東46ホール"), and the Americana glyph that draws each one. The
    /// event layer's data keeps its official text; only the text that the
    /// map draws changes.
    static let drawableSubstitutes: [Character: Character] = [
        "\u{301C}": "\u{FF5E}",  // 〜 WAVE DASH → ～ FULLWIDTH TILDE
        "\u{3001}": "\u{FF64}",  // 、 → ､ HALFWIDTH IDEOGRAPHIC COMMA
        "\u{3002}": "\u{FF61}",  // 。 → ｡ HALFWIDTH IDEOGRAPHIC FULL STOP
    ]

    /// `text` with each character of `drawableSubstitutes` replaced.
    static func drawable(_ text: String) -> String {
        guard text.contains(where: { drawableSubstitutes[$0] != nil }) else { return text }
        return String(text.map { drawableSubstitutes[$0] ?? $0 })
    }

    /// A copy of the feature collection as MapLibre should draw it: every
    /// string property is `drawable`, and every one with a local glyph has
    /// its flag.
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
                let shown = drawable(text)
                if shown != text {
                    properties[key] = shown
                    changed = true
                }
                if hasLocalGlyph(shown) {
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
