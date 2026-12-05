import Foundation

/// What the next-circle accessory says on an event day (design §5.5).
enum SharedPlanNextCircle: Equatable, Sendable {
    /// The circle to walk to and how many copies you buy there.
    /// `isAfterVisible` when the Circle screen of your current stop is on
    /// screen and this is the one after it ("After this: …").
    case circle(wcID: Int, toBuy: Int, isAfterVisible: Bool)
    /// Nothing unbought on your list today, with the copies you bought.
    case nothingLeft(bought: Int)

    /// Your order for the day: today's circles where you are buying
    /// something unbought and not sold out, in walking order (§3.7), with
    /// the circles you put Later at the end in the order you did.
    static func pick(
        board: SharedPlanBoard,
        day: Int,
        me: String,
        later: [Int],
        visible: Int?
    ) -> SharedPlanNextCircle {
        let today = board.circles.filter { $0.place?.day == day }
        var toBuy: [Int: Int] = [:]
        var bought = 0
        for circle in today {
            for item in circle.items {
                for want in item.wants {
                    bought += want.buyer(me)?.boughtPart ?? 0
                }
                guard item.lenses.contains(.toBuy) else { continue }
                let copies = item.wants.reduce(0) { sum, want in
                    guard want.remaining > 0, let buyer = want.buyer(me) else { return sum }
                    return sum + min(buyer.unbought, want.remaining)
                }
                if copies > 0 { toBuy[circle.key.wcID, default: 0] += copies }
            }
        }

        let walking = today.map(\.key.wcID).filter { toBuy[$0] != nil }
        let deferred = later.filter { toBuy[$0] != nil }
        let order = walking.filter { !deferred.contains($0) } + deferred
        guard let first = order.first else { return .nothingLeft(bought: bought) }

        if let visible, let index = order.firstIndex(of: visible) {
            let after = order[(index + 1)...].first ?? order.first { $0 != visible }
            if let after {
                return .circle(wcID: after, toBuy: toBuy[after] ?? 0, isAfterVisible: true)
            }
        }
        return .circle(wcID: first, toBuy: toBuy[first] ?? 0, isAfterVisible: false)
    }

    /// `later` with `wcID` moved to its end.
    static func deferring(_ wcID: Int, in later: [Int]) -> [Int] {
        later.filter { $0 != wcID } + [wcID]
    }
}
