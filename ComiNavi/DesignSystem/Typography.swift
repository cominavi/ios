import SwiftUI

// Type roles. Each maps to a Dynamic Type text style, so text scales with the
// user's setting. Do not use `.system(size:)` outside the documented exceptions
// in docs/design-system.md (map chrome drawn at a fixed scale, venue badges).

extension Font {
    /// A section title inside a scrolling screen.
    static var sectionTitle: Font { .title3.weight(.semibold) }
    /// The title of a card, a row, or a large action.
    static var rowTitle: Font { .headline }
    /// The secondary line of a row or a card.
    static var rowSubtitle: Font { .subheadline }
    /// Metadata such as dates, counts, and hall names.
    static var meta: Font { .footnote }
    /// Badge and chip-count text.
    static var badge: Font { .caption2.weight(.semibold) }
    /// Button titles in regular-size buttons and chips.
    static var control: Font { .subheadline.weight(.semibold) }
    /// Button titles in large primary buttons.
    static var largeControl: Font { .headline }
    /// Space codes such as `東A01a`. Digits keep one width, so codes align.
    static var spaceCode: Font { .headline.monospacedDigit() }
    /// The hero title of a one-message screen: a full-screen focused state
    /// (`FocusedActionSurface`) such as "Downloading catalog", the Shared
    /// Plans intro, or the Delete Account sheet. A documented exception to the type
    /// roles: the rounded large title is the identity of these one-message
    /// screens. It still scales with Dynamic Type.
    static var focusedSurfaceTitle: Font {
        .system(.largeTitle, design: .rounded, weight: .bold)
    }
}

extension View {
    /// Lets multiline text grow to its full height instead of truncating when
    /// a parent proposes a limited height. Use on every body paragraph,
    /// caption, and subtitle that may wrap.
    func wrapsFully() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }

    /// Keeps a short label on one line at its ideal width. Use only for
    /// tokens that must never wrap and that are short by design: badges,
    /// counts, space codes. Never use it on sentences or translated titles.
    func singleLineToken() -> some View {
        lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// The hero title of a one-message screen (`Font.focusedSurfaceTitle`).
    /// It stops growing at AX1. At AX3 and larger, one word such as
    /// "Downloading" is wider than an iPhone and breaks inside the word
    /// ("Download- / ing", cominavi/cominavi#110 PA20); at AX2 the phrase
    /// "ダウンロード中…" is wider than the line and its "…" stands alone on
    /// the last line (PA22).
    func focusedSurfaceTitleStyle() -> some View {
        font(.focusedSurfaceTitle)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Korean wraps between words, as a `UILabel` with Hangul word priority
    /// does. Under a Korean app language SwiftUI `Text` breaks between any
    /// two characters and ignores word joiners (U+2060), so "グッズセット을(를)"
    /// broke as "グッズセッ / ト" and "을 / (를)". English typesetting
    /// breaks Korean at its spaces and keeps joined characters together.
    /// Other languages are unchanged. Use on a sentence that holds a name or
    /// a particle with a choice, such as an Activity line.
    func koreanWordWrap() -> some View {
        modifier(KoreanWordWrap())
    }

    /// Keeps a Latin word such as "Circle.ms" whole under a Chinese or
    /// Korean app language. There SwiftUI `Text` may break the word after
    /// its full stop and ignores word joiners (U+2060): the button read
    /// "关联 Circle. / ms 账户" at accessibility sizes (cominavi/cominavi#110
    /// PA18). English typesetting breaks at spaces and between ideographs
    /// and keeps the word together. Japanese and English are unchanged.
    func latinWordWrap() -> some View {
        modifier(LatinWordWrap())
    }
}

private struct LatinWordWrap: ViewModifier {
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        switch locale.language.languageCode {
        case .chinese?, .korean?:
            content.typesettingLanguage(Locale.Language(identifier: "en"))
        default:
            content
        }
    }
}

private struct KoreanWordWrap: ViewModifier {
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        if locale.language.languageCode == .korean {
            content.typesettingLanguage(Locale.Language(identifier: "en"))
        } else {
            content
        }
    }
}

/// Text helpers that stop a line break inside a unit that must stay whole,
/// such as a space code (`東A01a`), a hall name (`West 1–2`), or a date
/// (`Aug 11`). The text can still wrap before or after the unit.
enum NonBreaking {
    /// U+00A0 NO-BREAK SPACE.
    static let space: Character = "\u{00A0}"
    /// U+2060 WORD JOINER. It has no width and forbids a break at its position.
    static let wordJoiner: Character = "\u{2060}"

    /// Replaces ordinary spaces with no-break spaces. Use for Latin-script
    /// units such as "Aug 11" or "West 1–2".
    static func spaces(_ text: String) -> String {
        String(text.map { $0 == " " ? space : $0 })
    }

    /// Replaces each space next to a digit with a no-break space, so a
    /// count stays with its words: "No buyer yet for 1 of 4" can break
    /// only before "for 1 of 4". Other spaces stay.
    static func counts(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for (index, character) in characters.enumerated() {
            let touchesDigit = (index > 0 && characters[index - 1].isNumber)
                || (index + 1 < characters.count && characters[index + 1].isNumber)
            result.append(character == " " && touchesDigit ? space : character)
        }
        return result
    }

    /// Joins every character with a word joiner and replaces spaces with
    /// no-break spaces. Use for CJK space codes such as "西あ01a", where the
    /// line breaker otherwise may break between any two characters. Use the
    /// result for display only: copy and search the original string.
    static func unit(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count * 2)
        var previous: Character?
        for character in text {
            // A text that has joiners already keeps one between two characters.
            if let previous, previous != wordJoiner, character != wordJoiner {
                result.append(wordJoiner)
            }
            previous = character
            result.append(character == " " ? space : character)
        }
        return result
    }
}

/// Tells Japanese text from other text, to set it with Japanese glyphs and
/// line breaks in an app language that is not Japanese.
enum JapaneseText {
    /// True when the text has kana and no Hangul. Kanji alone can be
    /// Chinese, so it does not count.
    static func isLikely(_ text: String) -> Bool {
        var hasKana = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:
                return false
            case 0x3041...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F:
                hasKana = true
            default:
                break
            }
        }
        return hasKana
    }
}

/// Full-width Latin letters, digits and punctuation (Ｕ+FF01–FF5E) as
/// their ASCII forms, for display. A name typed as "ｃｏｌｏｒｆｕｌ　ｒａｂｂｉｔｓ"
/// is drawn letter-spaced, and the line breaker may break it between any two
/// letters, as it does CJK text; folded, it wraps at its spaces. An
/// ideographic space between two folded characters becomes a space. Kana,
/// kanji and the full-width forms of other scripts stay. Display only:
/// search and copy the original string.
enum FullWidthLatin {
    static func folded(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        guard scalars.contains(where: { (0xFF01...0xFF5E).contains($0.value) }) else { return text }
        func fold(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
            (0xFF01...0xFF5E).contains(scalar.value)
                ? Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
                : scalar
        }
        func isFoldedLatin(_ index: Int) -> Bool {
            guard scalars.indices.contains(index) else { return false }
            let value = fold(scalars[index]).value
            return (0x21...0x7E).contains(value)
        }
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if scalar.value == 0x3000, isFoldedLatin(index - 1), isFoldedLatin(index + 1) {
                result.append(" ")
            } else {
                result.append(fold(scalar))
            }
        }
        return String(result)
    }
}

extension Text {
    /// A text view that never breaks inside `unit`. See `NonBreaking.unit(_:)`.
    init(nonBreaking unit: String) {
        self.init(verbatim: NonBreaking.unit(unit))
    }
}
