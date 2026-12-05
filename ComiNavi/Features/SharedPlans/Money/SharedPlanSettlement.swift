import Foundation

/// Who owes whom (design §5.18): for each pair of members, the price of the
/// copies one bought for the other, netted. Pure arithmetic over the board;
/// nothing here is stored in the plan.
///
/// A copy counts when the ledger names its buyer (§3.2) and the buyer is not
/// the person who wanted it. Its price is the item's price paid when someone
/// recorded one (§3.5), otherwise the want's own price. Copies without a
/// price, or whose buyer the ledger cannot name, are left out and listed.
struct SharedPlanSettlement: Equatable, Sendable {
    /// Copies of one want that one person bought for another.
    struct Line: Equatable, Sendable, Identifiable {
        var id: String { "\(needID.uuidString)>\(buyerUserID)" }
        let wcID: Int
        let itemHash: String
        let itemName: String
        let needID: UUID
        let wanterUserID: String
        let buyerUserID: String
        let copies: Int
        /// Yen per copy, or nil when nobody recorded a price.
        let unitPrice: Int?

        var amount: Int? { unitPrice.map { $0 * copies } }
    }

    /// One direction of money between two people, after netting.
    struct Debt: Equatable, Sendable, Identifiable {
        var id: String { "\(debtorUserID)>\(creditorUserID)" }
        let debtorUserID: String
        let creditorUserID: String
        let amount: Int
        /// The priced copies behind the amount, both directions, oldest
        /// circle and item first. Lines where the creditor bought for the
        /// debtor add to the amount; lines the other way take from it.
        let lines: [Line]

        func involves(_ userID: String?) -> Bool {
            debtorUserID == userID || creditorUserID == userID
        }
    }

    /// An item someone bought for someone else with no price recorded.
    struct UnpricedItem: Equatable, Sendable, Identifiable {
        var id: String { "\(wcID):\(itemHash)" }
        let wcID: Int
        let itemHash: String
        let itemName: String
        let copies: Int
    }

    /// Who owes whom, largest first.
    let debts: [Debt]
    let unpricedItems: [UnpricedItem]
    /// Items left out because the ledger cannot say who bought a copy.
    let unclearItemCount: Int

    var isEmpty: Bool { debts.isEmpty && unpricedItems.isEmpty && unclearItemCount == 0 }

    /// What you owe in all, minus what you are owed; negative when you are
    /// owed more.
    func net(for userID: String) -> Int {
        debts.reduce(0) { total, debt in
            if debt.debtorUserID == userID { return total + debt.amount }
            if debt.creditorUserID == userID { return total - debt.amount }
            return total
        }
    }

    func debt(between first: String, and second: String) -> Debt? {
        debts.first { $0.involves(first) && $0.involves(second) }
    }

    static func make(board: SharedPlanBoard) -> SharedPlanSettlement {
        var lines: [Line] = []
        var unpriced: [String: UnpricedItem] = [:]
        var unpricedOrder: [String] = []
        var unclearItems: Set<String> = []
        // Two people recorded buying the same copy at the same moment, and
        // nobody has said how many were bought (§3.2, §3.6). Until someone
        // answers, the ledger cannot say whose copy it is, even when only
        // one of them had claimed it.
        let undecidedBoughtNeedIDs = Set(board.decisions.compactMap { decision -> UUID? in
            if case .boughtCount = decision.kind { return decision.needID }
            return nil
        })

        for circle in board.circles {
            for item in circle.items {
                let itemID = "\(circle.key.wcID):\(item.hash)"
                for want in item.wants {
                    guard !undecidedBoughtNeedIDs.contains(want.needID),
                          let bought = boughtCopies(of: want)
                    else {
                        if want.bought > 0 { unclearItems.insert(itemID) }
                        continue
                    }
                    let price = item.pricePaid?.yen ?? want.unitPrice
                    for (buyer, copies) in bought where buyer != want.requesterUserID && copies > 0 {
                        let line = Line(
                            wcID: circle.key.wcID,
                            itemHash: item.hash,
                            itemName: item.name,
                            needID: want.needID,
                            wanterUserID: want.requesterUserID,
                            buyerUserID: buyer,
                            copies: copies,
                            unitPrice: price
                        )
                        if price == nil {
                            if let existing = unpriced[itemID] {
                                unpriced[itemID] = UnpricedItem(
                                    wcID: existing.wcID,
                                    itemHash: existing.itemHash,
                                    itemName: existing.itemName,
                                    copies: existing.copies + copies
                                )
                            } else {
                                unpriced[itemID] = UnpricedItem(
                                    wcID: circle.key.wcID,
                                    itemHash: item.hash,
                                    itemName: item.name,
                                    copies: copies
                                )
                                unpricedOrder.append(itemID)
                            }
                        } else {
                            lines.append(line)
                        }
                    }
                }
            }
        }

        // Net each pair: the wanter owes the buyer.
        struct PairKey: Hashable {
            let first: String
            let second: String
            init(_ a: String, _ b: String) {
                (first, second) = a < b ? (a, b) : (b, a)
            }
        }
        var balance: [PairKey: Int] = [:]
        var pairLines: [PairKey: [Line]] = [:]
        var pairOrder: [PairKey] = []
        for line in lines {
            let key = PairKey(line.wanterUserID, line.buyerUserID)
            if pairLines[key] == nil { pairOrder.append(key) }
            pairLines[key, default: []].append(line)
            // Positive: `first` owes `second`.
            let amount = line.amount ?? 0
            balance[key, default: 0] += line.wanterUserID == key.first ? amount : -amount
        }
        let debts = pairOrder.compactMap { key -> Debt? in
            let amount = balance[key] ?? 0
            guard amount != 0 else { return nil }
            return Debt(
                debtorUserID: amount > 0 ? key.first : key.second,
                creditorUserID: amount > 0 ? key.second : key.first,
                amount: abs(amount),
                lines: pairLines[key] ?? []
            )
        }
        .enumerated()
        .sorted { ($1.element.amount, $0.offset) < ($0.element.amount, $1.offset) }
        .map(\.element)

        return SharedPlanSettlement(
            debts: debts,
            unpricedItems: unpricedOrder.compactMap { unpriced[$0] },
            unclearItemCount: unclearItems.count
        )
    }

    /// Bought copies of a want by buyer, or nil when the ledger cannot say
    /// whose some of them are (§3.2).
    ///
    /// Copies a buyer's claim explains are theirs. Copies no claim explains
    /// belong to the one person who recorded them, or else to the one
    /// person who left while holding a claim; with more candidates than
    /// that, the want is unclear.
    static func boughtCopies(of want: SharedPlanBoard.Want) -> [String: Int]? {
        guard !want.isAttributionUnclear else { return nil }
        var result: [String: Int] = [:]
        for buyer in want.buyers where buyer.boughtPart > 0 {
            result[buyer.userID, default: 0] += buyer.boughtPart
        }
        let explained = result.values.reduce(0, +)
        let unexplained = min(want.bought, want.wanted) - explained
        guard unexplained > 0 else { return result }
        if want.unattributedBoughtByUserIDs.count == 1, let writer = want.unattributedBoughtByUserIDs.first {
            result[writer, default: 0] += unexplained
            return result
        }
        if want.unattributedBoughtByUserIDs.isEmpty,
           want.departedClaims.count == 1,
           let (departed, claim) = want.departedClaims.first,
           claim >= unexplained
        {
            result[departed, default: 0] += unexplained
            return result
        }
        return nil
    }
}

/// "Paid" marks on Who Owes Whom, stored on this device only (§5.18). A mark
/// remembers the amount it was made for, so a debt that grows afterwards
/// reads as unpaid again.
struct SharedPlanPaidMarks {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isPaid(_ debt: SharedPlanSettlement.Debt, planID: String) -> Bool {
        marks(planID: planID)[debt.id] == debt.amount
    }

    func setPaid(_ paid: Bool, for debt: SharedPlanSettlement.Debt, planID: String) {
        var marks = marks(planID: planID)
        marks[debt.id] = paid ? debt.amount : nil
        defaults.set(marks, forKey: key(planID))
    }

    private func marks(planID: String) -> [String: Int] {
        defaults.dictionary(forKey: key(planID)) as? [String: Int] ?? [:]
    }

    private func key(_ planID: String) -> String { "SharedPlans.paid.\(planID)" }
}
