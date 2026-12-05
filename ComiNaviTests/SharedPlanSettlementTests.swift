@testable import ComiNavi
import XCTest

/// Who Owes Whom (design §5.18): copies the ledger attributes, priced by the
/// price paid or the want's own price, netted per pair; what is left out is
/// listed.
final class SharedPlanSettlementTests: XCTestCase {
    func testEachPairIsNettedAndTheLargestDebtComesFirst() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", price: 500, qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 2, by: "ren")
        try await plan.bought(aoi, 2, by: "ren")
        let mika = try await plan.want("既刊", price: 500, by: "mika")
        try await plan.claim(mika, buyer: "ren", 1, by: "ren")
        try await plan.bought(mika, 1, by: "ren")
        let ren = try await plan.want("アクスタ", price: 300, by: "ren")
        try await plan.claim(ren, buyer: "mika", 1, by: "mika")
        try await plan.bought(ren, 1, by: "mika")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))

        XCTAssertEqual(settlement.debts.map(\.id), ["aoi>ren", "mika>ren"])
        XCTAssertEqual(settlement.debts.map(\.amount), [1_000, 200])
        XCTAssertEqual(settlement.debt(between: "ren", and: "mika")?.lines.count, 2)
        XCTAssertEqual(settlement.net(for: "mika"), 200)
        XCTAssertEqual(settlement.net(for: "ren"), -1_200)
        XCTAssertTrue(settlement.unpricedItems.isEmpty)
        XCTAssertEqual(settlement.unclearItemCount, 0)
    }

    func testThePricePaidWinsOverTheWantsOwnPrice() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊セット", price: 1_000, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.bought(aoi, 1, by: "ren")
        let hash = try await plan.onlyItem(me: "mika").hash
        try await plan.mark("pp.\(hash)", .integer(1_200), by: "ren")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertEqual(settlement.debts.first?.amount, 1_200)
    }

    func testCopiesWithoutAPriceAreListedAndLeftOut() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("ステッカー", qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 2, by: "ren")
        try await plan.bought(aoi, 2, by: "ren")
        let yuki = try await plan.want("ステッカー", by: "yuki")
        try await plan.claim(yuki, buyer: "ren", 1, by: "ren")
        try await plan.bought(yuki, 1, by: "ren")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertTrue(settlement.debts.isEmpty)
        XCTAssertEqual(settlement.unpricedItems.map(\.itemName), ["ステッカー"])
        XCTAssertEqual(settlement.unpricedItems.first?.copies, 3)
    }

    func testYourOwnCopiesOweNobody() async throws {
        let plan = try await BoardPlan()
        let mika = try await plan.want("新刊", price: 500, qty: 2, by: "mika")
        try await plan.claim(mika, buyer: "mika", 2, by: "mika")
        try await plan.bought(mika, 2, by: "mika")
        let aoi = try await plan.want("既刊", price: 700, by: "aoi")
        // Aoi corrects her own bought count with no claim: she bought it.
        try await plan.bought(aoi, 1, by: "aoi")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertTrue(settlement.isEmpty)
    }

    func testABuyerWhoLeftIsStillOwed() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", price: 800, by: "aoi")
        try await plan.claim(aoi, buyer: "kai", 1, by: "kai")
        try await plan.bought(aoi, 1, by: "kai")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertEqual(settlement.debts.map(\.id), ["aoi>kai"])
        XCTAssertEqual(settlement.debts.first?.amount, 800)
    }

    func testACopyNobodyCanPlaceIsLeftOutAsUnclear() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", price: 500, qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.claim(aoi, buyer: "hina", 1, by: "hina")
        // Mika corrects the count: one of the two was bought, by whom?
        try await plan.bought(aoi, 1, by: "mika")

        let settlement = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertTrue(settlement.debts.isEmpty)
        XCTAssertEqual(settlement.unclearItemCount, 1)
    }

    func testACopyTwoPeopleTickedAtOnceIsLeftOutUntilTheCountIsDecided() async throws {
        let plan = try await BoardPlan()
        let yuki = try await plan.want("新刊", price: 800, by: "yuki")
        try await plan.claim(yuki, buyer: "aoi", 1, by: "aoi")
        // Aoi, who claimed it, and Sora, who did not, both record buying it
        // at the same moment.
        let sora = try await plan.fork()
        try await plan.bought(yuki, 1, by: "sora", in: sora)
        try await plan.bought(yuki, 1, by: "aoi")
        try await plan.merge(sora)

        let open = try await plan.board(me: "mika")
        XCTAssertTrue(open.decisions.contains {
            if case .boughtCount = $0.kind { return $0.needID == yuki }
            return false
        })
        let undecided = SharedPlanSettlement.make(board: open)
        XCTAssertTrue(undecided.debts.isEmpty)
        XCTAssertEqual(undecided.unclearItemCount, 1)

        // Someone answers "1 bought"; the copy is Aoi's, who claimed it.
        try await plan.bought(yuki, 1, by: "mika")
        let decided = SharedPlanSettlement.make(board: try await plan.board(me: "mika"))
        XCTAssertEqual(decided.debts.map(\.id), ["yuki>aoi"])
        XCTAssertEqual(decided.debts.first?.amount, 800)
        XCTAssertEqual(decided.unclearItemCount, 0)
    }

    func testAPaidMarkLastsOnlyForTheAmountItWasMadeFor() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SharedPlanSettlementTests"))
        defaults.removePersistentDomain(forName: "SharedPlanSettlementTests")
        let marks = SharedPlanPaidMarks(defaults: defaults)
        let debt = SharedPlanSettlement.Debt(debtorUserID: "mika", creditorUserID: "ren", amount: 3_000, lines: [])
        let grown = SharedPlanSettlement.Debt(debtorUserID: "mika", creditorUserID: "ren", amount: 4_000, lines: [])

        marks.setPaid(true, for: debt, planID: "plan")
        XCTAssertTrue(marks.isPaid(debt, planID: "plan"))
        XCTAssertFalse(marks.isPaid(grown, planID: "plan"), "a debt that grew is unpaid again")
        XCTAssertFalse(marks.isPaid(debt, planID: "other"))
        marks.setPaid(false, for: debt, planID: "plan")
        XCTAssertFalse(marks.isPaid(debt, planID: "plan"))
    }
}
