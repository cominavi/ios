import SwiftUI
import UIKit

enum SharedPlanDigitsKeyboard {
    /// iPadOS 27's floating number-pad popover (`UIKeyboardNumberpadPopoverController`)
    /// throws an Auto Layout `NSGenericException` against `_UIRemoteKeyboardPlaceholderView`
    /// when focused (Sentry COMINAVI-Y). Use `.numbersAndPunctuation` on iPad while
    /// keeping `.numberPad` on iPhone.
    static func keyboardType(for idiom: UIUserInterfaceIdiom) -> UIKeyboardType {
        idiom == .pad ? .numbersAndPunctuation : .numberPad
    }

    @MainActor
    static var current: UIKeyboardType {
        keyboardType(for: UIDevice.current.userInterfaceIdiom)
    }
}

/// Runs the verbs of design §3.4 for one screen: asks what needs asking
/// (a confirmation, how many were bought), hands the write plan to the
/// store's batch entry point, and offers Undo for exactly what was written.
///
/// Each presentation context (the Plan screen, a Circle screen, the item
/// sheet) owns one, so a dialog is always presented by the screen on top.
@MainActor
@Observable
final class SharedPlanActionCenter {
    struct Choice: Identifiable {
        let id = UUID()
        let title: String
        var role: ButtonRole?
        let perform: () -> Void
    }

    /// A question and its answers, shown as an alert. Cancel is added by
    /// the presenter.
    struct Question: Identifiable {
        let id = UUID()
        let title: String
        let message: String?
        let choices: [Choice]
    }

    /// An alert with one number field: a count above 4 and Add Price.
    struct NumberEntry: Identifiable {
        let id = UUID()
        let title: String
        let message: String?
        let prefix: String?
        let confirmTitle: String
        let range: ClosedRange<Int>
        /// Buttons that answer without typing, such as "All 12".
        var choices: [Choice] = []
        let perform: (Int) -> Void
    }

    struct UndoOffer: Identifiable, Equatable {
        let id = UUID()
        let message: String
        /// Nil for a toast that only explains, such as why a control is
        /// off; it has no Undo button.
        let record: SharedPlanUndoRecord?
        /// When the toast goes: 5 s after it first shows, on whichever
        /// screen shows it.
        let ends: ContinuousClock.Instant = .now + .seconds(5)

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    let store: SharedPlanStore
    let planID: String
    var question: Question?
    var numberEntry: NumberEntry?
    var undoOffer: UndoOffer?
    /// How much of the screen's bottom the toast covers, so a sheet can
    /// let what is under it scroll clear.
    var toastHeight: CGFloat = 0
    /// Bumped for `.sensoryFeedback`.
    private(set) var successFeedback = 0
    private(set) var selectionFeedback = 0
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var undoDismissal: Task<Void, Never>?
    /// The presenting screen's center, once this sheet's center has handed
    /// its toast over: the sheet is gone, so later toasts show there.
    @ObservationIgnored private weak var toastTarget: SharedPlanActionCenter?
    @ObservationIgnored private let board: () -> SharedPlanBoard?

    init(store: SharedPlanStore, planID: String, board: @escaping () -> SharedPlanBoard?) {
        self.store = store
        self.planID = planID
        self.board = board
    }

    private var me: String? { board()?.me }

    // MARK: The tick (§5.3.3)

    func tick(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let board = board(), let me = board.me else { return }
        if SharedPlanBoardRows.isTicked(item, me: me) {
            notBought(item, in: circle, board: board, me: me)
            return
        }
        switch SharedPlanWritePlanner.tickQuestion(item, me: me) {
        case .nothing:
            return
        case .record:
            markBought(item, in: circle, quantity: 1, takingOver: false)
        case let .ask(reason, part, takingOver):
            ask(reason, upTo: part, takingOver: takingOver, item: item, in: circle, board: board)
        }
    }

    /// The tick's one alert: a confirmation and the count together, so a
    /// tap never needs a second alert after the first one closes.
    private func ask(
        _ reason: SharedPlanWritePlanner.TickQuestion.Reason,
        upTo part: Int,
        takingOver: Bool,
        item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard
    ) {
        let names: ([String]) -> String = { userIDs in
            userIDs.map { SharedPlanText.name($0, in: board) }.formatted(.list(type: .and))
        }
        let title: String
        let message: String
        switch reason {
        case .count:
            title = String(localized: "How many did you buy?", table: "SharedPlans", comment: "Title of the count dialog after ticking an item with several copies")
            message = item.name
        case let .takingOver(others):
            title = item.name
            let who = names(others)
            if others.count > 1 {
                message = part == 1
                    ? String(localized: "\(who) are buying this. Mark it bought by you?", table: "SharedPlans", comment: "Confirmation before you tick an item two or more others are buying; the argument is their names")
                    : String(localized: "\(who) are buying this. How many did you buy?", table: "SharedPlans", comment: "Confirmation and count before you tick an item two or more others are buying; the argument is their names")
            } else {
                message = part == 1
                    ? String(localized: "\(who) is buying this. Mark it bought by you?", table: "SharedPlans", comment: "Confirmation before you tick an item someone else is buying")
                    : String(localized: "\(who) is buying this. How many did you buy?", table: "SharedPlans", comment: "Confirmation and count before you tick an item someone else is buying several copies of")
            }
        case let .unclear(buyers):
            title = item.name
            message = part == 1
                ? String(localized: "\(names(buyers)) both recorded copies of this. Mark more bought by you?", table: "SharedPlans", comment: "Confirmation when it is unclear who bought a copy")
                : String(localized: "\(names(buyers)) both recorded copies of this. How many more did you buy?", table: "SharedPlans", comment: "Confirmation and count when it is unclear who bought a copy")
        }
        let record: (Int) -> Void = { [weak self] count in
            self?.markBought(item, in: circle, quantity: count, takingOver: takingOver)
        }
        if part == 1 {
            question = Question(title: title, message: message, choices: [
                Choice(title: String(localized: "Bought by Me", table: "SharedPlans", comment: "Confirms you bought an item someone else was buying")) { record(1) },
            ])
            return
        }
        let (counts, asksForNumber) = SharedPlanWritePlanner.countChoices(upTo: part)
        let choices = counts.map { count in
            Choice(title: count == part
                ? String(localized: "All \(part)", table: "SharedPlans", comment: "How many did you buy: every copy")
                : count.formatted()
            ) { record(count) }
        }
        if asksForNumber {
            numberEntry = NumberEntry(
                title: title,
                message: message,
                prefix: nil,
                confirmTitle: String(localized: "Done", table: "SharedPlans", comment: "Button"),
                range: 1 ... part,
                choices: choices,
                perform: record
            )
        } else {
            question = Question(title: title, message: message, choices: choices)
        }
    }

    private func markBought(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        quantity: Int,
        takingOver: Bool
    ) {
        guard let board = board(), let me = board.me else { return }
        let current = board.item(wcID: circle.key.wcID, hash: item.hash) ?? item
        let currentCircle = board.circle(circle.key.wcID) ?? circle
        run(
            undo: String(localized: "Marked \(item.name) bought", table: "SharedPlans", comment: "Undo toast after ticking an item"),
            feedback: .success
        ) {
            try SharedPlanWritePlanner.markBought(
                current, quantity: quantity, takingOver: takingOver,
                in: currentCircle, board: board, me: me
            )
        }
    }

    private func notBought(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        board: SharedPlanBoard,
        me: String
    ) {
        let myPart = item.wants.reduce(0) { $0 + ($1.buyer(me)?.boughtPart ?? 0) }
        if myPart > 0 {
            run(undo: String(localized: "Marked \(item.name) not bought", table: "SharedPlans", comment: "Undo toast after un-ticking an item")) {
                try SharedPlanWritePlanner.notBought(item, boughtBy: me, in: circle)
            }
            return
        }
        var others: [String] = []
        for want in item.wants {
            for buyer in want.buyers where buyer.boughtPart > 0 && !others.contains(buyer.userID) {
                others.append(buyer.userID)
            }
            for userID in want.unattributedBoughtByUserIDs where !others.contains(userID) {
                others.append(userID)
            }
        }
        guard !others.isEmpty else { return }
        question = Question(
            title: item.name,
            message: String(localized: "\(others.map { SharedPlanText.name($0, in: board) }.formatted(.list(type: .and))) bought this. Mark it not bought?", table: "SharedPlans", comment: "Confirmation before un-ticking someone else's purchase"),
            choices: others.map { other in
                Choice(
                    title: others.count == 1
                        ? String(localized: "Not Bought", table: "SharedPlans", comment: "Un-ticks an item: a swipe action, and the confirmation for someone else's purchase")
                        : String(localized: "Not Bought by \(SharedPlanText.name(other, in: board))", table: "SharedPlans", comment: "Confirms un-ticking one person's purchase"),
                    role: .destructive
                ) { [weak self] in
                    self?.run(undo: String(localized: "Marked \(item.name) not bought", table: "SharedPlans", comment: "Undo toast after un-ticking an item")) {
                        try SharedPlanWritePlanner.notBought(item, boughtBy: other, in: circle)
                    }
                }
            }
        )
    }

    // MARK: Answering

    /// Runs the button a person chose in an alert. The alert closes as the
    /// button runs, so the answer clears its own prompt first, and a choice
    /// never presents another alert: the closing one would take it away
    /// with it. Every verb asks at most one question.
    func answer(_ question: Question, with choice: Choice?) {
        if self.question?.id == question.id { self.question = nil }
        choice?.perform()
        assert(self.question == nil && numberEntry == nil, "A choice presented a second alert")
    }

    func answer(_ entry: NumberEntry, with perform: (() -> Void)?) {
        if numberEntry?.id == entry.id { numberEntry = nil }
        perform?()
        assert(question == nil && numberEntry == nil, "A choice presented a second alert")
    }

    // MARK: Other verbs

    func meToo(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let me else { return }
        run(undo: String(localized: "Added \(item.name) for you", table: "SharedPlans", comment: "Undo toast after Me Too"), feedback: .selection) {
            try SharedPlanWritePlanner.meToo(item: item, in: circle, me: me)
        }
    }

    func illBuy(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let board = board(), let me = board.me else { return }
        run(undo: String(localized: "You're buying \(item.name)", table: "SharedPlans", comment: "Undo toast after I'll Buy"), feedback: .selection) {
            try SharedPlanWritePlanner.claim(item, for: me, in: circle, board: board)
        }
    }

    func editBuyer(
        _ buyer: String,
        _ edit: SharedPlanWritePlanner.BuyerEdit,
        of item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle
    ) {
        selectionFeedback += 1
        let message = String(localized: "Updated buyers", table: "SharedPlans", comment: "Undo toast after changing who buys an item or how many")
        Task {
            await send(undo: message) {
                try await store.performBuyerEdit(
                    edit, buyer: buyer, wcID: circle.key.wcID, itemHash: item.hash, planID: planID
                )
            }
        }
    }

    func putOnList(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle, buyer: String) {
        guard let board = board() else { return }
        let who = SharedPlanText.name(buyer, in: board)
        run(undo: String(localized: "Put \(item.name) on \(who)'s list", table: "SharedPlans", comment: "Undo toast after putting an item on someone's list"), feedback: .selection) {
            try SharedPlanWritePlanner.claim(item, for: buyer, in: circle, board: board)
        }
    }

    func buyInstead(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let board = board(), let me = board.me else { return }
        let others = item.buyerUserIDs.filter { $0 != me }.map { SharedPlanText.name($0, in: board) }
        let who = others.formatted(.list(type: .and))
        question = Question(
            title: item.name,
            message: others.count > 1
                ? String(localized: "\(who) are buying this. Buy it instead? \(who) will see the change.", table: "SharedPlans", comment: "Confirmation before Buy It Instead when two or more others are buying; the argument is their names")
                : String(localized: "\(who) is buying this. Buy it instead? \(who) will see the change.", table: "SharedPlans", comment: "Confirmation before Buy It Instead"),
            choices: [Choice(title: String(localized: "Buy It Instead", table: "SharedPlans", comment: "Button")) { [weak self] in
                self?.run(undo: String(localized: "You're buying \(item.name)", table: "SharedPlans", comment: "Undo toast after I'll Buy"), feedback: .selection) {
                    try SharedPlanWritePlanner.buyInstead(item, in: circle, me: me)
                }
            }]
        )
    }

    func stopBuying(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let me else { return }
        run(undo: String(localized: "Stopped buying \(item.name)", table: "SharedPlans", comment: "Undo toast after Stop Buying")) {
            try SharedPlanWritePlanner.stopBuying(item, in: circle, me: me)
        }
    }

    func cantGetHere(_ circle: SharedPlanBoard.Circle, circleName: String) {
        guard let me else { return }
        let count = circle.items.filter { item in
            item.wants.contains { ($0.buyer(me)?.unbought ?? 0) > 0 }
        }.count
        question = Question(
            title: circleName,
            message: String(localized: "Your \(count) items here will need a buyer.", table: "SharedPlans", comment: "Confirmation before I Can't Get My Items Here"),
            choices: [Choice(title: String(localized: "I Can't Get My Items Here", table: "SharedPlans", comment: "Circle menu item"), role: .destructive) { [weak self] in
                self?.run(undo: String(localized: "Your items at \(circleName) need a buyer", table: "SharedPlans", comment: "Undo toast after I Can't Get My Items Here")) {
                    try SharedPlanWritePlanner.cantGetHere(circle, me: me)
                }
            }]
        )
    }

    /// Every way to mark an item sold out (the item sheet, a row's swipe
    /// and menu, VoiceOver) asks once first: friends stop buying it, and a
    /// stray swipe did that without a word (owner feedback 2026-12-18).
    /// Available Again needs no question; both keep the Undo toast.
    func setSoldOut(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle, _ soldOut: Bool) {
        // Planned from the board at the answer, not at the tap, so a
        // friend's mark while the question was open is not undone.
        let write = { [weak self] in
            guard let self else { return }
            run(undo: soldOut
                ? String(localized: "Marked \(item.name) sold out", table: "SharedPlans", comment: "Undo toast after Mark as Sold Out")
                : String(localized: "Marked \(item.name) available", table: "SharedPlans", comment: "Undo toast after Available Again")
            ) {
                try soldOutPlan(item, in: circle, soldOut)
            }
        }
        guard soldOut else {
            write()
            return
        }
        question = Question(
            title: String(localized: "Is \(item.name) sold out?", table: "SharedPlans", comment: "Question: whether an item or circle is sold out; Decide asks it when two people disagree, and Mark as Sold Out asks it once before marking"),
            message: nil,
            choices: [Choice(title: String(localized: "Mark as Sold Out", table: "SharedPlans", comment: "Action")) { write() }]
        )
    }

    /// The sold-out write, planned from the board now. A friend's mark that
    /// landed since `item` was read is Undo's previous value, or makes the
    /// write empty when it already says the same.
    func soldOutPlan(
        _ item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        _ soldOut: Bool
    ) throws -> SharedPlanWritePlan {
        let board = board()
        let current = board?.item(wcID: circle.key.wcID, hash: item.hash) ?? item
        let currentCircle = board?.circle(circle.key.wcID) ?? circle
        return try SharedPlanWritePlanner.setSoldOut(current, soldOut, in: currentCircle)
    }

    /// Everything Here Sold Out asks once too, from the Circle screen and a
    /// circle row's menu.
    func setEverythingSoldOut(_ circle: SharedPlanBoard.Circle, circleName: String, _ soldOut: Bool) {
        let write = { [weak self] in
            guard let self else { return }
            let currentCircle = board()?.circle(circle.key.wcID) ?? circle
            run(undo: soldOut
                ? String(localized: "Marked everything at \(circleName) sold out", table: "SharedPlans", comment: "Undo toast after Everything Here Sold Out")
                : String(localized: "Marked \(circleName) available", table: "SharedPlans", comment: "Undo toast after Available Again")
            ) {
                try SharedPlanWritePlanner.setEverythingSoldOut(soldOut, in: currentCircle)
            }
        }
        guard soldOut else {
            write()
            return
        }
        question = Question(
            title: String(localized: "Is everything at \(circleName) sold out?", table: "SharedPlans", comment: "Question before Everything Here Sold Out; the argument is the circle name"),
            message: nil,
            choices: [Choice(title: String(localized: "Mark as Sold Out", table: "SharedPlans", comment: "Action")) { write() }]
        )
    }

    func addPrice(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        numberEntry = NumberEntry(
            title: String(localized: "Price Paid", table: "SharedPlans", comment: "Title of the Add Price alert"),
            message: String(localized: "What one \(item.name) cost, in yen.", table: "SharedPlans", comment: "Message of the Add Price alert"),
            prefix: "¥",
            confirmTitle: String(localized: "Save", table: "SharedPlans", comment: "Button"),
            range: 1 ... 999_999
        ) { [weak self] yen in
            self?.run(undo: String(localized: "Saved the price of \(item.name)", table: "SharedPlans", comment: "Undo toast after Add Price")) {
                try SharedPlanWritePlanner.setPricePaid(item, yen: yen, in: circle)
            }
        }
    }

    func changeQuantity(
        of want: SharedPlanBoard.Want,
        to quantity: Int,
        item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle
    ) {
        guard let board = board(), let me = board.me else { return }
        let write = { [weak self] in
            self?.run(undo: String(localized: "Changed how many you want", table: "SharedPlans", comment: "Undo toast after changing your quantity")) {
                try SharedPlanWritePlanner.changeQuantity(of: want, to: quantity, in: circle, me: me)
            }
        }
        if quantity < want.claimed, let buyer = want.buyers.first(where: { $0.userID != me }) {
            let who = SharedPlanText.name(buyer.userID, in: board)
            question = Question(
                title: item.name,
                message: String(localized: "\(who) is buying \(want.claimed). Change to \(quantity)? \(who) will see the change.", table: "SharedPlans", comment: "Confirmation before lowering a quantity someone is buying"),
                choices: [Choice(title: String(localized: "Change to \(quantity)", table: "SharedPlans", comment: "Confirms a lower quantity")) { write() }]
            )
        } else {
            write()
        }
    }

    func removeMyWant(_ want: SharedPlanBoard.Want, item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle) {
        guard let board = board(), let me = board.me else { return }
        let write = { [weak self] in
            self?.run(undo: String(localized: "Removed your \(item.name)", table: "SharedPlans", comment: "Undo toast after Remove My Want")) {
                try SharedPlanWritePlanner.removeMyWant(want, item: item, in: circle, me: me)
            }
        }
        let buyers = want.buyers.filter { $0.userID != me && $0.unbought > 0 }
        if !buyers.isEmpty {
            let who = buyers.map { SharedPlanText.name($0.userID, in: board) }.formatted(.list(type: .and))
            question = Question(
                title: item.name,
                message: buyers.count > 1
                    ? String(localized: "\(who) are buying this for you. Remove it anyway? \(who) will see that you don't need it.", table: "SharedPlans", comment: "Confirmation before removing a want two or more people are buying; the argument is their names")
                    : String(localized: "\(who) is buying this for you. Remove it anyway? \(who) will see that you don't need it.", table: "SharedPlans", comment: "Confirmation before removing a want someone is buying"),
                choices: [Choice(title: String(localized: "Remove My Want", table: "SharedPlans", comment: "Button"), role: .destructive) { write() }]
            )
        } else {
            write()
        }
    }

    func removeForEveryone(_ item: SharedPlanBoard.Item, in circle: SharedPlanBoard.Circle, onRemoved: @escaping () -> Void = {}) {
        guard let board = board() else { return }
        let names = SharedPlanText.wanters(of: item)
            .map { SharedPlanText.name($0.userID, in: board, subject: false) }
            .formatted(.list(type: .and))
        question = Question(
            title: String(localized: "Remove \(item.name) for \(names)?", table: "SharedPlans", comment: "Confirmation before Remove for Everyone"),
            message: nil,
            choices: [Choice(title: String(localized: "Remove for Everyone", table: "SharedPlans", comment: "Button"), role: .destructive) { [weak self] in
                self?.run(undo: String(localized: "Removed \(item.name)", table: "SharedPlans", comment: "Undo toast after Remove for Everyone")) {
                    try SharedPlanWritePlanner.removeForEveryone(item, in: circle)
                }
                onRemoved()
            }]
        )
    }

    func editNameAndPrice(
        of want: SharedPlanBoard.Want,
        item: SharedPlanBoard.Item,
        in circle: SharedPlanBoard.Circle,
        name: String,
        price: Int?
    ) {
        guard let me else { return }
        run(undo: String(localized: "Changed \(item.name)", table: "SharedPlans", comment: "Undo toast after editing a name or price")) {
            try SharedPlanWritePlanner.editNameAndPrice(of: want, item: item, in: circle, name: name, price: price, me: me)
        }
    }

    func correctBoughtCount(of want: SharedPlanBoard.Want, to quantity: Int, in circle: SharedPlanBoard.Circle) {
        run(undo: String(localized: "Corrected the bought count", table: "SharedPlans", comment: "Undo toast after Correct Bought Count")) {
            try SharedPlanWritePlanner.correctBoughtCount(of: want, to: quantity, in: circle)
        }
    }


    // MARK: Running a batch

    enum Feedback {
        case success
        case selection
    }

    /// Plans the writes now, so the plan reflects the board the person saw,
    /// then hands them to the store and offers Undo.
    func run(
        undo message: String,
        feedback: Feedback? = nil,
        _ plan: () throws -> SharedPlanWritePlan
    ) {
        guard let writes = planned(feedback: feedback, plan) else { return }
        Task { await send(writes, undo: message) }
    }

    /// `run`, waiting until the store has the writes. True when every
    /// write was recorded.
    @discardableResult
    func perform(
        undo message: String,
        feedback: Feedback? = nil,
        _ plan: () throws -> SharedPlanWritePlan
    ) async -> Bool {
        guard let writes = planned(feedback: feedback, plan) else { return false }
        return await send(writes, undo: message)
    }

    private func planned(
        feedback: Feedback?,
        _ plan: () throws -> SharedPlanWritePlan
    ) -> SharedPlanWritePlan? {
        let writes: SharedPlanWritePlan
        do {
            writes = try plan()
        } catch let error as SharedPlanWritePlanError {
            AppToast.showError(Self.text(for: error), subtitle: nil)
            return nil
        } catch {
            AppToast.showError(error.localizedDescription, subtitle: nil)
            return nil
        }
        guard !writes.isEmpty else { return nil }
        switch feedback {
        case .success: successFeedback += 1
        case .selection: selectionFeedback += 1
        case nil: break
        }
        return writes
    }

    @discardableResult
    private func send(_ writes: SharedPlanWritePlan, undo message: String) async -> Bool {
        await send(undo: message) { try await store.perform(writes, planID: planID) }
    }

    @discardableResult
    private func send(undo message: String, _ commit: () async throws -> SharedPlanStore.BatchOutcome) async -> Bool {
        do {
            let outcome = try await commit()
            if let record = outcome.undo {
                offerUndo(message, record)
            }
            if let failure = outcome.failure {
                AppToast.showError(
                    String(localized: "Some changes weren't recorded. Try again.", table: "SharedPlans", comment: "Toast after a batch stopped part way"),
                    subtitle: failure.localizedDescription
                )
                return false
            }
            return true
        } catch let error as SharedPlanWritePlanError {
            AppToast.showError(Self.text(for: error), subtitle: nil)
            return false
        } catch {
            AppToast.showError(
                String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                subtitle: error.localizedDescription
            )
            return false
        }
    }

    private func offerUndo(_ message: String, _ record: SharedPlanUndoRecord) {
        show(UndoOffer(message: message, record: record))
        if let undoManager {
            // The undo manager does not keep its target alive, and undoing
            // into one that is gone crashes. A sheet's center goes with the
            // sheet, so the handler holds it: shake-to-undo still works
            // after the sheet closes.
            undoManager.registerUndo(withTarget: self) { [self] _ in
                MainActor.assumeIsolated { undo(record) }
            }
            undoManager.setActionName(message)
        }
    }

    /// Says why a row control is off, in the same place as the Undo
    /// toast, instead of letting the tap fall through to the row (§8.1).
    func explain(_ reason: String) {
        show(UndoOffer(message: reason, record: nil))
        AccessibilityNotification.Announcement(reason).post()
    }

    /// Moves the toast on screen to `center`, for a sheet that is closing:
    /// the toast goes on over the screen underneath for the rest of its
    /// time instead of leaving with the sheet. A toast offered later, for a
    /// write that finishes after the sheet closed, goes there too. Its undo
    /// stays registered once, here.
    func handOffToast(to center: SharedPlanActionCenter) {
        guard center !== self else { return }
        toastTarget = center
        guard let offer = undoOffer else { return }
        undoDismissal?.cancel()
        undoOffer = nil
        center.show(offer)
    }

    private func show(_ offer: UndoOffer) {
        if let toastTarget {
            toastTarget.show(offer)
            return
        }
        undoOffer = offer
        undoDismissal?.cancel()
        undoDismissal = Task { [weak self] in
            try? await Task.sleep(until: offer.ends, clock: .continuous)
            guard !Task.isCancelled, self?.undoOffer?.id == offer.id else { return }
            self?.undoOffer = nil
        }
    }

    func dismissUndo() {
        undoDismissal?.cancel()
        undoOffer = nil
    }

    func undo(_ record: SharedPlanUndoRecord) {
        undoOffer = nil
        undoDismissal?.cancel()
        let me = me
        Task { [store, planID] in
            do {
                let keptLaterChanges = try await store.undo(record, planID: planID, me: me)
                if keptLaterChanges {
                    AppToast.showSuccess(
                        String(localized: "Kept a friend's later change", table: "SharedPlans", comment: "Toast after Undo left someone else's newer change alone"),
                        subtitle: nil
                    )
                }
            } catch {
                AppToast.showError(
                    String(localized: "Couldn't undo", table: "SharedPlans", comment: "Toast when Undo failed"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }

    static func text(for error: SharedPlanWritePlanError) -> String {
        switch error {
        case .combining:
            String(localized: "This circle is being combined. Try again in a moment.", table: "SharedPlans", comment: "Error")
        case .notAnActiveMember:
            String(localized: "That person isn't in the plan anymore.", table: "SharedPlans", comment: "Error")
        case .alreadyBought:
            String(localized: "Already bought, so it stays.", table: "SharedPlans", comment: "Error: a bought item cannot be removed")
        case let .belowBought(minimum):
            String(localized: "\(minimum) already bought, so it can't go lower.", table: "SharedPlans", comment: "Error: a quantity below what is bought")
        case .disputedAllocation:
            String(localized: "Choose between the buyer counts in Decide first.", table: "SharedPlans", comment: "Concurrent buyer counts need an explicit choice")
        case .invalidQuantity:
            String(localized: "Enter a number from 1 to 999.", table: "SharedPlans", comment: "Error")
        case .invalidPrice:
            String(localized: "Enter a price from ¥1 to ¥999,999.", table: "SharedPlans", comment: "Error")
        case .markBudgetFull:
            String(localized: "This circle can't hold more marks.", table: "SharedPlans", comment: "Error: the circle's mark budget is full")
        case .notYourWant:
            String(localized: "Only the person who wants it can change that.", table: "SharedPlans", comment: "Error")
        }
    }
}

// MARK: Presentation

extension View {
    /// Presents the center's questions, number fields and Undo toast, and
    /// plays its haptics. `toastClearance` keeps the toast above a bottom
    /// capsule the screen draws inside its content (§7.1).
    func sharedPlanActions(_ center: SharedPlanActionCenter, toastClearance: CGFloat = 0) -> some View {
        modifier(SharedPlanActionPresenter(center: center, toastClearance: toastClearance))
    }
}

private struct SharedPlanActionPresenter: ViewModifier {
    @Bindable var center: SharedPlanActionCenter
    let toastClearance: CGFloat
    @Environment(\.undoManager) private var undoManager
    @State private var numberText = ""

    func body(content: Content) -> some View {
        content
            // An alert, not a confirmation dialog: on iOS 26 a dialog is a
            // popover pointing at the view it is attached to, and the control
            // that asked is a cell deep inside a UIKit list.
            .alert(
                center.question?.title ?? "",
                isPresented: Binding(
                    get: { center.question != nil },
                    set: { if !$0 { center.question = nil } }
                ),
                presenting: center.question
            ) { question in
                ForEach(question.choices) { choice in
                    Button(choice.title, role: choice.role) {
                        center.answer(question, with: choice)
                    }
                }
                Button(String(localized: "Cancel", table: "SharedPlans", comment: "Button"), role: .cancel) {
                    center.answer(question, with: nil)
                }
            } message: { question in
                if let message = question.message {
                    Text(verbatim: message)
                }
            }
            .alert(
                center.numberEntry?.title ?? "",
                isPresented: Binding(
                    get: { center.numberEntry != nil },
                    set: { if !$0 { center.numberEntry = nil } }
                ),
                presenting: center.numberEntry
            ) { entry in
                TextField(entry.prefix ?? "", text: $numberText)
                    .keyboardType(SharedPlanDigitsKeyboard.current)
                ForEach(entry.choices) { choice in
                    Button(choice.title, role: choice.role) {
                        numberText = ""
                        center.answer(entry, with: choice.perform)
                    }
                }
                Button(entry.confirmTitle) {
                    let digits = numberText.filter(\.isNumber)
                    numberText = ""
                    guard let value = Int(digits), entry.range.contains(value) else {
                        center.answer(entry, with: nil)
                        return
                    }
                    center.answer(entry) { entry.perform(value) }
                }
                Button(String(localized: "Cancel", table: "SharedPlans", comment: "Button"), role: .cancel) {
                    numberText = ""
                    center.answer(entry, with: nil)
                }
            } message: { entry in
                if let message = entry.message {
                    Text(verbatim: message)
                }
            }
            .overlay(alignment: .bottom) {
                SharedPlanUndoToast(offer: center.undoOffer) {
                    if let record = center.undoOffer?.record { center.undo(record) }
                } dismiss: {
                    center.dismissUndo()
                }
                .padding(.bottom, toastClearance)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { center.toastHeight = $0 }
            }
            .sensoryFeedback(.success, trigger: center.successFeedback)
            .sensoryFeedback(.selection, trigger: center.selectionFeedback)
            .onAppear { center.undoManager = undoManager }
            .onChange(of: undoManager) { _, manager in center.undoManager = manager }
    }
}

/// The toast's Undo for VoiceOver, when it has one.
private struct SharedPlanUndoToastAction: ViewModifier {
    let isOn: Bool
    let undo: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content.accessibilityAction(named: Text("Undo", tableName: "SharedPlans", comment: "Button on the toast after a change"), undo)
        } else {
            content
        }
    }
}

/// The Undo toast: slides up from the bottom, above the tab bar (§7.1).
struct SharedPlanUndoToast: View {
    let offer: SharedPlanActionCenter.UndoOffer?
    let undo: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var height: CGFloat = 0
    /// The toast's height while its place still takes taps after it goes.
    @State private var shield: CGFloat?
    @State private var shieldCount = 0

    /// How long the toast's place keeps taking taps after it goes: its
    /// slide out, then about 300 ms, so a late tap on Undo does not land on
    /// the row underneath.
    static let shieldDuration: Duration = .milliseconds(650)

    /// At accessibility sizes the message takes the full width, up to four
    /// lines, and Undo sits under it, so neither the item's name nor the
    /// button's word is cut.
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    @ViewBuilder private var chrome: some View {
        if isStacked {
            let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
            shape.fill(.regularMaterial)
                .overlay(shape.strokeBorder(Color.hairline, lineWidth: 0.5))
        } else {
            Capsule().fill(.regularMaterial)
                .overlay(Capsule().strokeBorder(Color.hairline, lineWidth: 0.5))
        }
    }

    var body: some View {
        ZStack {
            if let offer {
                let layout = isStacked
                    ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(verbatim: offer.message)
                        .font(.subheadline)
                        .lineLimit(isStacked ? 4 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if offer.record != nil {
                        Button(action: undo) {
                            Text("Undo", tableName: "SharedPlans", comment: "Button on the toast after a change")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        .accessibilityIdentifier("shared-plan-undo")
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, offer.record == nil || isStacked ? 18 : 10)
                .padding(.vertical, isStacked ? 14 : 8)
                .frame(minHeight: 52)
                .background { chrome }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .id(offer.id)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                    if value.translation.height > 12 { dismiss() }
                })
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shared-plan-toast")
                .modifier(SharedPlanUndoToastAction(isOn: offer.record != nil, undo: undo))
            } else if let shield {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: shield)
                    .contentShape(.rect)
                    .onTapGesture {}
                    .accessibilityHidden(true)
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: offer?.id)
        .onChange(of: offer?.id) { old, new in
            if old != nil, new == nil, height > 0 {
                shield = height
                shieldCount += 1
            } else {
                shield = nil
            }
        }
        .task(id: shieldCount) {
            guard shield != nil else { return }
            try? await Task.sleep(for: Self.shieldDuration)
            guard !Task.isCancelled else { return }
            shield = nil
        }
    }
}
