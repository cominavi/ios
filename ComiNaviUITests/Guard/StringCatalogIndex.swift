import Foundation

/// The app's string catalogs, read from the source tree, for the guard's text
/// rules: is a text on screen an English string that has a translation, or a
/// format with an unfilled placeholder?
///
/// The guard runs on a simulator, which reads the Mac's files, so the
/// catalogs come straight from the repository (`#filePath`), not from the app.
struct StringCatalogIndex {
    /// One English string that the catalog translates into other languages.
    struct Entry {
        let english: String
        /// Language code to the translated values (a plural has several).
        let translations: [String: Set<String>]
        /// For a format: the English text as a whole-string pattern, and its
        /// longest literal part, which a text must contain to be tried.
        let pattern: NSRegularExpression?
        let literal: String
    }

    private(set) var exact: [String: [Entry]] = [:]
    private(set) var formats: [Entry] = []
    /// Every word of three letters or more in the English strings, lowercased:
    /// the app's English vocabulary.
    private(set) var vocabulary: Set<String> = []
    /// The Latin words each language's own strings keep ("Comic Market"
    /// in zh-Hans): English words that language uses on purpose.
    private(set) var keptWords: [String: Set<String>] = [:]

    /// `%@`, `%lld`, `%1$@`, `%.1f`: a placeholder that was never filled in.
    static let placeholder = try! NSRegularExpression(
        pattern: #"%(?:\d+\$)?(?:[-+#0]*\d*(?:\.\d+)?)(?:ll|l|h|hh|q|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA]"#
    )

    /// Reads every `.xcstrings` file under `ComiNavi/`.
    static func load(repository: URL = repositoryRoot) throws -> StringCatalogIndex {
        let folder = repository.appendingPathComponent("ComiNavi")
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else {
            throw CatalogError("cannot list \(folder.path)")
        }
        var index = StringCatalogIndex()
        for case let url as URL in files where url.pathExtension == "xcstrings" {
            try index.add(catalog: Data(contentsOf: url))
        }
        guard !index.exact.isEmpty else {
            throw CatalogError("no string catalog with English strings under \(folder.path)")
        }
        return index
    }

    /// The repository this file is in, on the Mac.
    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Guard
            .deletingLastPathComponent() // ComiNaviUITests
            .deletingLastPathComponent()
    }

    mutating func add(catalog data: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = json["strings"] as? [String: [String: Any]]
        else { throw CatalogError("not a string catalog") }
        let source = json["sourceLanguage"] as? String ?? "en"
        for (key, entry) in strings {
            if entry["shouldTranslate"] as? Bool == false { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            var values: [String: Set<String>] = [:]
            for (language, localization) in localizations {
                values[language] = Self.values(of: localization)
            }
            let englishValues = values[source].flatMap { $0.isEmpty ? nil : $0 } ?? [key]
            for english in englishValues {
                add(english: english, translations: values.filter { $0.key != source })
            }
        }
    }

    private mutating func add(english: String, translations: [String: Set<String>]) {
        // Too short or without a word to tell a language by ("OK", "·").
        guard english.range(of: #"[A-Za-z]{3,}"#, options: .regularExpression) != nil else { return }
        for (language, values) in translations {
            for value in values {
                keptWords[language, default: []].formUnion(Self.words(in: value).filter { $0.allSatisfy(\.isASCII) })
            }
        }
        if !translations.isEmpty {
            vocabulary.formUnion(Self.words(in: english.replacingOccurrences(
                of: Self.placeholder.pattern, with: " ", options: .regularExpression
            )))
        }
        let range = NSRange(english.startIndex..., in: english)
        if Self.placeholder.firstMatch(in: english, range: range) == nil {
            exact[english, default: []].append(Entry(english: english, translations: translations, pattern: nil, literal: english))
            return
        }
        // Each placeholder matches any text; everything else literally.
        var pattern = "^"
        var literal = ""
        var current = ""
        var last = english.startIndex
        for match in Self.placeholder.matches(in: english, range: range) {
            guard let matchRange = Range(match.range, in: english) else { continue }
            let piece = String(english[last ..< matchRange.lowerBound])
            pattern += NSRegularExpression.escapedPattern(for: piece) + ".+?"
            current = piece
            if current.count > literal.count { literal = current }
            last = matchRange.upperBound
        }
        let tail = String(english[last...])
        pattern += NSRegularExpression.escapedPattern(for: tail) + "$"
        if tail.count > literal.count { literal = tail }
        // A format that is all placeholders ("%@ · %@") says nothing.
        guard literal.range(of: #"[A-Za-z]{3,}"#, options: .regularExpression) != nil,
              let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        else { return }
        formats.append(Entry(english: english, translations: translations, pattern: regex, literal: literal))
    }

    private static func values(of localization: Any) -> Set<String> {
        guard let localization = localization as? [String: Any] else { return [] }
        var result: Set<String> = []
        if let unit = localization["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            result.insert(value)
        }
        if let variations = localization["variations"] as? [String: Any] {
            for case let group as [String: Any] in variations.values {
                for variant in group.values {
                    result.formUnion(values(of: variant))
                }
            }
        }
        return result
    }

    // MARK: - Rules

    /// A placeholder such as `%@` in a text on screen.
    func rawKeyProblem(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = Self.placeholder.firstMatch(in: text, range: range),
              let found = Range(match.range, in: text)
        else { return nil }
        // A percent sign right after a digit is a percentage, even with a
        // letter after it ("50%off"); a placeholder never follows a digit
        // in the app's formats.
        if text[found].count == 2, found.lowerBound > text.startIndex,
           text[text.index(before: found.lowerBound)].isNumber {
            return nil
        }
        return "the format placeholder \(text[found]) is not filled in"
    }

    /// The English catalog string the text shows, when the catalog has a
    /// different text for `language`. Accessibility labels join the texts of
    /// a row with ", ", so each part is checked too.
    func untranslatedEnglish(in text: String, language: String) -> String? {
        guard language != "en" else { return nil }
        let parts = [text] + text.components(separatedBy: ", ").filter { $0 != text }
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if let entries = exact[trimmed], let entry = entries.first(where: { translates($0, into: language, differingFrom: trimmed) }) {
                return entry.english
            }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for entry in formats where trimmed.contains(entry.literal) {
                if entry.pattern?.firstMatch(in: trimmed, range: range) != nil,
                   translates(entry, into: language, differingFrom: nil) {
                    return entry.english
                }
            }
        }
        return nil
    }

    /// Text from data, not from the catalog, that is English in another
    /// language: only Latin letters, digits and punctuation, at least two
    /// words of three letters or more, and at least two thirds of them words
    /// the app's English strings use ("Toilets (women)", "First aid room").
    /// A Latin circle name ("GLOOMY SUNDAY") seldom passes: its words are not
    /// the app's.
    func englishWords(in text: String, language: String) -> String? {
        guard language != "en" else { return nil }
        for part in [text] + text.components(separatedBy: ", ").filter({ $0 != text }) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.unicodeScalars.allSatisfy({ $0.isASCII || $0 == "–" || $0 == "’" }) else { continue }
            let words = Self.words(in: trimmed)
            guard words.count >= 2 else { continue }
            let kept = keptWords[language] ?? []
            let known = words.filter { vocabulary.contains($0) && !kept.contains($0) }.count
            if known * 3 >= words.count * 2 { return trimmed }
        }
        return nil
    }

    static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 3 }
    }

    private func translates(_ entry: Entry, into language: String, differingFrom text: String?) -> Bool {
        guard let values = entry.translations[language], !values.isEmpty else { return false }
        // The translation keeps the English ("Circle.ms", "X"): not a defect.
        return !values.contains(entry.english) && !(text.map(values.contains) ?? false)
    }
}

/// A string catalog that cannot be read. The guard's rule files build
/// without XCTest too (Scripts/guard-replay), so this is not SnapshotDriver's.
struct CatalogError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
