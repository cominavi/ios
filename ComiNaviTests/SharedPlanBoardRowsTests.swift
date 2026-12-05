@testable import ComiNavi
import XCTest

/// The row rules of the Plan and Circle screens (design §5.2.4, §5.3), each
/// checked on a real plan document.
@MainActor
final class SharedPlanBoardRowsTests: XCTestCase {
    private typealias Rows = SharedPlanBoardRows

    func testTheVerbIsIllBuyUntilSomeoneBuysAndDecideWhenTwoDo() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊セット", by: "aoi")

        var (item, circle) = try await only(plan, me: "mika")
        XCTAssertEqual(Rows.verb(for: item, in: circle), .illBuy)

        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        (item, circle) = try await only(plan, me: "mika")
        XCTAssertNil(Rows.verb(for: item, in: circle))

        try await plan.claim(need, buyer: "sora", 1, by: "sora")
        (item, circle) = try await only(plan, me: "mika")
        XCTAssertEqual(Rows.verb(for: item, in: circle), .decide)
    }

    func testMeTooIsForPeopleWhoDoNotWantItAndNotWhenSoldOut() async throws {
        let plan = try await BoardPlan()
        try await plan.want("アクスタ", by: "aoi")

        var (item, circle) = try await only(plan, me: "mika")
        XCTAssertTrue(Rows.showsMeToo(item, in: circle, me: "mika"))
        XCTAssertFalse(Rows.showsMeToo(item, in: circle, me: "aoi"))

        try await plan.mark(item.soldOutKey, .boolean(true), by: "hina")
        (item, circle) = try await only(plan, me: "mika")
        XCTAssertFalse(Rows.showsMeToo(item, in: circle, me: "mika"))
        // Nobody can buy a sold-out item, so it asks for no buyer either.
        XCTAssertNil(Rows.verb(for: item, in: circle))
    }

    func testTheTickIsOnOnlyWhenEveryCopyIsBought() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("既刊セット", qty: 2, by: "aoi")
        try await plan.claim(need, buyer: "ren", 2, by: "ren")

        try await plan.bought(need, 1, by: "ren")
        var (item, _) = try await only(plan, me: "ren")
        XCTAssertFalse(Rows.isTicked(item, me: "ren"))
        XCTAssertFalse(Rows.isTicked(item, me: "mika"))

        try await plan.bought(need, 2, by: "ren")
        (item, _) = try await only(plan, me: "ren")
        XCTAssertTrue(Rows.isTicked(item, me: "ren"))
        XCTAssertTrue(Rows.isTicked(item, me: "mika"))
    }

    func testYourTickFillsWhenYourPartIsBought() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊セット", by: "aoi")
        let hina = try await plan.want("新刊セット", by: "hina")
        try await plan.claim(aoi, buyer: "mika", 1, by: "mika")
        try await plan.claim(hina, buyer: "sora", 1, by: "sora")
        try await plan.bought(aoi, 1, by: "mika")

        let (item, _) = try await only(plan, me: "mika")
        // Your errand is done though Sora still has Hina's copy to buy.
        XCTAssertTrue(Rows.isTicked(item, me: "mika"))
        XCTAssertFalse(Rows.isTicked(item, me: "sora"))
        XCTAssertFalse(Rows.isTicked(item, me: "yuki"))
        XCTAssertFalse(Rows.isFullyBought(item))
    }

    func testChipsSumEachPersonsWantsAndMarkWhoIsDone() async throws {
        let plan = try await BoardPlan()
        let first = try await plan.want("新刊", by: "aoi")
        try await plan.want("新刊", qty: 2, by: "aoi")
        try await plan.want("新刊", by: "mika")
        try await plan.claim(first, buyer: "ren", 1, by: "ren")
        try await plan.bought(first, 1, by: "ren")

        let board = try await plan.board(me: "mika")
        let item = try XCTUnwrap(board.circles.first?.items.first)
        let chips = Rows.chips(for: item, in: board)

        XCTAssertEqual(chips.count, 2)
        let quantities = Dictionary(uniqueKeysWithValues: chips.map { ($0.id, $0.quantity) })
        XCTAssertEqual(quantities, ["aoi": 3, "mika": 1])
        XCTAssertEqual(chips.filter(\.isMe).map(\.id), ["mika"])
        // Aoi has 1 of 3 bought, so her chip is not done.
        XCTAssertFalse(chips.contains(where: \.isFullyBought))
    }

    func testAnErrandRowListsThePeopleYouBuyFor() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊セット", qty: 2, by: "aoi")
        let yuki = try await plan.want("新刊セット", by: "yuki")
        try await plan.want("新刊セット", by: "hina")
        try await plan.claim(aoi, buyer: "ren", 2, by: "ren")
        try await plan.claim(yuki, buyer: "ren", 1, by: "yuki")

        let board = try await plan.board(me: "ren")
        let circle = try XCTUnwrap(board.circles.first)
        let item = try XCTUnwrap(circle.items.first)
        let row = Rows.errandRow(item, in: circle, board: board, context: .init())

        // Hina's copy has no buyer, but it is not Ren's errand.
        let quantities = Dictionary(uniqueKeysWithValues: row.chips.map { ($0.id, $0.quantity) })
        XCTAssertEqual(quantities, ["aoi": 2, "yuki": 1])
        // Yuki put it on Ren's list, so the row says so.
        guard case .errand(let note) = row.style else {
            return XCTFail("Expected an errand row")
        }
        XCTAssertNotNil(note)
        XCTAssertFalse(row.showsMeToo)
    }

    func testAnErrandSomeoneElseIsAlsoBuyingAsksForADecision() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("色紙", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "sora", 1, by: "sora")

        let board = try await plan.board(me: "ren")
        let circle = try XCTUnwrap(board.circles.first)
        let item = try XCTUnwrap(circle.items.first)
        let row = Rows.errandRow(item, in: circle, board: board, context: .init())

        XCTAssertEqual(row.verb, .decide)
    }

    func testAShortItemNameNeverBreaksInsideButStillBreaksAtSpaces() {
        let joiner = "\u{2060}"
        XCTAssertEqual(SharedPlanText.keepingWhole("新刊"), "新\(joiner)刊")
        XCTAssertEqual(SharedPlanText.keepingWhole("CD 2"), "C\(joiner)D 2")
        let long = String(repeating: "あ", count: SharedPlanText.wholeNameLimit + 1)
        XCTAssertEqual(SharedPlanText.keepingWhole(long), long, "A long name wraps as usual")
    }

    func testABoughtCountWrapsOnlyAfterItsSeparator() {
        let nbsp = "\u{00A0}"
        XCTAssertEqual(
            SharedPlanText.keepingCountTogether(" · 2 of 4 bought"),
            " · 2\(nbsp)of\(nbsp)4\(nbsp)bought"
        )
        XCTAssertEqual(
            SharedPlanText.keepingCountTogether("Sold out · 1 of 2 bought"),
            "Sold out · 1\(nbsp)of\(nbsp)2\(nbsp)bought"
        )
        XCTAssertEqual(
            SharedPlanText.keepingCountTogether(" · 2개 중 1개 구매함"),
            " · 2개\(nbsp)중\(nbsp)1개\(nbsp)구매함"
        )
        XCTAssertEqual(SharedPlanText.keepingCountTogether("・2個中1個買えた"), "・2個中1個買えた")
        XCTAssertEqual(SharedPlanText.keepingCountTogether("Bought by you"), "Bought by you")
    }

    func testARowFollowsWhetherThePlanCanBeEdited() async throws {
        let plan = try await BoardPlan()
        try await plan.want("CD", by: "aoi")
        let board = try await plan.board(me: "mika")
        let circle = try XCTUnwrap(board.circles.first)
        let item = try XCTUnwrap(circle.items.first)

        let editable = Rows.itemRow(item, in: circle, board: board, context: .init())
        XCTAssertTrue(editable.canEdit)
        XCTAssertNil(editable.disabledReason)

        let offline = Rows.itemRow(
            item, in: circle, board: board,
            context: .init(canEdit: false, disabledReason: "Offline")
        )
        XCTAssertFalse(offline.canEdit)
        XCTAssertEqual(offline.disabledReason, "Offline")
    }

    func testALensKeepsRowsShownUntilTheLensChanges() {
        let memory = SharedPlanLensMemory()
        XCTAssertEqual(memory.rows(matching: ["a", "b"], lens: .toBuy), ["a", "b"])
        // "a" was bought while you looked: it stays until you change lens.
        XCTAssertEqual(memory.rows(matching: ["b"], lens: .toBuy), ["a", "b"])
        XCTAssertEqual(memory.rows(matching: ["b", "c"], lens: .toBuy), ["a", "b", "c"])
        XCTAssertEqual(memory.rows(matching: ["b"], lens: .needsBuyer), ["b"])
    }

    private func only(
        _ plan: BoardPlan,
        me: String
    ) async throws -> (SharedPlanBoard.Item, SharedPlanBoard.Circle) {
        let board = try await plan.board(me: me)
        let circle = try XCTUnwrap(board.circles.first)
        XCTAssertEqual(circle.items.count, 1)
        return (try XCTUnwrap(circle.items.first), circle)
    }
}
