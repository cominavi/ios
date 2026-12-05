@testable import ComiNavi
import XCTest

/// The next-circle accessory's choice (design §5.5) on a real plan document.
final class SharedPlanNextCircleTests: XCTestCase {
    private let east = SharedPlanCircleKey(comiketNo: 104, wcID: 1_000)!
    private let west = SharedPlanCircleKey(comiketNo: 104, wcID: 2_000)!
    private let south = SharedPlanCircleKey(comiketNo: 104, wcID: 3_000)!
    private let tomorrow = SharedPlanCircleKey(comiketNo: 104, wcID: 4_000)!

    private var places: [Int: SharedPlanBoardPlace] {
        [
            1_000: SharedPlanBoardPlace(day: 1, areaOrder: 0, blockOrder: 1, spaceNo: 4, spaceNoSub: 0),
            2_000: SharedPlanBoardPlace(day: 1, areaOrder: 3, blockOrder: 2, spaceNo: 1, spaceNoSub: 0),
            3_000: SharedPlanBoardPlace(day: 1, areaOrder: 5, blockOrder: 1, spaceNo: 9, spaceNoSub: 1),
            4_000: SharedPlanBoardPlace(day: 2, areaOrder: 0, blockOrder: 1, spaceNo: 1, spaceNoSub: 0),
        ]
    }

    /// Mika buys at east (2 copies), west and tomorrow; Ren buys at south.
    private func plan() async throws -> BoardPlan {
        let plan = try await BoardPlan(addCircle: false)
        for key in [south, west, east, tomorrow] { try await plan.addCircle(key, by: "mika") }
        let atEast = try await plan.want("新刊", qty: 2, by: "aoi", at: east)
        try await plan.claim(atEast, buyer: "mika", 2, by: "mika", at: east)
        let atWest = try await plan.want("グッズ", by: "aoi", at: west)
        try await plan.claim(atWest, buyer: "mika", 1, by: "mika", at: west)
        let atSouth = try await plan.want("本", by: "aoi", at: south)
        try await plan.claim(atSouth, buyer: "ren", 1, by: "ren", at: south)
        let later = try await plan.want("色紙", by: "aoi", at: tomorrow)
        try await plan.claim(later, buyer: "mika", 1, by: "mika", at: tomorrow)
        return plan
    }

    func testNextFollowsTheWalkingRouteAndLaterGoesLast() async throws {
        let board = try await plan().board(me: "mika", places: places)

        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: board, day: 1, me: "mika", later: [], visible: nil),
            .circle(wcID: 1_000, toBuy: 2, isAfterVisible: false)
        )
        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: board, day: 1, me: "mika", later: [1_000], visible: nil),
            .circle(wcID: 2_000, toBuy: 1, isAfterVisible: false)
        )
        XCTAssertEqual(SharedPlanNextCircle.deferring(1_000, in: [1_000, 2_000]), [2_000, 1_000])
    }

    func testOnACircleScreenItShowsTheOneAfter() async throws {
        let board = try await plan().board(me: "mika", places: places)

        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: board, day: 1, me: "mika", later: [], visible: 1_000),
            .circle(wcID: 2_000, toBuy: 1, isAfterVisible: true)
        )
        // The last stop points back to the first one still to visit.
        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: board, day: 1, me: "mika", later: [], visible: 2_000),
            .circle(wcID: 1_000, toBuy: 2, isAfterVisible: true)
        )
        // A circle you buy nothing at changes nothing.
        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: board, day: 1, me: "mika", later: [], visible: 3_000),
            .circle(wcID: 1_000, toBuy: 2, isAfterVisible: false)
        )
    }

    func testMapMarkersTellEachCirclesState() async throws {
        let plan = try await plan()
        var board = try await plan.board(me: "mika", places: places)
        func marker(_ key: SharedPlanCircleKey) -> SharedPlanMapMarker? {
            board.circles.first { $0.key == key }.flatMap(SharedPlanMapMarker.marker(for:))
        }
        XCTAssertEqual(marker(east), .buying)
        // Ren buys everything at south: nothing for Mika to tell.
        XCTAssertNil(marker(south))

        let southNeed = try XCTUnwrap(board.circles.first { $0.key == south }?.items.first?.wants.first?.needID)
        try await plan.bought(southNeed, 1, by: "ren", at: south)
        try await plan.mark("memberOutcome", .string("unavailable"), by: "ren", at: west)
        board = try await plan.board(me: "mika", places: places)
        XCTAssertEqual(marker(south), .allBought)
        XCTAssertEqual(marker(west), .soldOut)

        let other = try await BoardPlan(addCircle: false)
        try await other.addCircle(east, by: "aoi")
        try await other.want("新刊", by: "aoi", at: east)
        board = try await other.board(me: "mika", places: places)
        XCTAssertEqual(marker(east), .needsBuyer)
    }

    func testBoughtAndSoldOutCirclesDropOutUntilNothingIsLeft() async throws {
        let plan = try await plan()
        let board = try await plan.board(me: "mika", places: places)
        let eastNeed = try XCTUnwrap(board.circles.first { $0.key == east }?.items.first?.wants.first?.needID)
        try await plan.bought(eastNeed, 2, by: "mika", at: east)
        try await plan.mark("memberOutcome", .string("unavailable"), by: "ren", at: west)

        let after = try await plan.board(me: "mika", places: places)
        XCTAssertEqual(
            SharedPlanNextCircle.pick(board: after, day: 1, me: "mika", later: [], visible: nil),
            .nothingLeft(bought: 2)
        )
    }
}
