@testable import ComiNavi
import XCTest

final class SharedPlanItemMenuTests: XCTestCase {
    func testQuickAddUsesBoardGroupingAndOnlyJoinsOnce() async throws {
        let plan = try await BoardPlan()
        let book = ShinagakiItemList.Item(name: "Artbook", priceJPY: 500)
        XCTAssertEqual(book.planAction(in: nil, me: "mika"), .add)
        try await plan.want("Art Book 2", price: 500, by: "ren")
        let similar = try await plan.board(me: "mika")
        XCTAssertEqual(book.planAction(in: similar.circles.first, me: "mika"), .add)

        try await plan.want("ART BOOK", price: 500, by: "ren")
        try await plan.want("Artbook", price: 900, by: "mika")
        let board = try await plan.board(me: "mika")
        let circle = try XCTUnwrap(board.circles.first)
        let matching = try XCTUnwrap(circle.items.first { $0.sourceName == "ART BOOK" })
        XCTAssertEqual(book.planAction(in: circle, me: "mika"), .meToo(matching))
        var edition = book
        edition.priceJPY = 900
        XCTAssertEqual(edition.planAction(in: circle, me: "mika"), .inPlan)
        edition.priceJPY = 300
        XCTAssertEqual(edition.planAction(in: circle, me: "mika"), .add)
        edition.priceJPY = nil
        XCTAssertEqual(edition.planAction(in: circle, me: "mika"), .meToo(matching))

        try await plan.want("Artbook", price: 500, by: "mika")
        let joined = try await plan.board(me: "mika")
        XCTAssertEqual(book.planAction(in: joined.circles.first, me: "mika"), .inPlan)
    }

    func testUnnamedSetsHaveDistinctNamesThatPreserveQuantities() {
        let set = ShinagakiItemList.Item(priceJPY: 1500, contents: [
            .init(name: "Book", quantity: 1), .init(name: "Print", quantity: 2),
        ])
        XCTAssertEqual(set.planName, "Book + Print\u{00A0}×2")
    }
}
