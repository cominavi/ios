import Darwin
import Foundation

enum JapaneseSearchNormalizer {
    private static let japaneseLocale = Locale(identifier: "ja_JP")

    static func normalize(_ value: String) -> String {
        if value.isEmpty { return "" }
        if let ascii = asciiFoldIfPureASCII(value) {
            return ascii
        }
        var folded = value.precomposedStringWithCompatibilityMapping
        if folded.utf8.contains(0xE3), folded.contains("\u{301C}") {
            folded = folded.replacingOccurrences(of: "\u{301C}", with: "~")
        }
        folded = folded.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: japaneseLocale
        )
        let needsHiraganaMapping = folded.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x3041...0x3094).contains(v) || (0x309D...0x309E).contains(v)
        }
        guard needsHiraganaMapping else {
            return folded.precomposedStringWithCanonicalMapping
        }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(folded.unicodeScalars.count)
        for scalar in folded.unicodeScalars {
            let v = scalar.value
            if (0x3041...0x3094).contains(v) || (0x309D...0x309E).contains(v),
               let katakana = UnicodeScalar(v + 0x60)
            {
                scalars.append(katakana)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars).precomposedStringWithCanonicalMapping
    }

    private static func asciiFoldIfPureASCII(_ value: String) -> String? {
        var hasUpper = false
        let contiguousIsASCII = value.utf8.withContiguousStorageIfAvailable { buffer -> Bool in
            for byte in buffer {
                if byte >= 0x80 { return false }
                if byte >= 0x41 && byte <= 0x5A { hasUpper = true }
            }
            return true
        }
        let isASCII: Bool
        if let contiguousIsASCII {
            isASCII = contiguousIsASCII
        } else {
            var ascii = true
            for byte in value.utf8 {
                if byte >= 0x80 {
                    ascii = false
                    break
                }
                if byte >= 0x41 && byte <= 0x5A { hasUpper = true }
            }
            isASCII = ascii
        }
        guard isASCII else { return nil }
        guard hasUpper else { return value }
        var bytes = Array(value.utf8)
        for index in bytes.indices {
            let byte = bytes[index]
            if byte >= 0x41 && byte <= 0x5A {
                bytes[index] = byte + 32
            }
        }
        return String(decoding: bytes, as: UTF8.self)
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
