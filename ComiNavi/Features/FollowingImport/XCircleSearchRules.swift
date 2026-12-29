import Foundation

/// Where a matched circle sits, in walking order: day, hall, block, space.
struct XCircleSearchPlace: Comparable, Hashable, Sendable {
    let day: Int
    let hallOrder: Int
    let blockOrder: Int
    let spaceNumber: Int
    let subspace: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.day, lhs.hallOrder, lhs.blockOrder, lhs.spaceNumber, lhs.subspace)
            < (rhs.day, rhs.hallOrder, rhs.blockOrder, rhs.spaceNumber, rhs.subspace)
    }

    /// Two places share a results section when they are on the same day in
    /// the same hall.
    func sharesSection(with other: Self) -> Bool {
        day == other.day && hallOrder == other.hallOrder
    }
}

/// What went wrong with a search, in words a person can act on. The
/// service's error codes map to these; an unknown code says the search did
/// not finish.
enum XCircleSearchIssue: Equatable, Sendable {
    case notSignedIn
    case rateLimited(until: Date?)
    case tooManyFollows
    case offline
    case didNotFinish
    case notSaved

    init(_ error: any Error) {
        if let apiError = error as? FollowingImportAPIError {
            switch apiError {
            case .notLoggedIn:
                self = .notSignedIn
            case .invalidResponse:
                self = .didNotFinish
            case .server(let code, _, let nextAllowedAt):
                switch code {
                case "import_cooldown", "following_import_rate_limited", "rate_limited":
                    self = .rateLimited(until: nextAllowedAt)
                case "twitter_following_limit_exceeded": self = .tooManyFollows
                default: self = .didNotFinish
                }
            }
            return
        }
        if let urlError = error as? URLError,
           [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlError.code)
        {
            self = .offline
            return
        }
        self = .didNotFinish
    }

    /// False when trying again now cannot help.
    var canRetry: Bool {
        switch self {
        case .notSignedIn, .rateLimited, .tooManyFollows: false
        case .offline, .didNotFinish, .notSaved: true
        }
    }

    var message: String {
        switch self {
        case .notSignedIn:
            String(localized: "Sign in to ComiNavi to search.", table: "Profile")
        case .rateLimited(let until?):
            String(
                localized: "You can search again at \(XCircleSearchRules.availableTimeText(until)).",
                table: "Profile"
            )
        case .rateLimited(nil):
            String(localized: "You can search once every 6 hours. Try again later.", table: "Profile")
        case .tooManyFollows:
            String(
                localized: "This account follows more than 5,000 accounts, more than a search can check.",
                table: "Profile"
            )
        case .offline:
            String(localized: "You're offline. Connect to the internet and try again.", table: "Profile")
        case .didNotFinish:
            String(localized: "The search didn't finish. Try again in a few minutes.", table: "Profile")
        case .notSaved:
            // "device": the issue has no main actor to ask which one it is on
            // (cominavi/cominavi#110 PA24).
            String(localized: "The results couldn't be saved on this device. Try again.", table: "Profile")
        }
    }
}

enum XCircleSearchRules {
    /// The X username without "@", lowercased, or nil when X would not
    /// accept it: letters, digits and "_", up to 15.
    static func normalizedUserName(_ value: String) -> String? {
        var name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("@") { name.removeFirst() }
        guard (1 ... 15).contains(name.count),
              name.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") })
        else { return nil }
        return name.lowercased()
    }

    /// Matches start selected unless the circle is already a favorite:
    /// favorites keep their colour and are never in the selection.
    static func defaultSelection(matchIDs: [Int], favoriteIDs: Set<Int>) -> Set<Int> {
        Set(matchIDs).subtracting(favoriteIDs)
    }

    /// The matches that "Add to Favorites" writes: selected and not yet a
    /// favorite.
    static func idsToAdd(selection: Set<Int>, favoriteIDs: Set<Int>) -> Set<Int> {
        selection.subtracting(favoriteIDs)
    }

    /// A search's matches stay in review, with their checkboxes and "Add to
    /// Favorites", until the person adds from that search. Results stored
    /// on this iPhone therefore open in review after a relaunch when nothing
    /// was added from them yet. With every match already a favorite there is
    /// nothing to review.
    static func isReviewing(
        importedAt: Date?,
        addedFromSearchAt: Date?,
        matchIDs: Set<Int>,
        favoriteIDs: Set<Int>
    ) -> Bool {
        guard let importedAt else { return false }
        if let addedFromSearchAt, abs(addedFromSearchAt.timeIntervalSince(importedAt)) < 1 {
            return false
        }
        return !matchIDs.subtracting(favoriteIDs).isEmpty
    }

    /// Groups items into results sections by day and hall, in walking order.
    /// Items without a place come last, in one section.
    static func sections<Item>(
        _ items: [Item],
        place: (Item) -> XCircleSearchPlace?
    ) -> [[Item]] {
        let placed = items.compactMap { item in place(item).map { (item, $0) } }
            .sorted { $0.1 < $1.1 }
        var sections: [[Item]] = []
        var lastPlace: XCircleSearchPlace?
        for (item, itemPlace) in placed {
            if let lastPlace, itemPlace.sharesSection(with: lastPlace) {
                sections[sections.count - 1].append(item)
            } else {
                sections.append([item])
            }
            lastPlace = itemPlace
        }
        let unplaced = items.filter { place($0) == nil }
        if !unplaced.isEmpty { sections.append(unplaced) }
        return sections
    }

    /// "20:02" today, otherwise the date too.
    static func availableTimeText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
