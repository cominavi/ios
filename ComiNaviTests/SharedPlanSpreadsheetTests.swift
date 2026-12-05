@testable import ComiNavi
import XCTest

/// The spreadsheet export of design §5.12.1: one line per want, in the
/// board's order, and a CSV that spreadsheet apps open intact.
final class SharedPlanSpreadsheetTests: XCTestCase {
    func testOneLinePerWantWithItsBuyerAndBoughtCount() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", price: 500, qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 2, by: "ren")
        try await plan.bought(aoi, 1, by: "ren")
        try await plan.want("新刊", price: 500, by: "yuki")
        let empty = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 104, wcID: 19_000_001))
        try await plan.addCircle(empty, by: "mika")
        let board = try await plan.board(
            me: "mika",
            places: [
                BoardPlan.circle.wcID: SharedPlanBoardPlace(day: 1, areaOrder: 0, blockOrder: 0, spaceNo: 4, spaceNoSub: 0),
                empty.wcID: SharedPlanBoardPlace(day: 2, areaOrder: 0, blockOrder: 0, spaceNo: 1, spaceNoSub: 0),
            ]
        )

        let rows = SharedPlanSpreadsheet.rows(board: board, language: .english) { wcID in
            wcID == empty.wcID
                ? .init(day: 2, hall: "East 7", space: "East A01a", name: "Quiet, Circle")
                : .init(day: 1, hall: "West", space: "West あ04a", name: "smycke")
        }
        XCTAssertEqual(rows, [
            ["Day", "Hall", "Space", "Circle", "Item", "Price", "Wanted by", "Wanted", "Buyer", "Bought", "Sold out"],
            ["1", "West", "West あ04a", "smycke", "新刊", "500", "Aoi", "2", "Ren", "1", "no"],
            ["1", "West", "West あ04a", "smycke", "新刊", "500", "Yuki", "1", "", "0", "no"],
            ["2", "East 7", "East A01a", "Quiet, Circle", "", "", "", "", "", "", ""],
        ])

        let csv = String(decoding: SharedPlanSpreadsheet.csv(rows).dropFirst(3), as: UTF8.self)
        XCTAssertEqual(SharedPlanSpreadsheet.csv(rows).prefix(3), Data([0xEF, 0xBB, 0xBF]))
        XCTAssertTrue(csv.hasSuffix("2,East 7,East A01a,\"Quiet, Circle\",,,,,,,\r\n"))
    }

    func testTheHeaderIsJapaneseInJapanese() async throws {
        let plan = try await BoardPlan()
        try await plan.want("アクスタ", by: "aoi")
        let hash = try await plan.onlyItem(me: "mika").hash
        try await plan.mark("so1.\(hash)", .boolean(true), by: "ren")
        let board = try await plan.board(me: "mika")
        let rows = SharedPlanSpreadsheet.rows(board: board, language: .japanese) { _ in
            .init(name: "smycke")
        }
        XCTAssertEqual(rows.first?.first, "日")
        XCTAssertEqual(rows.last?.last, "はい", "a sold-out item says so")
    }

    func testAFileNameNeverHoldsASlash() {
        XCTAssertEqual(SharedPlanSpreadsheet.fileName(planName: "Day 1/2 run"), "Day 1-2 run.csv")
        XCTAssertEqual(SharedPlanSpreadsheet.fileName(planName: "  "), "Plan.csv")
    }
}
