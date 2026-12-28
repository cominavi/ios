import CryptoKit
import Foundation

/// The rules that turn the names people type into items (design §3.1).
///
/// Every app version must compute the same key: sold-out and price marks
/// are stored under a hash of it, so two versions that normalized
/// differently would lose each other's marks. `SharedPlanItemKeyTests`
/// locks the rules with vectors.
enum SharedPlanItemKey {
    /// The board and writes that move marks must agree on when to include
    /// the price in the hash. Unpriced wants follow the first known price.
    struct PriceSplit {
        private let first: Int?

        init(_ prices: [Int?]) {
            let known = prices.compactMap { $0 }
            first = Set(known).count > 1 ? known.first : nil
        }

        func price(for listedPrice: Int?) -> Int? {
            first.map { listedPrice ?? $0 }
        }
    }

    /// NFKC, then every `White_Space` character removed, then the Unicode
    /// default lowercase mapping, then NFC.
    static func key(for name: String) -> String {
        let compatible = name.precomposedStringWithCompatibilityMapping
        var scalars = String.UnicodeScalarView()
        for scalar in compatible.unicodeScalars where !scalar.properties.isWhitespace {
            scalars.append(scalar)
        }
        return String(scalars).lowercased().precomposedStringWithCanonicalMapping
    }

    /// The first 12 hex characters of SHA-256 over the UTF-8 key, with
    /// U+001F and the price in yen appended for an item that is split by
    /// price. It names the item in communication keys (`so1.`, `pp.`).
    static func hash(key: String, splitPrice: Int?) -> String {
        var bytes = Data(key.utf8)
        if let splitPrice {
            bytes.append(contentsOf: Array("\u{1F}\(splitPrice)".utf8))
        }
        return SHA256.hash(data: bytes)
            .prefix(6)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Full-width ASCII (U+FF01–FF5E) and the ideographic space (U+3000)
    /// folded to half-width, for display only. Kana and kanji are untouched.
    static func displayName(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            switch scalar.value {
            case 0xFF01 ... 0xFF5E:
                scalars.append(Unicode.Scalar(scalar.value - 0xFEE0)!)
            case 0x3000:
                scalars.append(" ")
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// The key with punctuation and symbols (Unicode P* and S*) removed and
    /// hiragana folded to katakana, for "similar items" (design §5.9) and
    /// for keeping near-duplicates side by side (§3.1).
    static func looseKey(for name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in key(for: name).unicodeScalars {
            switch scalar.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation,
                 .closePunctuation, .initialPunctuation, .finalPunctuation,
                 .otherPunctuation, .mathSymbol, .currencySymbol,
                 .modifierSymbol, .otherSymbol:
                continue
            default:
                break
            }
            // Hiragana U+3041–3096 sit 0x60 below their katakana.
            if (0x3041 ... 0x3096).contains(scalar.value) {
                scalars.append(Unicode.Scalar(scalar.value + 0x60)!)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Equal loose keys, or one containing the other when the shorter has
    /// at least two characters.
    static func looselyMatches(_ left: String, _ right: String) -> Bool {
        let a = looseKey(for: left)
        let b = looseKey(for: right)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let (shorter, longer) = a.count <= b.count ? (a, b) : (b, a)
        return shorter.count >= 2 && longer.contains(shorter)
    }
}
