import SwiftUI

/// The words of Activity (design §5.17): one sentence per line about what a
/// person did, counting items apart from copies ("新刊セット ×3",
/// "3 items"), and the circles it happened at.
@MainActor
enum SharedPlanActivityText {
    typealias Group = SharedPlanActivity.Group
    typealias Event = SharedPlanActivity.Event

    /// The line's sentence, and the part to set in bold: the person, or
    /// "Needs a decision:".
    static func sentence(
        _ group: Group,
        board: SharedPlanBoard,
        circleName: (Int) -> String
    ) -> (text: String, emphasis: String) {
        let actor = group.actorUserID.map { SharedPlanText.name($0, in: board) } ?? ""
        let text = body(group, actor: actor, board: board, circleName: circleName)
        if case .needsDecision = group.newest.kind {
            let prefix = String(localized: "Your choice needed:", table: "SharedPlans", comment: "Activity: the bold start of the line for an open question")
            return (text, prefix)
        }
        return (text, actor)
    }

    /// The sentence as styled text, with its emphasis in semibold.
    static func styled(_ sentence: (text: String, emphasis: String)) -> AttributedString {
        var result = AttributedString(sentence.text)
        if !sentence.emphasis.isEmpty, let range = result.range(of: sentence.emphasis) {
            result[range].font = .subheadline.weight(.semibold)
        }
        return result
    }

    /// "QP:flapper · East A04a" for one circle; the names for several.
    static func place(
        _ group: Group,
        circleName: (Int) -> String,
        space: (Int) -> String?
    ) -> String {
        let circles = group.wcIDs
        if circles.count == 1, let wcID = circles.first {
            return [circleName(wcID), space(wcID)].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: SharedPlanText.separator)
        }
        return circles.map(circleName).filter { !$0.isEmpty }
            .formatted(.list(type: .and, width: .narrow))
    }

    // MARK: Sentences

    /// An item name the line breaker may not split, so "新刊" never wraps
    /// between 新 and 刊 (cominavi/cominavi#110). A long name still wraps.
    private static func unbroken(_ name: String) -> String {
        name.count <= 12 ? NonBreaking.unit(name) : name
    }

    private static func body(
        _ group: Group,
        actor: String,
        board: SharedPlanBoard,
        circleName: (Int) -> String
    ) -> String {
        let events = group.events
        let newest = group.newest
        let items = group.itemNames().map(unbroken)
        let count = group.itemCount()
        let one = count == 1
        let someItem = String(localized: "an item", table: "SharedPlans", comment: "Activity: an item whose name is unknown")
        let item = items.first ?? someItem
        func withCopies(_ name: String, _ copies: Int) -> String {
            SharedPlanText.withCopies(name, copies)
        }

        switch group.family {
        case .purchase:
            let isBought: (Event) -> Bool = { $0.kind == .bought }
            if one,
               let takeover = events.first(where: { if case .tookOver = $0.kind { true } else { false } }),
               case let .tookOver(from) = takeover.kind
            {
                let other = SharedPlanText.name(from, in: board, subject: false)
                if events.contains(where: isBought) {
                    return String(localized: "\(actor) bought \(item) instead of \(other)", table: "SharedPlans", comment: "Activity: someone recorded buying an item another person was going to buy")
                }
                return String(localized: "\(actor) will buy \(item) instead of \(other)", table: "SharedPlans", comment: "Activity: someone took over buying an item from another person")
            }
            // A tick writes "buying" and "bought" together; the line says
            // what is true now.
            if events.contains(where: isBought) {
                let bought = group.itemCount(where: isBought)
                if bought == 1 {
                    let name = group.itemNames(where: isBought).first.map(unbroken) ?? someItem
                    return String(localized: "\(actor) bought \(withCopies(name, group.copies(where: isBought)))", table: "SharedPlans", comment: "Activity: someone bought an item; the second argument is the item and how many")
                }
                return String(localized: "\(actor) bought \(bought) items", table: "SharedPlans", comment: "Activity: someone bought several items")
            }
            if one {
                return String(localized: "\(actor) will buy \(withCopies(item, group.copies { _ in true }))", table: "SharedPlans", comment: "Activity: someone said they will buy an item; the second argument is the item and how many")
            }
            return String(localized: "\(actor) will buy \(count) items", table: "SharedPlans", comment: "Activity: someone said they will buy several items")

        case .want:
            if one {
                if newest.kind == .wantWithdrawn {
                    return String(localized: "\(actor) no longer wants \(item)", table: "SharedPlans", comment: "Activity: someone removed their own want")
                }
                // The newest quantity wins; a new want without a later
                // change is its own quantity.
                let latest = events.lazy.compactMap { event -> Int? in
                    if case let .wantChanged(to) = event.kind { return to }
                    return nil
                }.first
                if events.contains(where: { $0.kind == .wantAdded }) {
                    let copies = latest ?? group.copies { $0.kind == .wantAdded }
                    return String(localized: "\(actor) wants \(withCopies(item, copies))", table: "SharedPlans", comment: "Activity: someone added a want; the second argument is the item and how many")
                }
                if let latest {
                    return String(localized: "\(actor) changed \(item) to ×\(latest)", table: "SharedPlans", comment: "Activity: someone changed how many of an item they want")
                }
            }
            if events.allSatisfy({ $0.kind == .wantAdded }) {
                let circles = group.wcIDs.count
                if circles > 1 {
                    return String(localized: "\(actor) added \(events.count) wants at \(circles) circles", table: "SharedPlans", comment: "Activity: someone added several wants at several circles")
                }
                return String(localized: "\(actor) added \(events.count) wants", table: "SharedPlans", comment: "Activity: someone added several wants at one circle")
            }
            return String(localized: "\(actor) changed \(count) wants", table: "SharedPlans", comment: "Activity: someone changed several of their wants")

        case .removed:
            if one, case let .removed(wanter) = newest.kind {
                if wanter == board.me {
                    return String(localized: "\(actor) removed your \(item)", table: "SharedPlans", comment: "Activity: someone removed an item you wanted")
                }
                let wanterName = SharedPlanText.name(wanter, in: board)
                return String(localized: "\(actor) removed \(wanterName)'s \(item)", table: "SharedPlans", comment: "Activity: someone removed another person's want; arguments: who removed it, whose it was, the item")
            }
            return String(localized: "\(actor) removed \(count) items", table: "SharedPlans", comment: "Activity: someone removed several items")

        case .putOnList:
            let buyers = Set(events.compactMap { event -> String? in
                if case let .putOnList(buyer) = event.kind { return buyer }
                return nil
            })
            guard buyers.count == 1, let buyer = buyers.first else {
                return String(localized: "\(actor) put \(count) items on others' lists", table: "SharedPlans", comment: "Activity: someone gave several items to other people to buy")
            }
            if buyer == board.me {
                if one {
                    return String(localized: "\(actor) put \(item) on your list", table: "SharedPlans", comment: "Activity: someone asked you to buy an item")
                }
                return String(localized: "\(actor) put \(count) items on your list", table: "SharedPlans", comment: "Activity: someone asked you to buy several items")
            }
            let buyerName = SharedPlanText.name(buyer, in: board)
            if one {
                return String(localized: "\(actor) put \(item) on \(buyerName)'s list", table: "SharedPlans", comment: "Activity: someone gave an item to another person to buy; arguments: who, the item, the buyer")
            }
            return String(localized: "\(actor) put \(count) items on \(buyerName)'s list", table: "SharedPlans", comment: "Activity: someone gave several items to another person to buy; arguments: who, how many, the buyer")

        case .stopped:
            if one {
                return String(localized: "\(actor) stopped buying \(item)", table: "SharedPlans", comment: "Activity: someone will no longer buy an item")
            }
            return String(localized: "\(actor) stopped buying \(count) items", table: "SharedPlans", comment: "Activity: someone will no longer buy several items")

        case .tookOff:
            if one, case let .tookOff(buyer) = newest.kind {
                if buyer == board.me {
                    return String(localized: "\(actor) took \(item) off your list", table: "SharedPlans", comment: "Activity: someone said you no longer need to buy an item")
                }
                let buyerName = SharedPlanText.name(buyer, in: board)
                return String(localized: "\(actor) took \(item) off \(buyerName)'s list", table: "SharedPlans", comment: "Activity: someone said another person no longer needs to buy an item; arguments: who, the item, the buyer")
            }
            return String(localized: "\(actor) took \(count) items off lists", table: "SharedPlans", comment: "Activity: someone took several items off people's lists")

        case .corrected:
            if one, case let .corrected(to) = newest.kind {
                return String(localized: "\(actor) corrected \(item) to \(to) bought", table: "SharedPlans", comment: "Activity: someone lowered how many of an item were bought")
            }
            return String(localized: "\(actor) corrected \(count) bought counts", table: "SharedPlans", comment: "Activity: someone lowered the bought counts of several items")

        case .soldOut:
            switch newest.kind {
            case .everythingSoldOut:
                return String(localized: "\(actor) marked everything here sold out", table: "SharedPlans", comment: "Activity: someone marked a whole circle sold out")
            case .everythingAvailable:
                return String(localized: "\(actor) marked this circle available again", table: "SharedPlans", comment: "Activity: someone cleared a whole circle's sold-out mark")
            case .availableAgain:
                return String(localized: "\(actor) marked \(item) available again", table: "SharedPlans", comment: "Activity: someone cleared an item's sold-out mark")
            default:
                let isSoldOut: (Event) -> Bool = { $0.kind == .soldOut }
                let soldOut = group.itemCount(where: isSoldOut)
                if soldOut > 1 {
                    return String(localized: "\(actor) marked \(soldOut) items sold out", table: "SharedPlans", comment: "Activity: someone marked several items sold out")
                }
                let name = group.itemNames(where: isSoldOut).first.map(unbroken) ?? someItem
                return String(localized: "\(actor) marked \(name) sold out", table: "SharedPlans", comment: "Activity: someone marked an item sold out")
            }

        case .price:
            if events.count == 1, case let .price(yen) = newest.kind {
                return String(localized: "\(actor) added the price of \(item): \(SharedPlanText.yen(yen))", table: "SharedPlans", comment: "Activity: someone recorded what an item cost; arguments: who, the item, the price")
            }
            return String(localized: "\(actor) added \(events.count) prices", table: "SharedPlans", comment: "Activity: someone recorded what several items cost")

        case .circle:
            let added = events.filter { $0.kind == .circleAdded }.count
            let removed = events.count - added
            if removed == 0 {
                if events.count == 1, let wcID = newest.wcID {
                    return String(localized: "\(actor) added \(circleName(wcID))", table: "SharedPlans", comment: "Activity: someone added a circle to the plan")
                }
                return String(localized: "\(actor) added \(added) circles", table: "SharedPlans", comment: "Activity: someone added several circles to the plan")
            }
            if added == 0 {
                if events.count == 1, let wcID = newest.wcID {
                    return String(localized: "\(actor) removed \(circleName(wcID)) from the plan", table: "SharedPlans", comment: "Activity: someone removed a circle from the plan")
                }
                return String(localized: "\(actor) removed \(removed) circles from the plan", table: "SharedPlans", comment: "Activity: someone removed several circles from the plan")
            }
            return String(localized: "\(actor) changed \(events.count) circles", table: "SharedPlans", comment: "Activity: someone added and removed circles")

        case .notes:
            return String(localized: "\(actor) edited the notes", table: "SharedPlans", comment: "Activity: someone edited a circle's notes")

        case .decided:
            let subject = newest.itemName ?? newest.wcID.map(circleName) ?? someItem
            if case .decided(isCombine: true) = newest.kind {
                return String(localized: "\(actor) combined two copies of \(subject)", table: "SharedPlans", comment: "Activity: two copies of a circle or item added at the same time were combined into one")
            }
            return String(localized: "\(actor) decided about \(subject)", table: "SharedPlans", comment: "Activity: someone answered an open question about an item or circle")

        case .needsDecision:
            let subject = newest.itemName ?? newest.wcID.map(circleName) ?? someItem
            return String(localized: "Your choice needed: \(subject)", table: "SharedPlans", comment: "Activity: an open question about an item or circle. Keep the part before the item identical to the string \"Needs a decision:\", which is set in bold")
        }
    }

    // MARK: Days

    /// "Today", "Yesterday", or the date.
    static func dayTitle(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return String(localized: "Today", table: "SharedPlans", comment: "Activity section: events from today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday)
        {
            return String(localized: "Yesterday", table: "SharedPlans", comment: "Activity section: events from yesterday")
        }
        return day.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated))
    }
}
