import Foundation

/// Finds catalog circles for Add to Plan (design §5.8): by name, kana or pen
/// name on every day of the Comiket, and by space, with a space-like query
/// ("a04", "東A04", "A04a") putting the circles at that space first.
struct SharedPlanCircleSearch: Sendable {
    struct Entry: Equatable, Sendable {
        let wcID: Int
        let day: Int
        let blockName: String
        let spaceNumber: Int
        /// 0 for the a side, 1 for the b side.
        let subspace: Int
        /// The circle has both sides of the table ("A05a+b").
        let isCombinedAB: Bool
        /// The circle name, normalized for search.
        let name: String
        /// The name, kana and pen name, normalized for search.
        let text: String

        init(
            wcID: Int,
            day: Int,
            blockName: String,
            spaceNumber: Int,
            subspace: Int,
            isCombinedAB: Bool = false,
            name: String,
            kana: String?,
            penName: String?
        ) {
            self.wcID = wcID
            self.day = day
            self.blockName = blockName
            self.spaceNumber = spaceNumber
            self.subspace = subspace
            self.isCombinedAB = isCombinedAB
            self.name = JapaneseSearchNormalizer.normalize(name)
            text = JapaneseSearchNormalizer.searchableText([name, kana ?? "", penName ?? ""])
        }
    }

    /// Entries in catalog order: day, block, space, side.
    let entries: [Entry]
    var limit = 50

    init(entries: [Entry], limit: Int = 50) {
        self.entries = entries.sorted {
            ($0.day, $0.blockName, $0.spaceNumber, $0.subspace)
                < ($1.day, $1.blockName, $1.spaceNumber, $1.subspace)
        }
        self.limit = limit
    }

    /// Public circle IDs, best first: the space the query names, then names
    /// that start with the query, then names, kana and pen names that
    /// contain every word of it.
    func results(for query: String) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var ordered: [Int] = []
        var seen: Set<Int> = []
        func append(_ entry: Entry) {
            guard ordered.count < limit, seen.insert(entry.wcID).inserted else { return }
            ordered.append(entry.wcID)
        }

        if let code = ComiketSpaceCodeQuery.parse(trimmed) {
            let atSpace = entries.filter { entry in
                (code.day == nil || code.day == entry.day)
                    && entry.spaceNumber == code.spaceNumber
                    && (code.subspace == nil || code.subspace == entry.subspace || entry.isCombinedAB)
            }
            // Block letters are case-sensitive; any case is the fallback.
            let exact = atSpace.filter { code.matches(blockName: $0.blockName) }
            let matching = exact.isEmpty
                ? atSpace.filter { code.matches(blockName: $0.blockName, ignoringCase: true) }
                : exact
            matching.forEach(append)
        }

        let terms = JapaneseSearchNormalizer.normalizedTerms(in: trimmed)
        guard let first = terms.first else { return ordered }
        let matching = entries.filter { entry in terms.allSatisfy(entry.text.contains) }
        matching.filter { $0.name.hasPrefix(first) }.forEach(append)
        matching.forEach(append)
        return ordered
    }
}
