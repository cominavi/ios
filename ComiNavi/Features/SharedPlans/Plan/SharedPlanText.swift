import Foundation

/// The words of the Shared Plans board (design §2, §3.3, §5.3.5). Every
/// sentence is about people and says what is true now; the UI never says
/// request, assign, allocation, fulfil, conflict or sync.
///
/// Pure functions of the board, so the same item reads the same on the Plan
/// screen, the Circle screen, the item sheet and in VoiceOver.
enum SharedPlanText {
    // MARK: People

    /// A member's name as rows show it: "You" for the person holding the
    /// phone, "(left)" after someone who left the plan.
    static func name(_ userID: String, in board: SharedPlanBoard, subject: Bool = true) -> String {
        if userID == board.me {
            return subject
                ? String(localized: "You", table: "SharedPlans", comment: "The person holding the phone, starting a sentence or on a chip")
                : String(localized: "you", table: "SharedPlans", comment: "The person holding the phone, inside a sentence: Bought by you")
        }
        guard let member = board.member(userID) else {
            return String(localized: "Someone", table: "SharedPlans", comment: "A person the plan no longer knows")
        }
        return member.isActive
            ? member.displayName
            : String(localized: "\(member.displayName) (left)", table: "SharedPlans", comment: "A person who left the plan")
    }

    /// The bare display name, without "(left)", for sentences that already
    /// say someone left.
    static func plainName(_ userID: String, in board: SharedPlanBoard) -> String {
        if userID == board.me { return name(userID, in: board) }
        return board.member(userID)?.displayName
            ?? String(localized: "Someone", table: "SharedPlans", comment: "A person the plan no longer knows")
    }

    /// You first, then the others in the order given.
    private static func meFirst(_ userIDs: [String], me: String?) -> [String] {
        guard let me, userIDs.contains(me) else { return userIDs }
        return [me] + userIDs.filter { $0 != me }
    }

    // MARK: Money and counts

    /// " · " in English, 「・」 in Japanese.
    static var separator: String {
        String(localized: " · ", table: "SharedPlans", comment: "Separator between parts of one line")
    }

    /// "¥3,000" / 「3,000円」.
    static func yen(_ amount: Int) -> String {
        let digits = amount.formatted(.number.grouping(.automatic))
        return String(localized: "¥\(digits)", table: "SharedPlans", comment: "A price in yen; the argument is the grouped number")
    }

    /// " ×2" from two copies; nothing for one (§2).
    static func quantitySuffix(_ quantity: Int) -> String? {
        quantity >= 2 ? "×\(quantity)" : nil
    }

    /// "Sold out · 1 of 2 bought" with no-break spaces inside the count,
    /// so a status that wraps breaks after the separator and never between
    /// "2 of" and "4 bought".
    static func keepingCountTogether(_ text: String) -> String {
        guard let separator = text.firstIndex(where: { $0 == "·" || $0 == "\u{30FB}" }) else { return text }
        let start = text.index(after: separator)
        let tail = text[start...]
        let gap = tail.prefix { $0 == " " }
        let count = tail.dropFirst(gap.count).replacingOccurrences(of: " ", with: "\u{00A0}")
        return text[..<start] + gap + count
    }

    /// An item and its copies as one unit: a no-break space before "×2"
    /// in English and Korean, none in Japanese and Chinese (§5.2.4). One
    /// copy is the name alone. A short name is kept whole too, since a
    /// Japanese name may otherwise break between any two characters.
    static func withCopies(_ name: String, _ copies: Int) -> String {
        let name = keepingWhole(name)
        guard copies >= 2 else { return name }
        return String(localized: "\(name) ×\(copies)", table: "SharedPlans", comment: "An item and how many copies, like Book ×2; the two stay on one line")
    }

    /// The longest name kept on one line; a longer one wraps as usual.
    static let wholeNameLimit = 12

    /// "新刊セット" with a word joiner (U+2060) between its characters, so a
    /// sentence wraps before or after it, not inside. Spaces still break.
    static func keepingWhole(_ name: String) -> String {
        guard name.count <= wholeNameLimit else { return name }
        var result = ""
        var previous: Character?
        for character in name {
            if let previous, !previous.isWhitespace, !character.isWhitespace,
               previous != NonBreaking.wordJoiner, character != NonBreaking.wordJoiner
            {
                result.append("\u{2060}")
            }
            result.append(character)
            previous = character
        }
        return result
    }

    // MARK: Status (§3.3)

    /// The glyph that starts an item's status line. It is never a face.
    enum Glyph: Equatable, Sendable {
        case decision
        case soldOut
        case bought
        case buying
        case needsBuyer

        var systemName: String {
            switch self {
            case .decision: "exclamationmark.triangle.fill"
            case .soldOut: "xmark.circle"
            case .bought: "checkmark.circle.fill"
            case .buying: "bag"
            case .needsBuyer: "circle.dashed"
            }
        }
    }

    static func glyph(for status: SharedPlanBoard.Status) -> Glyph {
        switch status {
        case .needsDecision: .decision
        case .soldOut: .soldOut
        case .bought: .bought
        case .buying: .buying
        case .needsBuyer: .needsBuyer
        }
    }

    /// The status line of an item row, as one sentence.
    static func status(_ status: SharedPlanBoard.Status, in board: SharedPlanBoard) -> String {
        switch status {
        case let .needsDecision(buyers):
            let ordered = meFirst(buyers, me: board.me)
            if ordered.count == 2 {
                let first = name(ordered[0], in: board)
                let second = name(ordered[1], in: board, subject: false)
                return String(localized: "\(first) and \(second) both buying", table: "SharedPlans", comment: "Two people both said they would buy the same want")
            }
            return String(localized: "Friends' changes differ", table: "SharedPlans", comment: "Item status: friends disagree and someone has to choose")

        case let .soldOut(reporter, bought, wanted, wholeCircle):
            if bought > 0, !wholeCircle {
                return keepingCountTogether(String(localized: "Sold out · \(bought) of \(wanted) bought", table: "SharedPlans", comment: "Item status: sold out after some copies were bought"))
            }
            if wholeCircle {
                if let reporter {
                    let who = name(reporter, in: board)
                    return String(localized: "Sold out (whole circle) · \(who)", table: "SharedPlans", comment: "Item status: everything at the circle sold out, reported by this person")
                }
                return String(localized: "Sold out (whole circle)", table: "SharedPlans", comment: "Item status: everything at the circle sold out")
            }
            if let reporter {
                let who = name(reporter, in: board)
                return String(localized: "Sold out · \(who)", table: "SharedPlans", comment: "Item status: sold out, reported by this person")
            }
            return String(localized: "Sold out", table: "SharedPlans", comment: "Item status")

        case let .bought(buyers):
            let ordered = meFirst(buyers, me: board.me)
            switch ordered.count {
            case 1 where ordered[0] == board.me:
                return String(localized: "Bought by you", table: "SharedPlans", comment: "Item status")
            case 1:
                let who = name(ordered[0], in: board)
                return String(localized: "Bought by \(who)", table: "SharedPlans", comment: "Item status")
            case 2:
                let first = name(ordered[0], in: board, subject: false)
                let second = name(ordered[1], in: board, subject: false)
                return String(localized: "Bought by \(first) and \(second)", table: "SharedPlans", comment: "Item status: two people bought it")
            default:
                return String(localized: "All bought", table: "SharedPlans", comment: "Item status: three or more people bought it, or nobody's copy can be named")
            }

        case let .buying(buyers, bought, wanted):
            let ordered = meFirst(buyers, me: board.me)
            var sentence: String
            switch ordered.count {
            case 1:
                let isMe = ordered[0] == board.me
                let who = name(ordered[0], in: board)
                // "Both" and "all 3" only while nothing is bought: after
                // that the one named is buying what is left, not every copy.
                if bought == 0, wanted >= 3 {
                    sentence = isMe
                        ? String(localized: "You're buying all \(wanted)", table: "SharedPlans", comment: "Item status: you are buying every copy, three or more")
                        : String(localized: "\(who) is buying all \(wanted)", table: "SharedPlans", comment: "Item status: one person is buying every copy, three or more")
                } else if bought == 0, wanted == 2 {
                    sentence = isMe
                        ? String(localized: "You're buying both", table: "SharedPlans", comment: "Item status: you are buying both copies")
                        : String(localized: "\(who) is buying both", table: "SharedPlans", comment: "Item status: one person is buying both copies")
                } else {
                    sentence = isMe
                        ? String(localized: "You're buying", table: "SharedPlans", comment: "Item status")
                        : String(localized: "\(who) is buying", table: "SharedPlans", comment: "Item status")
                }
            case 2:
                let first = name(ordered[0], in: board)
                let second = name(ordered[1], in: board, subject: false)
                sentence = String(localized: "\(first) and \(second) are buying", table: "SharedPlans", comment: "Item status: two people are buying")
            default:
                sentence = String(localized: "\(ordered.count) people are buying", table: "SharedPlans", comment: "Item status: three or more people are buying")
            }
            if bought > 0 {
                sentence += keepingCountTogether(String(localized: " · \(bought) of \(wanted) bought", table: "SharedPlans", comment: "Appended to a buying status when some copies are bought; starts with a separator"))
            }
            return sentence

        case let .needsBuyer(reason):
            if case let .buyerLeft(userID) = reason {
                let who = plainName(userID, in: board)
                return String(localized: "Needs a buyer (\(who) left)", table: "SharedPlans", comment: "Item status: the buyer left the plan")
            }
            return String(localized: "No buyer yet", table: "SharedPlans", comment: "Item status: nobody is buying one or more copies")
        }
    }

    /// The status line of an item, with how many copies have no buyer:
    /// "No buyer yet for 1 of 4" (§3.3). A status that only says someone's
    /// copy needs a buyer left people asking how many (owner feedback
    /// 2026-12-18).
    static func status(of item: SharedPlanBoard.Item, wcID: Int, in board: SharedPlanBoard) -> String {
        if case .needsDecision = item.status {
            return decisionStatus(of: item, wcID: wcID, in: board)
        }
        guard case let .needsBuyer(reason) = item.status else { return status(item.status, in: board) }
        if case .buyerLeft = reason { return status(item.status, in: board) }
        let open = item.wants.reduce(0) { $0 + $1.unclaimed }
        let wanted = item.wanted
        if open < wanted, open > 0 {
            return NonBreaking.counts(String(localized: "No buyer yet for \(open) of \(wanted)", table: "SharedPlans", comment: "Item status: this many of the wanted copies have no buyer; the arguments are counts"))
        }
        if wanted >= 2 {
            return NonBreaking.counts(String(localized: "No buyer yet for all \(wanted)", table: "SharedPlans", comment: "Item status: none of the wanted copies has a buyer; the argument is a count of two or more"))
        }
        return status(item.status, in: board)
    }

    /// What there is to decide, in a few words: the row never says only
    /// "Needs a decision" (owner feedback 2026-12-18).
    static func decisionStatus(of item: SharedPlanBoard.Item, wcID: Int, in board: SharedPlanBoard) -> String {
        if case let .needsDecision(buyers) = item.status, buyers.count == 2 {
            return status(item.status, in: board)
        }
        let atCircle = board.decisions.filter { $0.wcID == wcID }
        let decision = atCircle.first { $0.itemHash == item.hash } ?? atCircle.first { $0.itemHash == nil }
        switch decision?.kind {
        case let .overClaimed(buyerUserIDs)?:
            if buyerUserIDs.count == 2 {
                return status(.needsDecision(overClaimedBuyers: buyerUserIDs), in: board)
            }
            let count = max(buyerUserIDs.count, 2)
            return String(localized: "\(count) people buying the same copy", table: "SharedPlans", comment: "Item status: more people said they would buy a want than it needs; the argument is a count")
        case .boughtCount?:
            return String(localized: "Bought count differs", table: "SharedPlans", comment: "Item status: two people recorded different numbers of copies bought")
        case .wantedCount?:
            return String(localized: "Wanted count differs", table: "SharedPlans", comment: "Item status: a person's wanted quantity was changed twice at once")
        case let .allocation(buyer)?:
            let who = name(buyer, in: board)
            return String(localized: "Unclear if \(who) is buying", table: "SharedPlans", comment: "Item status: two changes disagree whether this person buys the item")
        case .soldOut?:
            return String(localized: "Sold out? Answers differ", table: "SharedPlans", comment: "Item status: two people disagree whether it is sold out")
        case .pricePaid?:
            return String(localized: "Price differs", table: "SharedPlans", comment: "Item status: two people recorded different prices")
        case .addedTwice?:
            return String(localized: "Added twice", table: "SharedPlans", comment: "Item status: two people added the same item at once")
        case .otherValue?, nil:
            return String(localized: "Details differ", table: "SharedPlans", comment: "Item status: two people changed the same detail at once")
        }
    }

    // MARK: Wants

    /// One want's buyer line in the item sheet (§5.6).
    static func wantLine(_ want: SharedPlanBoard.Want, in board: SharedPlanBoard) -> String {
        if want.isAttributionUnclear, want.buyers.count >= 2 {
            let names = want.buyers.prefix(2).map { name($0.userID, in: board) }
            return String(localized: "\(names[0]), \(names[1]) — check with each other", table: "SharedPlans", comment: "Who bought a copy is unclear; the two buyers should check")
        }
        let buyers = meFirst(want.buyers.map(\.userID), me: board.me)
        if want.bought >= want.wanted, want.wanted > 0 {
            let bought = want.buyers.filter { $0.boughtPart > 0 }.map(\.userID)
            if let first = bought.first {
                return first == board.me
                    ? String(localized: "Bought by you", table: "SharedPlans", comment: "Item status")
                    : String(localized: "Bought by \(name(first, in: board))", table: "SharedPlans", comment: "Item status")
            }
            return String(localized: "All bought", table: "SharedPlans", comment: "Item status: three or more people bought it, or nobody's copy can be named")
        }
        if let first = buyers.first, want.unclaimed == 0 {
            var line = first == board.me
                ? String(localized: "You're buying", table: "SharedPlans", comment: "Item status")
                : String(localized: "\(name(first, in: board)) is buying", table: "SharedPlans", comment: "Item status")
            if want.bought > 0 {
                line += keepingCountTogether(String(localized: " · \(want.bought) of \(want.wanted) bought", table: "SharedPlans", comment: "Appended to a buying status when some copies are bought; starts with a separator"))
            }
            return line
        }
        if let departed = want.departedClaims.keys.sorted().first, buyers.isEmpty {
            let who = plainName(departed, in: board)
            return String(localized: "Needs a buyer (\(who) left)", table: "SharedPlans", comment: "Item status: the buyer left the plan")
        }
        return String(localized: "Needs a buyer", table: "SharedPlans", comment: "A want with nobody buying it")
    }

    // MARK: VoiceOver (§5.3.5)

    /// "新刊セット, 3,000 yen. Wanted by Aoi, Ren 2, and you. Bought by Ren."
    static func accessibilityLabel(
        for item: SharedPlanBoard.Item,
        in board: SharedPlanBoard,
        status: String
    ) -> String {
        var parts: [String] = []
        if let price = item.price {
            parts.append("\(item.name), \(yen(price))")
        } else {
            parts.append(item.name)
        }
        let wanters = wanterNames(item, in: board)
        let list = wanters.formatted(.list(type: .and))
        parts.append(String(localized: "Wanted by \(list)", table: "SharedPlans", comment: "VoiceOver: who wants an item"))
        parts.append(status)
        return parts.joined(separator: ". ")
    }

    /// "Aoi", "Ren 2", "you": each wanter once, with their summed quantity.
    static func wanterNames(_ item: SharedPlanBoard.Item, in board: SharedPlanBoard) -> [String] {
        wanters(of: item).map { wanter in
            let who = name(wanter.userID, in: board, subject: false)
            return wanter.quantity >= 2 ? "\(who) \(wanter.quantity)" : who
        }
    }

    struct Wanter: Equatable, Sendable, Identifiable {
        var id: String { userID }
        let userID: String
        let quantity: Int
        let isFullyBought: Bool
    }

    /// Each person who wants the item, once, in the order they asked, with
    /// the quantities of their wants summed (§3.1).
    static func wanters(of item: SharedPlanBoard.Item) -> [Wanter] {
        var order: [String] = []
        var quantity: [String: Int] = [:]
        var remaining: [String: Int] = [:]
        for want in item.wants where want.wanted > 0 {
            if quantity[want.requesterUserID] == nil { order.append(want.requesterUserID) }
            quantity[want.requesterUserID, default: 0] += want.wanted
            remaining[want.requesterUserID, default: 0] += want.remaining
        }
        return order.map {
            Wanter(userID: $0, quantity: quantity[$0] ?? 0, isFullyBought: (remaining[$0] ?? 0) == 0)
        }
    }
}
