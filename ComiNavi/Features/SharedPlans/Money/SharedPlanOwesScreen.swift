import SwiftUI

/// Who Owes Whom (design §5.18): your debts first, then everyone else's,
/// each opening its items; what is left out says why. Paid marks stay on
/// this device.
struct SharedPlanOwesScreen: View {
    let model: SharedPlanPlanModel

    /// Bumped when a Paid mark changes, so rows read the marks again.
    @State private var paidGeneration = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var board: SharedPlanBoard? { model.board }
    private var settlement: SharedPlanSettlement? { board.map(SharedPlanSettlement.make) }

    var body: some View {
        List {
            if let board, let settlement {
                let mine = settlement.debts.filter { $0.involves(board.me) }
                let others = settlement.debts.filter { !$0.involves(board.me) }
                if settlement.debts.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text("Nobody owes anything yet", tableName: "SharedPlans", comment: "Who Owes Whom with no amounts")
                        } icon: {
                            Image(systemName: "yensign.circle")
                        }
                    } description: {
                        Text("Amounts appear when someone buys something for someone else.", tableName: "SharedPlans", comment: "Who Owes Whom with no amounts")
                    }
                    .listRowBackground(Color.clear)
                }
                if !mine.isEmpty {
                    Section {
                        ForEach(mine) { debt in debtRow(debt, board: board) }
                    } header: {
                        Text("You", tableName: "SharedPlans", comment: "The person holding the phone, starting a sentence or on a chip")
                    }
                }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { debt in debtRow(debt, board: board) }
                    } header: {
                        Text("Everyone Else", tableName: "SharedPlans", comment: "Who Owes Whom section: debts between other members")
                    }
                }
                Section {
                    if !settlement.unpricedItems.isEmpty {
                        NavigationLink(value: SharedPlansRoute.unpriced(model.planID)) {
                            Label {
                                Text("\(settlement.unpricedItems.count) bought items have no price", tableName: "SharedPlans", comment: "Who Owes Whom row; opens the items to add prices to")
                            } icon: {
                                Image(systemName: "tag")
                            }
                        }
                    }
                } footer: {
                    Text(verbatim: Self.footer(unclear: settlement.unclearItemCount))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Who Owes Whom", tableName: "SharedPlans", comment: "Screen and menu title: what members owe each other"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let board, let settlement, !settlement.debts.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: Self.summary(settlement, board: board, planName: model.plan?.name ?? "")) {
                        Label {
                            Text("Share Summary", tableName: "SharedPlans", comment: "Who Owes Whom: share the amounts as text")
                        } icon: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("shared-plan-owes")
        // Back from a breakdown whose Paid switch changed.
        .onAppear { paidGeneration += 1 }
    }

    private func debtRow(_ debt: SharedPlanSettlement.Debt, board: SharedPlanBoard) -> some View {
        let isPaid = isPaid(debt)
        let other = debt.debtorUserID == board.me ? debt.creditorUserID : debt.debtorUserID
        return NavigationLink(value: SharedPlansRoute.owesBreakdown(planID: model.planID, debtID: debt.id)) {
            HStack(spacing: 12) {
                SharedPlanFace(member: board.member(other), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Self.title(debt, board: board))
                    // At accessibility sizes the amount takes its own line:
                    // beside the title it broke inside the number.
                    if dynamicTypeSize.isAccessibilitySize {
                        amount(debt, isPaid: isPaid)
                    }
                    if isPaid {
                        Label {
                            Text("Paid", tableName: "SharedPlans", comment: "Who Owes Whom: this amount was settled")
                        } icon: {
                            Image(systemName: "checkmark")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                    amount(debt, isPaid: isPaid)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .swipeActions(edge: .leading) {
            Button {
                SharedPlanPaidMarks().setPaid(!isPaid, for: debt, planID: model.planID)
                paidGeneration += 1
            } label: {
                if isPaid {
                    Text("Not Paid", tableName: "SharedPlans", comment: "Swipe action: clear a Paid mark")
                } else {
                    Text("Paid", tableName: "SharedPlans", comment: "Who Owes Whom: this amount was settled")
                }
            }
            .tint(.accentColor)
        }
    }

    private func amount(_ debt: SharedPlanSettlement.Debt, isPaid: Bool) -> some View {
        Text(verbatim: SharedPlanText.yen(debt.amount))
            .monospacedDigit()
            .foregroundStyle(isPaid ? .secondary : .primary)
    }

    /// Reads the mark again whenever one changes here or on a breakdown.
    private func isPaid(_ debt: SharedPlanSettlement.Debt) -> Bool {
        _ = paidGeneration
        return SharedPlanPaidMarks().isPaid(debt, planID: model.planID)
    }

    // MARK: Words

    /// "You owe Ren", "Aoi owes you", "Aoi owes Ren".
    static func title(_ debt: SharedPlanSettlement.Debt, board: SharedPlanBoard) -> String {
        if debt.debtorUserID == board.me {
            let name = SharedPlanText.name(debt.creditorUserID, in: board)
            return String(localized: "You owe \(name)", table: "SharedPlans", comment: "Who Owes Whom row; the argument is a person")
        }
        if debt.creditorUserID == board.me {
            let name = SharedPlanText.name(debt.debtorUserID, in: board)
            return String(localized: "\(name) owes you", table: "SharedPlans", comment: "Who Owes Whom row; the argument is a person")
        }
        let debtor = SharedPlanText.name(debt.debtorUserID, in: board)
        let creditor = SharedPlanText.name(debt.creditorUserID, in: board)
        return String(localized: "\(debtor) owes \(creditor)", table: "SharedPlans", comment: "Who Owes Whom row: the first person owes the second")
    }

    /// "Left out: 1 item whose buyer is unclear. Paid marks are only on
    /// this iPhone."
    static func footer(unclear: Int) -> String {
        let paid = UIDevice.current.userInterfaceIdiom == .pad
            ? String(localized: "Paid marks are only on this iPad.", table: "SharedPlans", comment: "Who Owes Whom footer")
            : String(localized: "Paid marks are only on this iPhone.", table: "SharedPlans", comment: "Who Owes Whom footer")
        guard unclear > 0 else { return paid }
        let leftOut = String(localized: "Left out: \(unclear) items whose buyer is unclear.", table: "SharedPlans", comment: "Who Owes Whom footer: items whose buyer the app cannot tell")
        return leftOut + "\n" + paid
    }

    /// Plain text for LINE or Discord, with everyone's own name:
    /// "Summer run · who owes whom\nMika → Ren ¥3,000".
    static func summary(_ settlement: SharedPlanSettlement, board: SharedPlanBoard, planName: String) -> String {
        func name(_ userID: String) -> String {
            board.member(userID)?.displayName ?? SharedPlanText.plainName(userID, in: board)
        }
        let header = String(localized: "\(planName) · who owes whom", table: "SharedPlans", comment: "First line of the shared Who Owes Whom summary; the argument is the plan's name")
        let lines = settlement.debts.map { debt in
            "\(name(debt.debtorUserID)) → \(name(debt.creditorUserID)) \(SharedPlanText.yen(debt.amount))"
        }
        return ([header] + lines).joined(separator: "\n")
    }

    /// "You owe ¥4,700" or "You're owed ¥2,000"; nil at zero. The keys say
    /// "in all" to stay apart from "You owe Ren"; English shows them without.
    static func total(for userID: String?, in settlement: SharedPlanSettlement) -> String? {
        guard let userID else { return nil }
        let net = settlement.net(for: userID)
        if net > 0 {
            return String(localized: "You owe \(SharedPlanText.yen(net)) in all", table: "SharedPlans", comment: "Who Owes Whom total; the argument is an amount in yen. English drops \"in all\": the key only keeps it apart from \"You owe %@\" with a person")
        }
        if net < 0 {
            return String(localized: "You're owed \(SharedPlanText.yen(-net)) in all", table: "SharedPlans", comment: "Who Owes Whom total; the argument is an amount in yen. English drops \"in all\"")
        }
        return nil
    }
}

/// One debt's items (design §5.18): what each bought for the other, with
/// the Paid mark.
struct SharedPlanOwesBreakdownScreen: View {
    let model: SharedPlanPlanModel
    let debtID: String

    @State private var isPaid = false

    private var board: SharedPlanBoard? { model.board }

    var body: some View {
        let debt = board.flatMap { board in
            SharedPlanSettlement.make(board: board).debts.first { $0.id == debtID }
        }
        List {
            if let board, let debt {
                Section {
                    LabeledContent {
                        Text(verbatim: SharedPlanText.yen(debt.amount)).monospacedDigit()
                    } label: {
                        Text("Total", tableName: "SharedPlans", comment: "Who Owes Whom: the amount of one debt")
                    }
                    Toggle(isOn: Binding(
                        get: { isPaid },
                        set: { paid in
                            isPaid = paid
                            SharedPlanPaidMarks().setPaid(paid, for: debt, planID: model.planID)
                        }
                    )) {
                        Text("Paid", tableName: "SharedPlans", comment: "Who Owes Whom: this amount was settled")
                    }
                } footer: {
                    Text(verbatim: SharedPlanOwesScreen.footer(unclear: 0))
                }
                .onAppear { isPaid = SharedPlanPaidMarks().isPaid(debt, planID: model.planID) }

                ForEach(directions(debt), id: \.buyer) { direction in
                    Section {
                        ForEach(direction.lines) { line in
                            lineRow(line)
                        }
                    } header: {
                        Text(verbatim: header(buyer: direction.buyer, wanter: direction.wanter, board: board))
                    }
                }
            } else {
                ContentUnavailableView {
                    Label {
                        Text("Nothing owed here anymore", tableName: "SharedPlans", comment: "A debt that netted to zero while its page was open")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(board.flatMap { board in debt.map { SharedPlanOwesScreen.title($0, board: board) } } ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }

    private struct Direction {
        let buyer: String
        let wanter: String
        let lines: [SharedPlanSettlement.Line]
    }

    /// The creditor's purchases first, then what the debtor bought back.
    private func directions(_ debt: SharedPlanSettlement.Debt) -> [Direction] {
        [(debt.creditorUserID, debt.debtorUserID), (debt.debtorUserID, debt.creditorUserID)].compactMap { buyer, wanter in
            let lines = debt.lines.filter { $0.buyerUserID == buyer }
            return lines.isEmpty ? nil : Direction(buyer: buyer, wanter: wanter, lines: lines)
        }
    }

    private func header(buyer: String, wanter: String, board: SharedPlanBoard) -> String {
        if buyer == board.me {
            let name = SharedPlanText.name(wanter, in: board)
            return String(localized: "You bought for \(name)", table: "SharedPlans", comment: "Who Owes Whom section header; the argument is a person")
        }
        let buyerName = SharedPlanText.name(buyer, in: board)
        if wanter == board.me {
            return String(localized: "\(buyerName) bought for you", table: "SharedPlans", comment: "Who Owes Whom section header; the argument is a person")
        }
        let wanterName = SharedPlanText.name(wanter, in: board)
        return String(localized: "\(buyerName) bought for \(wanterName)", table: "SharedPlans", comment: "Who Owes Whom section header: the first person bought for the second")
    }

    private func lineRow(_ line: SharedPlanSettlement.Line) -> some View {
        NavigationLink(value: SharedPlansRoute.circle(planID: model.planID, wcID: line.wcID)) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: SharedPlanText.withCopies(line.itemName, line.copies))
                        .foregroundStyle(.primary)
                    Text(verbatim: model.circleName(line.wcID))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(verbatim: SharedPlanText.yen(line.amount ?? 0))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .accessibilityHint(Text("Opens the circle", tableName: "SharedPlans", comment: "VoiceOver hint of a circle row"))
    }
}

/// Bought items with no price (design §5.18), each with Add Price.
struct SharedPlanUnpricedScreen: View {
    let model: SharedPlanPlanModel

    @State private var actions: SharedPlanActionCenter

    init(model: SharedPlanPlanModel) {
        self.model = model
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    var body: some View {
        List {
            if let board = model.board {
                let items = SharedPlanSettlement.make(board: board).unpricedItems
                if items.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text("Every bought item has a price", tableName: "SharedPlans", comment: "Items Without a Price, once none are left")
                        } icon: {
                            Image(systemName: "checkmark.circle")
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(items) { item in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: SharedPlanText.withCopies(item.itemName, item.copies))
                                    Text(verbatim: model.circleName(item.wcID))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if let circle = board.circle(item.wcID),
                                   let boardItem = circle.items.first(where: { $0.hash == item.itemHash })
                                {
                                    Button {
                                        actions.addPrice(boardItem, in: circle)
                                    } label: {
                                        Text("Add Price", tableName: "SharedPlans")
                                    }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .tint(.primary)
                                    .disabled(model.disabledReason != nil || !circle.canAddMark)
                                }
                            }
                        }
                    } footer: {
                        Text("Add what one cost to include it in who owes whom.", tableName: "SharedPlans", comment: "Footer of Items Without a Price")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Items Without a Price", tableName: "SharedPlans", comment: "Screen title: bought items nobody priced"))
        .navigationBarTitleDisplayMode(.inline)
        .sharedPlanActions(actions)
    }
}
