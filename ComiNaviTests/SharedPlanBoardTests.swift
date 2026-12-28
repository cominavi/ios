@testable import ComiNavi
import XCTest

/// The board's rules (design §3), each checked on a real plan document:
/// grouping, the status table, attribution, marks, decisions, lenses and
/// walking order.
final class SharedPlanBoardTests: XCTestCase {
    private typealias Board = SharedPlanBoard

    // MARK: Status table (§3.3)

    func testNobodyBuyingThenNeedsABuyerForOnePerson() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊セット", by: "aoi")
        let yuki = try await plan.want("新刊 セット", by: "yuki")

        var item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.status, .needsBuyer(.nobody))
        XCTAssertEqual(item.wanted, 2)
        XCTAssertEqual(item.lenses, [.all, .needsBuyer])

        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.status, .needsBuyer(.forRequesters(["yuki"])))

        try await plan.claim(yuki, buyer: "ren", 1, by: "ren")
        item = try await plan.onlyItem(me: "ren")
        XCTAssertEqual(item.status, .buying(buyerUserIDs: ["ren"], bought: 0, wanted: 2))
        XCTAssertEqual(item.lenses, [.all, .toBuy])

        try await plan.bought(aoi, 1, by: "ren")
        item = try await plan.onlyItem(me: "ren")
        XCTAssertEqual(item.status, .buying(buyerUserIDs: ["ren"], bought: 1, wanted: 2))

        try await plan.bought(yuki, 1, by: "ren")
        item = try await plan.onlyItem(me: "ren")
        XCTAssertEqual(item.status, .bought(byUserIDs: ["ren"]))
        XCTAssertEqual(item.lenses, [.all])
    }

    func testSoldOutItemAndWholeCircle() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("アクスタ", qty: 3, by: "aoi")
        try await plan.claim(need, buyer: "ren", 3, by: "ren")
        try await plan.bought(need, 1, by: "ren")
        var item = try await plan.onlyItem(me: "ren")
        try await plan.mark(item.soldOutKey, .boolean(true), by: "hina")

        item = try await plan.onlyItem(me: "ren")
        XCTAssertEqual(
            item.status,
            .soldOut(reporterUserID: "hina", bought: 1, wanted: 3, wholeCircle: false)
        )
        XCTAssertEqual(item.soldOut?.reporterUserID, "hina")
        // Nothing left to buy there, so it leaves To Buy and Needs a Buyer.
        XCTAssertEqual(item.lenses, [.all])

        try await plan.mark(item.soldOutKey, .null, by: "hina")
        try await plan.mark("memberOutcome", .string("unavailable"), by: "sora")
        item = try await plan.onlyItem(me: "ren")
        XCTAssertEqual(
            item.status,
            .soldOut(reporterUserID: "sora", bought: 1, wanted: 3, wholeCircle: true)
        )
        let board = try await plan.board(me: "ren")
        XCTAssertEqual(board.circles.first?.soldOut?.reporterUserID, "sora")
        // A cleared key still counts toward the circle's field budget.
        XCTAssertEqual(board.circles.first?.communicationFieldCount, 2)
    }

    func testOverClaimedWantIsADecision() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新作カードゲーム", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "sora", 1, by: "sora")

        let board = try await plan.board(me: "mika")
        let item = try XCTUnwrap(board.circles.first?.items.first)
        XCTAssertEqual(item.status, .needsDecision(overClaimedBuyers: ["ren", "sora"]))
        XCTAssertTrue(item.wants[0].isOverClaimed)
        XCTAssertEqual(board.decisions.map(\.kind), [.overClaimed(buyerUserIDs: ["ren", "sora"])])
        XCTAssertNil(board.decisions.first?.conflict)
    }

    func testAClaimBySomeoneWhoLeftCountsForNothing() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", by: "aoi")
        try await plan.claim(need, buyer: "kai", 1, by: "kai")

        let item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.status, .needsBuyer(.buyerLeft("kai")))
        XCTAssertEqual(item.wants[0].claimed, 0)
        XCTAssertEqual(item.wants[0].departedClaims, ["kai": 1])
        XCTAssertTrue(item.lenses.contains(.needsBuyer))
    }

    // MARK: Grouping (§3.1)

    func testItemsGroupByKeySplitByPriceAndKeepNearDuplicatesTogether() async throws {
        let plan = try await BoardPlan()
        _ = try await plan.want("新刊", price: 500, by: "aoi")
        _ = try await plan.want("アクスタ", by: "ren")
        _ = try await plan.want("新刊", price: 1_000, by: "hina")
        _ = try await plan.want("新刊", by: "sora")
        _ = try await plan.want("ＮＥＷ　Ｂｏｏｋ", by: "yuki")
        _ = try await plan.want("【新刊】", by: "yuki")

        let items = try await plan.board(me: "mika").circles[0].items
        XCTAssertEqual(items.map(\.name), ["新刊", "新刊", "【新刊】", "アクスタ", "NEW Book"])
        XCTAssertEqual(items.map(\.splitPrice), [500, 1_000, nil, nil, nil])
        // Sora's unpriced want joins the item holding the key's oldest want.
        XCTAssertEqual(items[0].wants.map(\.requesterUserID), ["aoi", "sora"])
        XCTAssertEqual(items[0].price, 500)
        XCTAssertEqual(
            items[0].hash,
            SharedPlanItemKey.hash(key: "新刊", splitPrice: 500)
        )
        XCTAssertEqual(items[4].sourceName, "ＮＥＷ　Ｂｏｏｋ")
        XCTAssertEqual(items[4].hash, SharedPlanItemKey.hash(key: "newbook", splitPrice: nil))
    }

    func testRenamingOnePriceGroupChangesTheHashesAtBothNames() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Set", price: 500, by: "aoi")
        try await plan.want("Set", price: 800, by: "ren")
        try await plan.want("Book", price: 900, by: "hina")
        let circle = try await plan.board(me: "mika").circles[0]
        let hashes = circle.itemHashes(afterEditing: circle.items[0], name: "BOOK", price: 600)
        XCTAssertEqual(hashes, [
            circle.items[0].hash: SharedPlanItemKey.hash(key: "book", splitPrice: 600),
            circle.items[1].hash: SharedPlanItemKey.hash(key: "set", splitPrice: nil),
            circle.items[2].hash: SharedPlanItemKey.hash(key: "book", splitPrice: 900),
        ])
    }

    func testPricePaidReplacesTheListedPrice() async throws {
        let plan = try await BoardPlan()
        _ = try await plan.want("新刊", price: 500, by: "aoi")
        var item = try await plan.onlyItem(me: "mika")
        try await plan.mark(item.pricePaidKey, .integer(700), by: "ren")
        item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.listedPrice, 500)
        XCTAssertEqual(item.price, 700)
        XCTAssertEqual(item.pricePaid?.reporterUserID, "ren")
    }

    // MARK: Attribution (§3.2)

    func testEachBuyersTickIsTheirsAndACorrectionFillsInClaimOrder() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", qty: 2, by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "hina", 1, by: "hina")
        try await plan.bought(need, 1, by: "hina")

        var want = try await plan.onlyItem(me: "mika").wants[0]
        XCTAssertEqual(want.buyer("ren")?.boughtPart, 0)
        XCTAssertEqual(want.buyer("hina")?.boughtPart, 1)
        XCTAssertFalse(want.isAttributionUnclear)
        // Hina is done, so only Ren is still buying.
        let partly = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(partly.status, .buying(buyerUserIDs: ["ren"], bought: 1, wanted: 2))

        try await plan.bought(need, 2, by: "ren")
        var item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.status, .bought(byUserIDs: ["ren", "hina"]))

        // Mika is no buyer: her correction from 0 to 1 cannot be placed
        // between Ren and Hina.
        try await plan.bought(need, 0, by: "mika")
        try await plan.bought(need, 1, by: "mika")
        want = try await plan.onlyItem(me: "mika").wants[0]
        XCTAssertEqual(want.buyers.map(\.boughtPart).reduce(0, +), 1)
        XCTAssertTrue(want.isAttributionUnclear)
        item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.status, .buying(buyerUserIDs: ["ren", "hina"], bought: 1, wanted: 2))
    }

    func testPutOnSomeonesListRecordsWhoAddedIt() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "mika")
        let buyer = try await plan.onlyItem(me: "ren").wants[0].buyers[0]
        XCTAssertEqual(buyer.assignedByUserID, "mika")
    }

    // MARK: Decisions (§3.6)

    func testBoughtTwiceAtOnceOffersCountBoth() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊セット", qty: 3, by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "sora", 2, by: "sora")
        try await plan.bought(need, 1, by: "sora")

        let other = try await plan.fork()
        try await plan.bought(need, 2, by: "ren")
        try await plan.bought(need, 2, by: "sora", in: other)
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        let decision = try XCTUnwrap(board.decisions.first)
        // base 1, Ren +1, Sora +1.
        XCTAssertEqual(decision.kind, .boughtCount(base: 1, countBoth: 3))
        XCTAssertEqual(decision.needID, need)
        let item = try XCTUnwrap(board.circles.first?.items.first)
        XCTAssertEqual(item.status, .needsDecision(overClaimedBuyers: []))
        XCTAssertTrue(item.wants[0].isAttributionUnclear)
        XCTAssertTrue(board.automaticResolutions.isEmpty)
    }

    func testEqualMarksSettleThemselves() async throws {
        let plan = try await BoardPlan()
        _ = try await plan.want("新刊", by: "aoi")
        let key = try await plan.onlyItem(me: "mika").soldOutKey
        let other = try await plan.fork()
        try await plan.mark(key, .boolean(true), by: "hina")
        try await plan.mark(key, .boolean(true), by: "sora", in: other)
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        XCTAssertTrue(board.decisions.isEmpty)
        XCTAssertEqual(board.automaticResolutions.map(\.kind), [.equalValues])
        XCTAssertEqual(board.circles[0].items[0].status.isSoldOut, true)
    }

    func testCircleAddedTwiceShowsBothListsAndCombines() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let other = try await plan.fork()
        try await plan.addCircle(by: "mika")
        try await plan.addCircle(by: "aoi", in: other)
        _ = try await plan.want("新刊", by: "mika")
        _ = try await plan.want("アクスタ", by: "aoi", in: other)
        try await other.merge(await plan.document.save())
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        let circle = try XCTUnwrap(board.circles.first)
        XCTAssertTrue(circle.isCombining)
        XCTAssertEqual(Set(circle.items.map(\.name)), ["新刊", "アクスタ"])
        XCTAssertEqual(board.automaticResolutions.map(\.kind), [.combine])
        XCTAssertTrue(board.decisions.isEmpty)
        let otherBoard = SharedPlanBoard.make(
            source: try await other.boardSource(),
            members: BoardPlan.members,
            me: "aoi"
        )
        XCTAssertEqual(
            [board, otherBoard].filter { $0.automaticResolutions.first?.isDesignatedHere == true }.count,
            1,
            "exactly one of the two devices settles it"
        )
    }

    func testRemovedWhileBoughtIsKeptOnTheBoard() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        let other = try await plan.fork()
        try await plan.removeWant(need, by: "aoi")
        try await plan.bought(need, 1, by: "ren", in: other)
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        let want = try XCTUnwrap(board.circles.first?.items.first?.wants.first)
        XCTAssertTrue(want.isRemovedPendingDecision)
        XCTAssertEqual(board.circles[0].items[0].status, .needsDecision(overClaimedBuyers: []))
        XCTAssertEqual(board.automaticResolutions.map(\.kind), [.keep])
    }

    // MARK: Walking order (§3.7) and identity

    func testCirclesFollowTheWalkingRouteNotWCID() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let keys = [3_000, 1_000, 2_000, 4_000].map {
            SharedPlanCircleKey(comiketNo: 104, wcID: $0)!
        }
        for key in keys { try await plan.addCircle(key, by: "mika") }
        let places: [Int: SharedPlanBoardPlace] = [
            1_000: SharedPlanBoardPlace(day: 2, areaOrder: 0, blockOrder: 1, spaceNo: 1, spaceNoSub: 0),
            2_000: SharedPlanBoardPlace(day: 1, areaOrder: 3, blockOrder: 9, spaceNo: 40, spaceNoSub: 1),
            3_000: SharedPlanBoardPlace(day: 1, areaOrder: 3, blockOrder: 9, spaceNo: 40, spaceNoSub: 0),
        ]
        let board = try await plan.board(me: "mika", places: places)
        XCTAssertEqual(board.circles.map(\.key.wcID), [3_000, 2_000, 1_000, 4_000])
        XCTAssertEqual(board.members["kai"]?.isActive, false)
        XCTAssertEqual(board.members["mika"]?.colorIndex, 0)
        XCTAssertEqual(board.members["aoi"]?.colorIndex, 1)
    }

    func testBuilderReusesUnchangedCircles() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let first = SharedPlanCircleKey(comiketNo: 104, wcID: 1_000)!
        let second = SharedPlanCircleKey(comiketNo: 104, wcID: 2_000)!
        try await plan.addCircle(first, by: "mika")
        try await plan.addCircle(second, by: "mika")
        let need = try await plan.want("新刊", by: "aoi", at: first)

        let builder = SharedPlanBoardBuilder()
        let before = builder.build(
            source: try await plan.source(),
            members: BoardPlan.members,
            me: "mika",
            places: [:]
        )
        try await plan.claim(need, buyer: "ren", 1, by: "ren", at: first)
        let after = builder.build(
            source: try await plan.source(),
            members: BoardPlan.members,
            me: "mika",
            places: [:]
        )
        XCTAssertEqual(before.circle(2_000), after.circle(2_000))
        XCTAssertNotEqual(before.circle(1_000), after.circle(1_000))
        let fresh = SharedPlanBoard.make(
            source: try await plan.source(),
            members: BoardPlan.members,
            me: "mika"
        )
        XCTAssertEqual(after, fresh)
    }
}

extension SharedPlanBoard.Status {
    var isSoldOut: Bool {
        if case .soldOut = self { return true }
        return false
    }
}

enum BoardPlanError: Error {
    case notOneItem
}

/// A plan document and a clock for board and planner tests. Every write is
/// a real semantic operation, so the ledger and conflicts are real too.
final class BoardPlan: @unchecked Sendable {
    static let planID = "6f1d3c1e-58a2-4bb0-9f53-0d1f0a0c7e11"
    static let circle = SharedPlanCircleKey(comiketNo: 104, wcID: 19_016_572)!

    static let members: [SharedPlanMember] = {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let names = ["mika", "aoi", "ren", "hina", "sora", "yuki", "kai"]
        return names.enumerated().map { index, name in
            SharedPlanMember(
                userID: name,
                displayName: name.capitalized,
                avatarURL: nil,
                role: index == 0 ? .owner : .editor,
                membershipStatus: name == "kai" ? .removed : .active,
                joinedAt: base.addingTimeInterval(Double(index) * 60),
                removedAt: name == "kai" ? base.addingTimeInterval(3_600) : nil
            )
        }
    }()

    let document: SharedPlanAutomergeDocument
    private var clock = Date(timeIntervalSince1970: 1_790_000_000)

    init(addCircle: Bool = true) async throws {
        document = try SharedPlanAutomergeDocument(
            fixturePlanID: Self.planID,
            comiketNo: 104,
            replicaID: UUID()
        )
        if addCircle { try await self.addCircle(by: "mika") }
    }

    private func now() -> Date {
        clock = clock.addingTimeInterval(1)
        return clock
    }

    func fork() async throws -> SharedPlanAutomergeDocument {
        try SharedPlanAutomergeDocument(data: await document.save(), replicaID: UUID())
    }

    func merge(_ other: SharedPlanAutomergeDocument) async throws {
        try await document.merge(await other.save())
    }

    func addCircle(
        _ key: SharedPlanCircleKey = BoardPlan.circle,
        by actor: String,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws {
        _ = try await (target ?? document).addCircle(
            key, operationID: UUID(), actorUserID: actor, authoredAt: now()
        )
    }

    @discardableResult
    func want(
        _ name: String,
        price: Int? = nil,
        qty: Int = 1,
        by requester: String,
        at key: SharedPlanCircleKey = BoardPlan.circle,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws -> UUID {
        let id = UUID()
        _ = try await (target ?? document).createNeed(
            SharedPlanPurchaseNeed(
                id: id,
                requesterUserID: requester,
                itemName: name,
                unitPrice: price,
                wantedQuantity: qty
            ),
            for: key,
            operationID: UUID(),
            actorUserID: requester,
            authoredAt: now()
        )
        return id
    }

    func removeWant(
        _ need: UUID,
        by actor: String,
        at key: SharedPlanCircleKey = BoardPlan.circle,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws {
        _ = try await (target ?? document).deleteNeed(
            need, for: key, operationID: UUID(), actorUserID: actor, authoredAt: now()
        )
    }

    func claim(
        _ need: UUID,
        buyer: String,
        _ quantity: Int,
        by actor: String,
        at key: SharedPlanCircleKey = BoardPlan.circle,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws {
        _ = try await (target ?? document).setBuyerAllocation(
            quantity,
            buyerUserID: buyer,
            needID: need,
            circle: key,
            operationID: UUID(),
            actorUserID: actor,
            authoredAt: now()
        )
    }

    func bought(
        _ need: UUID,
        _ quantity: Int,
        by actor: String,
        at key: SharedPlanCircleKey = BoardPlan.circle,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws {
        _ = try await (target ?? document).setFulfilledQuantity(
            quantity,
            needID: need,
            circle: key,
            operationID: UUID(),
            actorUserID: actor,
            authoredAt: now()
        )
    }

    func mark(
        _ field: String,
        _ value: SharedPlanJSONValue,
        by actor: String,
        at key: SharedPlanCircleKey = BoardPlan.circle,
        in target: SharedPlanAutomergeDocument? = nil
    ) async throws {
        _ = try await (target ?? document).setCommunication(
            value,
            key: field,
            circle: key,
            operationID: UUID(),
            actorUserID: actor,
            authoredAt: now()
        )
    }

    func apply(
        _ mutations: [SharedPlanDurableMutation],
        by actor: String
    ) async throws {
        for mutation in mutations {
            _ = try await document.applyRebasedMutation(
                mutation, operationID: UUID(), actorUserID: actor, authoredAt: now()
            )
        }
    }

    func source() async throws -> SharedPlanBoardSource {
        try await document.boardSource()
    }

    func board(
        me: String,
        places: [Int: SharedPlanBoardPlace] = [:]
    ) async throws -> SharedPlanBoard {
        SharedPlanBoard.make(
            source: try await source(),
            members: Self.members,
            me: me,
            places: places
        )
    }

    func onlyItem(me: String) async throws -> SharedPlanBoard.Item {
        let board = try await board(me: me)
        guard board.circles.count == 1, board.circles[0].items.count == 1 else {
            throw BoardPlanError.notOneItem
        }
        return board.circles[0].items[0]
    }
}
