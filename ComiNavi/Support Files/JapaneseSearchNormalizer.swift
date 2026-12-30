import Darwin
import Foundation

enum JapaneseSearchNormalizer {
    static func normalize(_ value: String) -> String {
        let folded = value
            .precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{301C}", with: "~")
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "ja_JP")
            )
        let katakana = folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
        return katakana.precomposedStringWithCanonicalMapping
    }

    static func containsNormalizedTerm(
        _ term: String,
        utf8 termUTF8: [UInt8],
        in normalizedText: String
    ) -> Bool {
        guard let firstByte = termUTF8.first else { return true }
        let needleCount = termUTF8.count
        let byteMatched: Bool = normalizedText.utf8.withContiguousStorageIfAvailable { buffer in
            guard let base = buffer.baseAddress, buffer.count >= needleCount else { return false }
            let lastStart = buffer.count - needleCount
            return termUTF8.withUnsafeBufferPointer { needle in
                guard let needleBase = needle.baseAddress else { return true }
                var offset = 0
                while offset <= lastStart {
                    guard let found = memchr(base + offset, Int32(firstByte), lastStart - offset + 1) else {
                        return false
                    }
                    let matchPtr = found.assumingMemoryBound(to: UInt8.self)
                    if needleCount == 1 || memcmp(matchPtr + 1, needleBase + 1, needleCount - 1) == 0 {
                        return true
                    }
                    offset = base.distance(to: matchPtr) + 1
                }
                return false
            }
        } ?? normalizedText.contains(term)
        return byteMatched && normalizedText.contains(term)
    }

    static func normalizedTerms(in value: String) -> [String] {
        normalize(value)
            .split(whereSeparator: \.isWhitespace)
            .map { term in
                let stripped = term.drop(while: { $0 == "@" })
                return stripped.isEmpty ? String(term) : String(stripped)
            }
    }

    static func searchableText(_ values: [String]) -> String {
        normalize(values.joined(separator: "\n"))
    }

    static func containsAll(_ normalizedTerms: [String], in values: [String]) -> Bool {
        let text = searchableText(values)
        return normalizedTerms.allSatisfy { term in
            containsNormalizedTerm(term, utf8: Array(term.utf8), in: text)
        }
    }
}
