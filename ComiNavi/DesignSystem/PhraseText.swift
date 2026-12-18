import SwiftUI

/// A large title that breaks only between phrases.
///
/// Japanese and Chinese break between any two characters, and the system
/// split large titles mid-phrase: "カタログを開いて / います…",
/// "カタログを利用 / できません". A translation marks the places where its
/// title may break with U+200B ZERO WIDTH SPACE
/// ("カタログを\u{200B}開いています…"). `PhraseText` lays the phrases out
/// in rows, as words wrap: a phrase that does not fit after the one before
/// it starts the next row whole. A phrase wider than a row wraps inside
/// itself, which happens only at the largest text sizes.
///
/// Korean marks its phrases too, after the space that ends a phrase
/// ("카탈로그를 \u{200B}이용할 수 없습니다"): the system broke that title
/// as "카탈로그를 이용할 / 수 없습니다". The space stays at the end of its
/// phrase, so two phrases on one row keep their gap.
///
/// A title without a mark, such as English, is one ordinary `Text` and
/// wraps at its spaces. Word joiners do not do this job: the text system
/// ignored them in these titles and broke "ま / す…".
struct PhraseText: View {
    private let phrases: [String]
    private var alignment = HorizontalAlignment.leading

    init(_ title: String) {
        phrases = Self.phrases(of: title)
    }

    /// A short title that breaks only at its spaces, its rows aligned as
    /// given. A word in it such as "Circle.ms" stays whole unless it is
    /// wider than a row: SwiftUI `Text` broke a Chinese button title as
    /// "关联 Circle. / ms 账户" at accessibility sizes, under any
    /// typesetting language and with word joiners (cominavi/cominavi#110
    /// PA18). A title without a space, such as Japanese, is one `Text`.
    init(breakingAtSpaces title: String, alignment: HorizontalAlignment = .leading) {
        phrases = Self.words(of: title)
        self.alignment = alignment
    }

    var body: some View {
        if phrases.count < 2 {
            Text(verbatim: phrases.first ?? "")
        } else {
            PhraseRowsLayout(alignment: alignment) {
                ForEach(Array(phrases.enumerated()), id: \.offset) { _, phrase in
                    Text(verbatim: phrase)
                }
            }
            // One text element for VoiceOver, without the marks.
            .accessibilityRepresentation {
                Text(verbatim: phrases.joined())
            }
        }
    }

    /// U+200B ZERO WIDTH SPACE: where a translated title may break.
    nonisolated static let boundary: Character = "\u{200B}"

    /// The phrases of a title, split at its marks. Empty phrases are dropped.
    nonisolated static func phrases(of title: String) -> [String] {
        let phrases = title.split(separator: boundary).map(String.init)
        return phrases.isEmpty ? [title] : phrases
    }

    /// The words of a title, each with the spaces after it, so words that
    /// share a row stay apart.
    nonisolated static func words(of title: String) -> [String] {
        var words: [String] = []
        var word = ""
        for character in title {
            if character != " ", word.last == " " {
                words.append(word)
                word = ""
            }
            word.append(character)
        }
        if !word.isEmpty { words.append(word) }
        return words.isEmpty ? [title] : words
    }
}

extension String {
    /// The title without its phrase marks, for a use that is not a
    /// `PhraseText`: an accessibility label, an inline label, a message.
    /// A mark there does nothing visible, but it is layout markup that does
    /// not belong in the string.
    nonisolated var withoutPhraseMarks: String {
        String(filter { $0 != PhraseText.boundary })
    }
}

/// Places phrases left to right, starting a new row when the next phrase
/// does not fit. The phrases set their own line height, so rows sit with
/// the spacing of the lines of one paragraph.
struct PhraseRowsLayout: Layout {
    /// Where a row shorter than the widest one stands: leading or centred.
    var alignment = HorizontalAlignment.leading

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        arrangement(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let arrangement = arrangement(width: bounds.width, subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    /// The rows of phrases with these single-line widths: each row holds
    /// as many phrases as fit, and always at least one.
    static func rows(widths: [CGFloat], maxWidth: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var x: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if index > start, x + width > maxWidth {
                rows.append(start..<index)
                start = index
                x = 0
            }
            x += width
        }
        if start < widths.count {
            rows.append(start..<widths.count)
        }
        return rows
    }

    private func arrangement(
        width: CGFloat,
        subviews: Subviews
    ) -> (size: CGSize, frames: [CGRect]) {
        var sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        // A phrase wider than a row wraps inside itself at the row's width.
        for index in sizes.indices where sizes[index].width > width {
            var size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            size.width = min(size.width, width)
            sizes[index] = size
        }

        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        var y: CGFloat = 0
        var usedWidth: CGFloat = 0
        var rowWidths: [(row: Range<Int>, width: CGFloat)] = []
        for row in Self.rows(widths: sizes.map(\.width), maxWidth: width) {
            var x: CGFloat = 0
            var rowHeight: CGFloat = 0
            for index in row {
                frames[index] = CGRect(origin: CGPoint(x: x, y: y), size: sizes[index])
                x += sizes[index].width
                rowHeight = max(rowHeight, sizes[index].height)
            }
            usedWidth = max(usedWidth, x)
            rowWidths.append((row, x))
            y += rowHeight
        }
        let size = CGSize(width: min(usedWidth, width), height: y)
        if alignment == .center {
            for (row, rowWidth) in rowWidths {
                let inset = max(0, (size.width - rowWidth) / 2)
                for index in row { frames[index].origin.x += inset }
            }
        }
        return (size, frames)
    }
}
