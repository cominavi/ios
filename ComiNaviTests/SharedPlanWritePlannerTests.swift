@testable import ComiNavi
import XCTest

/// The writes of design §3.4, checked operation by operation and then
/// applied to a real document to check what the board shows afterwards.
final class SharedPlanWritePlannerTests: XCTestCase {
    private typealias Planner = SharedPlanWritePlanner
    private let circle = BoardPlan.circle

    // MARK: I'll Buy and Put on a List

    func testIllBuyClaimsEveryWantThatNeedsABuyerOldestFirst() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 2, by: "aoi")
        let yuki = try await plan.want("新刊", by: "yuki")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")

        var board = try await plan.board(me: "mika")
        let writes = try Planner.claim(
            board.circles[0].items[0], for: "mika", in: board.circles[0], board: board
        )
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "mika", needID: aoi, circle: circle),
            .setBuyerAllocation(1, buyerUserID: "mika", needID: yuki, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertEqual(
            board.circles[0].items[0].status,
            .buying(buyerUserIDs: ["ren", "mika"], bought: 0, wanted: 3)
        )

        XCTAssertThrowsError(try Planner.claim(
            board.circles[0].items[0], for: "kai", in: board.circles[0], board: board
        )) { error in
            XCTAssertEqual(error as? SharedPlanWritePlanError, .notAnActiveMember("kai"))
        }
    }

    // MARK: Bought

    func testBoughtFillsYourClaimsThenUnclaimedWantsAndLeavesOthersAlone() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        let yuki = try await plan.want("新刊", by: "yuki")
        let hina = try await plan.want("新刊", by: "hina")
        try await plan.claim(aoi, buyer: "mika", 1, by: "mika")
        try await plan.claim(hina, buyer: "ren", 1, by: "ren")

        var board = try await plan.board(me: "mika")
        var item = board.circles[0].items[0]
        let capacity = Planner.boughtCapacity(item, me: "mika")
        XCTAssertEqual(capacity.withoutAsking, 2)
        XCTAssertEqual(capacity.otherBuyerUserIDs, ["ren"])
        XCTAssertFalse(capacity.needsTakeoverConfirmation)

        // Three asked for, but Ren's copy needs the confirmation: two are recorded.
        let writes = try Planner.markBought(
            item, quantity: 3, takingOver: false, in: board.circles[0], board: board, me: "mika"
        )
        XCTAssertEqual(writes.mutations, [
            .setFulfilledQuantity(1, needID: aoi, circle: circle),
            .setBuyerAllocation(1, buyerUserID: "mika", needID: yuki, circle: circle),
            .setFulfilledQuantity(1, needID: yuki, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        item = board.circles[0].items[0]
        XCTAssertEqual(item.bought, 2)
        XCTAssertEqual(item.wants.first { $0.needID == hina }?.buyer("ren")?.unbought, 1)
        XCTAssertEqual(item.wants.first { $0.needID == yuki }?.buyer("mika")?.boughtPart, 1)
    }

    func testBoughtByMeTakesOverSomeoneElsesClaimOnlyAfterConfirming() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")

        var board = try await plan.board(me: "mika")
        let item = board.circles[0].items[0]
        XCTAssertTrue(Planner.boughtCapacity(item, me: "mika").needsTakeoverConfirmation)
        XCTAssertTrue(try Planner.markBought(
            item, quantity: 1, takingOver: false, in: board.circles[0], board: board, me: "mika"
        ).isEmpty)

        let writes = try Planner.markBought(
            item, quantity: 1, takingOver: true, in: board.circles[0], board: board, me: "mika"
        )
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "mika", needID: aoi, circle: circle),
            .setBuyerAllocation(0, buyerUserID: "ren", needID: aoi, circle: circle),
            .setFulfilledQuantity(1, needID: aoi, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertEqual(board.circles[0].items[0].status, .bought(byUserIDs: ["mika"]))
    }

    func testTheTickAsksOnceWithTheCountWhenSomeoneElseIsBuyingSeveral() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "hina", 2, by: "hina")

        var board = try await plan.board(me: "mika")
        let item = board.circles[0].items[0]
        // One alert carries the confirmation and the count.
        XCTAssertEqual(
            Planner.tickQuestion(item, me: "mika"),
            .ask(.takingOver(from: ["hina"]), upTo: 2, takingOver: true)
        )

        let writes = try Planner.markBought(
            item, quantity: 2, takingOver: true, in: board.circles[0], board: board, me: "mika"
        )
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertEqual(board.circles[0].items[0].status, .bought(byUserIDs: ["mika"]))
        XCTAssertTrue(SharedPlanBoardRows.isTicked(board.circles[0].items[0], me: "mika"))
    }

    func testTheTickRecordsOneCopyAtOnceAndAsksHowManyForMore() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        var item = try await plan.board(me: "mika").circles[0].items[0]
        XCTAssertEqual(Planner.tickQuestion(item, me: "mika"), .record)

        let yuki = try await plan.want("新刊", qty: 2, by: "yuki")
        item = try await plan.board(me: "mika").circles[0].items[0]
        XCTAssertEqual(Planner.tickQuestion(item, me: "mika"), .ask(.count, upTo: 3, takingOver: false))

        // Once every copy is bought there is nothing to record.
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.bought(aoi, 1, by: "ren")
        try await plan.bought(yuki, 2, by: "ren")
        item = try await plan.board(me: "mika").circles[0].items[0]
        XCTAssertEqual(Planner.tickQuestion(item, me: "mika"), .nothing)
    }

    func testTheCountButtonsListEveryCountUpToFourAndAskForAnyOtherNumberAbove() {
        XCTAssertEqual(Planner.countChoices(upTo: 2).counts, [2, 1])
        XCTAssertEqual(Planner.countChoices(upTo: 4).counts, [4, 3, 2, 1])
        XCTAssertFalse(Planner.countChoices(upTo: 4).asksForNumber)
        XCTAssertEqual(Planner.countChoices(upTo: 12).counts, [12, 1])
        XCTAssertTrue(Planner.countChoices(upTo: 12).asksForNumber)
    }

    func testNotBoughtTakesBackOnlyThatBuyersCopies() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 2, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.claim(aoi, buyer: "hina", 1, by: "hina")
        try await plan.bought(aoi, 1, by: "ren")
        try await plan.bought(aoi, 2, by: "hina")

        let board = try await plan.board(me: "mika")
        let writes = try Planner.notBought(
            board.circles[0].items[0], boughtBy: "ren", in: board.circles[0]
        )
        XCTAssertEqual(writes.mutations, [.setFulfilledQuantity(1, needID: aoi, circle: circle)])
    }

    // MARK: Buying

    private func edit(
        _ buyer: String, _ edit: Planner.BuyerEdit, on board: SharedPlanBoard
    ) throws -> SharedPlanWritePlan {
        try Planner.editBuyer(buyer, edit, of: board.circles[0].items[0], in: board.circles[0], board: board)
    }

    func testEditorMovesAnotherBuyersShareAndUndoesExactlyWhatChanged() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Book", qty: 4, by: "aoi")
        try await plan.claim(id, buyer: "ren", 2, by: "ren")
        try await plan.claim(id, buyer: "hina", 1, by: "hina")
        try await plan.claim(id, buyer: "mika", 1, by: "mika")

        var board = try await plan.board(me: "sora")
        let writes = try edit("ren", .move(to: "hina"), on: board)
        XCTAssertEqual(writes.undoRecord().entries, [
            .allocation(needID: id, buyerUserID: "ren", previous: 2, written: 0),
            .allocation(needID: id, buyerUserID: "hina", previous: 1, written: 3),
        ])
        XCTAssertEqual(writes.undoRecord(committed: 1).entries, [
            .allocation(needID: id, buyerUserID: "ren", previous: 2, written: 0),
        ])
        try await plan.apply(writes.mutations, by: "sora")
        board = try await plan.board(me: "sora")
        XCTAssertEqual(board.circles[0].items[0].buyerQuantities, ["hina": 3, "mika": 1])
        let undo = Planner.undo(writes.undoRecord(), board: board)
        XCTAssertFalse(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "sora")
        let restored = try await plan.onlyItem(me: "sora")
        XCTAssertEqual(restored.buyerQuantities, ["ren": 2, "hina": 1, "mika": 1])
    }

    func testMoveKeepsTheRequesterEvenWithAnOlderUnclaimedWant() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Book", by: "aoi")
        let second = try await plan.want("Book", by: "yuki")
        try await plan.claim(second, buyer: "ren", 1, by: "ren")
        let board = try await plan.board(me: "sora")
        let writes = try edit("ren", .move(to: "hina"), on: board)
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(0, buyerUserID: "ren", needID: second, circle: circle),
            .setBuyerAllocation(1, buyerUserID: "hina", needID: second, circle: circle),
        ])
    }

    func testMovingOverlappingClaimsRespectsThePerWantRegisterLimit() async throws {
        let plan = try await BoardPlan()
        let limit = Planner.maximumQuantity
        let first = try await plan.want("Book", qty: limit, by: "aoi")
        let second = try await plan.want("Book", qty: 1, by: "yuki")
        try await plan.claim(first, buyer: "ren", 1, by: "ren")
        try await plan.claim(first, buyer: "hina", limit, by: "hina")
        try await plan.claim(second, buyer: "mika", 1, by: "mika")
        let board = try await plan.board(me: "sora")
        let writes = try edit("ren", .move(to: "hina"), on: board)
        try await plan.apply(writes.mutations, by: "sora")
        let item = try await plan.onlyItem(me: "sora")
        XCTAssertEqual(item.buyerQuantities, ["hina": limit + 1, "mika": 1])
        XCTAssertTrue(item.hasOpenDecision)
    }

    func testUnassigningAnotherBuyerClearsOverClaimEvenWhenSoldOut() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Book", by: "aoi")
        try await plan.claim(id, buyer: "ren", 1, by: "ren")
        try await plan.claim(id, buyer: "hina", 1, by: "hina")
        let item = try await plan.onlyItem(me: "mika")
        try await plan.mark(item.soldOutKey, .boolean(true), by: "aoi")
        var board = try await plan.board(me: "mika")
        XCTAssertTrue(board.circles[0].items[0].wants[0].isOverClaimed)
        let writes = try edit("ren", .set(0), on: board)
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(0, buyerUserID: "ren", needID: id, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertTrue(board.decisions.isEmpty)
        XCTAssertNotNil(board.circles[0].items[0].soldOut)
        let replace = try edit("sora", .set(1), on: board)
        try await plan.apply(replace.mutations, by: "mika")
        let updated = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(updated.buyerQuantities, ["sora": 1])
        XCTAssertNotNil(updated.soldOut)
    }

    func testTwoIncrementsSplitThreeCopiesOnOneOrThreeWants() async throws {
        for requesters in [["aoi"], ["aoi", "yuki", "sora"]] {
            let plan = try await BoardPlan()
            for requester in requesters {
                let quantity = 3 / requesters.count
                let id = try await plan.want("Book", qty: quantity, by: requester)
                try await plan.claim(id, buyer: "ren", quantity, by: "ren")
            }
            for buyer in ["hina", "mika"] {
                let board = try await plan.board(me: "yuki")
                let writes = try edit(buyer, .adjust(by: 1), on: board)
                XCTAssertEqual(writes, try edit(buyer, .set(1), on: board))
                try await plan.apply(writes.mutations, by: "yuki")
            }
            let board = try await plan.board(me: "yuki")
            let item = board.circles[0].items[0]
            if requesters.count == 1 {
                XCTAssertEqual(
                    SharedPlanText.wantLine(item.wants[0], in: board),
                    SharedPlanText.status(item.status, in: board)
                )
            }
            XCTAssertEqual(item.buyerQuantities, ["ren": 1, "hina": 1, "mika": 1])
            XCTAssertTrue(item.wants.allSatisfy { $0.claimed == $0.wanted })
            XCTAssertFalse(item.hasOpenDecision)
        }
    }

    func testAddingABuyerCoversOutstandingCopiesBeforeUnattributedPurchases() async throws {
        let plan = try await BoardPlan()
        let done = try await plan.want("Book", by: "aoi")
        try await plan.bought(done, 1, by: "aoi")
        let partial = try await plan.want("Book", qty: 2, by: "yuki")
        try await plan.bought(partial, 1, by: "yuki")
        let open = try await plan.want("Book", by: "sora")

        let board = try await plan.board(me: "mika")
        let writes = try edit("hina", .adjust(by: 1), on: board)
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "hina", needID: open, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        let item = try await plan.onlyItem(me: "hina")
        XCTAssertTrue(item.lenses.contains(.toBuy))
        XCTAssertEqual(item.wants.last?.buyer("hina")?.unbought, 1)
        XCTAssertEqual(item.bought, 2)
    }

    func testBuyerEditsKeepBoughtCopiesOnTheirWantUntilExplicitlyCleared() async throws {
        let plan = try await BoardPlan()
        let first = try await plan.want("Book", qty: 2, by: "aoi")
        let last = try await plan.want("Book", by: "yuki")
        try await plan.claim(first, buyer: "ren", 2, by: "ren")
        try await plan.claim(last, buyer: "ren", 1, by: "ren")
        try await plan.bought(last, 1, by: "ren")
        var board = try await plan.board(me: "mika")
        let split = try edit("hina", .set(2), on: board)
        XCTAssertEqual(split.mutations, [
            .setBuyerAllocation(0, buyerUserID: "ren", needID: first, circle: circle),
            .setBuyerAllocation(2, buyerUserID: "hina", needID: first, circle: circle),
        ])
        try await plan.apply(split.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertEqual(board.circles[0].items[0].wants.last?.buyer("ren")?.boughtPart, 1)
        let clear = try edit("ren", .set(0), on: board)
        XCTAssertEqual(clear.mutations, [
            .setBuyerAllocation(0, buyerUserID: "ren", needID: last, circle: circle),
        ])
        try await plan.apply(clear.mutations, by: "mika")
        let item = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(item.bought, 1)
        XCTAssertEqual(item.buyerQuantities, ["hina": 2])
    }

    func testBalancedItemTotalsRepackAnOverClaimAcrossWants() async throws {
        let plan = try await BoardPlan()
        let first = try await plan.want("Book", by: "aoi")
        let second = try await plan.want("Book", by: "yuki")
        try await plan.claim(first, buyer: "ren", 1, by: "ren")
        try await plan.claim(first, buyer: "hina", 1, by: "hina")
        try await plan.claim(second, buyer: "mika", 1, by: "mika")
        let board = try await plan.board(me: "sora")
        try await plan.apply(edit("mika", .set(0), on: board).mutations, by: "sora")
        let after = try await plan.board(me: "sora")
        XCTAssertTrue(after.decisions.isEmpty)
        XCTAssertEqual(after.circles[0].items[0].wants.map { $0.buyers.map(\.userID) }, [["ren"], ["hina"]])
    }

    func testBuyerEditCannotResolveConcurrentRegisterOrNameDepartedMember() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Book", qty: 3, by: "aoi")
        let other = try await plan.fork()
        try await plan.claim(id, buyer: "ren", 1, by: "aoi")
        try await plan.claim(id, buyer: "ren", 2, by: "sora", in: other)
        try await plan.merge(other)
        let board = try await plan.board(me: "mika")
        XCTAssertThrowsError(try edit("ren", .set(0), on: board)) {
            XCTAssertEqual($0 as? SharedPlanWritePlanError, .disputedAllocation)
        }
        XCTAssertThrowsError(try edit("kai", .set(1), on: board))
        XCTAssertThrowsError(try edit("ren", .move(to: "kai"), on: board))
        XCTAssertThrowsError(try edit("hina", .set(4), on: board))
        XCTAssertTrue(try edit("hina", .set(0), on: board).isEmpty)
        let writes = try edit("hina", .set(1), on: board)
        try await plan.apply(writes.mutations, by: "mika")
        let after = try await plan.board(me: "mika")
        XCTAssertEqual(after.decisions.map(\.kind), [.allocation(buyerUserID: "ren")])
        let undo = Planner.undo(writes.undoRecord(), board: after)
        XCTAssertEqual(undo.mutations, [.setBuyerAllocation(0, buyerUserID: "hina", needID: id, circle: circle)])
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.board(me: "mika")
        XCTAssertEqual(restored.decisions, board.decisions)
    }

    // MARK: Release at a circle, quantity

    func testCantGetHereKeepsWhatYouAlreadyBought() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("アクスタ", qty: 3, by: "aoi")
        try await plan.claim(aoi, buyer: "mika", 3, by: "mika")
        try await plan.bought(aoi, 1, by: "mika")

        var board = try await plan.board(me: "mika")
        let writes = try Planner.cantGetHere(board.circles[0], me: "mika")
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "mika", needID: aoi, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertEqual(board.circles[0].items[0].status, .needsBuyer(.forRequesters(["aoi"])))
        XCTAssertFalse(board.circles[0].items[0].lenses.contains(.toBuy))
    }

    func testAssigningRemainingCopiesLeavesTheOtherBuyerWhatTheyBought() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 3, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 3, by: "ren")
        try await plan.bought(aoi, 1, by: "ren")

        let board = try await plan.board(me: "mika")
        let writes = try edit("mika", .set(2), on: board)
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "ren", needID: aoi, circle: circle),
            .setBuyerAllocation(2, buyerUserID: "mika", needID: aoi, circle: circle),
        ])
    }

    func testLoweringYourQuantityLowersTheNewestClaimFirst() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 3, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.claim(aoi, buyer: "hina", 2, by: "hina")
        try await plan.bought(aoi, 1, by: "hina")

        let board = try await plan.board(me: "aoi")
        let want = board.circles[0].items[0].wants[0]
        let writes = try Planner.changeQuantity(of: want, to: 1, in: board.circles[0])
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(1, buyerUserID: "hina", needID: aoi, circle: circle),
            .setBuyerAllocation(0, buyerUserID: "ren", needID: aoi, circle: circle),
            .setWantedQuantity(1, needID: aoi, circle: circle),
        ])
    }

    func testLoweringAnotherMembersWantClampsPurchasesAndClaimsWithUndo() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Set", qty: 4, by: "aoi")
        try await plan.claim(id, buyer: "ren", 1, by: "ren")
        try await plan.claim(id, buyer: "hina", 3, by: "hina")
        try await plan.bought(id, 1, by: "ren")
        try await plan.bought(id, 3, by: "hina")
        let before = try await plan.board(me: "mika").circles[0]
        let writes = try Planner.changeQuantity(of: before.items[0].wants[0], to: 1, in: before)
        try await plan.apply(writes.mutations, by: "mika")
        let board = try await plan.board(me: "mika")
        let changed = board.circles[0].items[0]
        XCTAssertEqual(changed.wanted, 1)
        XCTAssertEqual(changed.bought, 1)
        XCTAssertEqual(changed.buyerQuantities, ["ren": 1])
        let undo = Planner.undo(writes.undoRecord(), board: board)
        XCTAssertFalse(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(restored.wanted, 4)
        XCTAssertEqual(restored.bought, 3)
        XCTAssertEqual(restored.buyerQuantities, ["ren": 1, "hina": 3])
    }

    func testTeammateCanAddForAnotherMemberAndCorrectBoughtWithinWanted() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Set", price: 500, by: "ren")
        let board = try await plan.board(me: "mika")
        let group = board.circles[0]
        XCTAssertThrowsError(try Planner.addWant(for: "outside", item: group.items[0], in: group, board: board))
        let writes = try Planner.addWant(for: "aoi", item: group.items[0], in: group, board: board)
        try await plan.apply(writes.mutations, by: "mika")
        let shared = try await plan.onlyItem(me: "mika")
        let want = try XCTUnwrap(shared.wants.first { $0.requesterUserID == "aoi" })
        XCTAssertEqual(want.unitPrice, 500)
        XCTAssertThrowsError(try Planner.correctBoughtCount(of: want, to: 2, in: group))
        let bought = try Planner.correctBoughtCount(of: want, to: 1, in: group)
        try await plan.apply(bought.mutations, by: "mika")
        let updated = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(updated.bought, 1)
        let reset = try Planner.correctBoughtCount(of: updated.wants[1], to: 0, in: group)
        try await plan.apply(reset.mutations, by: "mika")
        let result = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(result.bought, 0)
    }

    func testUndoAddForSomeoneKeepsTheirLaterQuantityChange() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Set", by: "ren")
        let board = try await plan.board(me: "mika")
        let group = board.circles[0]
        let id = UUID()
        let add = try Planner.addWant(for: "aoi", item: group.items[0], in: group, board: board, needID: id)
        try await plan.apply(add.mutations, by: "mika")
        try await plan.apply([.setWantedQuantity(2, needID: id, circle: circle)], by: "aoi")
        let undo = Planner.undo(add.undoRecord(), board: try await plan.board(me: "mika"))
        XCTAssertTrue(undo.mutations.isEmpty)
        XCTAssertTrue(undo.keptLaterChanges)
    }

    func testEditorWithoutAWantRenamesEveryWantMovesBothMarksAndUndoes() async throws {
        let plan = try await BoardPlan()
        let first = try await plan.want("Set", by: "ren")
        let second = try await plan.want("SET", price: 500, by: "hina")
        try await plan.claim(first, buyer: "aoi", 1, by: "aoi")
        try await plan.bought(first, 1, by: "aoi")
        let original = try await plan.onlyItem(me: "mika")
        try await plan.mark(original.soldOutKey, .boolean(true), by: "ren")
        try await plan.mark(original.pricePaidKey, .integer(450), by: "ren")
        let group = try await plan.board(me: "mika").circles[0]
        let writes = try Planner.editNameAndPrice(of: group.items[0], in: group, name: " Book ", price: 600)
        try await plan.apply(writes.mutations, by: "mika")
        let board = try await plan.board(me: "mika")
        let updated = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(updated.wants.map(\.needID), [first, second])
        XCTAssertEqual(updated.wants.map(\.itemName), ["Book", "Book"])
        XCTAssertEqual(updated.wants.map(\.unitPrice), [600, 600])
        XCTAssertEqual(updated.bought, 1)
        XCTAssertEqual(updated.buyerQuantities, ["aoi": 1])
        XCTAssertNotNil(updated.soldOut)
        XCTAssertEqual(updated.pricePaid?.yen, 450)
        XCTAssertEqual(board.circles[0].communication[original.soldOutKey], .null)
        XCTAssertEqual(board.circles[0].communication[original.pricePaidKey], .null)
        try await plan.apply(Planner.undo(writes.undoRecord(), board: board).mutations, by: "mika")
        let restored = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(restored.wants, original.wants)
        XCTAssertNotNil(restored.soldOut)
        XCTAssertEqual(restored.pricePaid?.yen, 450)
    }

    func testRemovingBoughtWantsIndividuallyOrTogetherRetainsPurchasesForUndo() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Set", by: "ren")
        try await plan.want("Set", by: "hina")
        try await plan.claim(id, buyer: "aoi", 1, by: "aoi")
        try await plan.bought(id, 1, by: "aoi")
        let group = try await plan.board(me: "mika").circles[0]
        let item = group.items[0]
        for removal in [
            try Planner.removeWant(item.wants[0], item: item, in: group),
            try Planner.removeForEveryone(item, in: group),
        ] {
            try await plan.apply(removal.mutations, by: "mika")
            let board = try await plan.board(me: "mika")
            XCTAssertEqual(board.circles[0].items.flatMap(\.wants).count, 2 - removal.mutations.count)
            let undo = Planner.undo(removal.undoRecord(), board: board)
            try await plan.apply(undo.mutations, by: "mika")
            let restored = try await plan.onlyItem(me: "mika")
            XCTAssertEqual(restored.wants, item.wants)
        }
    }

    func testUndoRestoresAFormerMembersPurchasedWantWithoutRenamingIt() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Set", price: 500, by: "kai")
        try await plan.claim(id, buyer: "aoi", 1, by: "aoi")
        try await plan.bought(id, 1, by: "aoi")
        let group = try await plan.board(me: "mika").circles[0]
        let item = group.items[0]
        let removal = try Planner.removeWant(item.wants[0], item: item, in: group)
        try await plan.apply(removal.mutations, by: "mika")
        let board = try await plan.board(me: "mika")
        XCTAssertFalse(board.isActiveMember("kai"))
        let undo = Planner.undo(removal.undoRecord(), board: board)
        XCTAssertFalse(undo.keptLaterChanges)
        guard case let .createNeed(restore, _) = undo.mutations.first else {
            return XCTFail("Expected a presence-only reactivation")
        }
        XCTAssertTrue(restore.itemName.isEmpty)
        XCTAssertNil(restore.unitPrice)
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(restored.wants, item.wants)
    }

    func testCollapsingPriceGroupsKeepsTheDestinationPaidPriceAndUndoesBothMarks() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Set", price: 500, by: "ren")
        try await plan.want("Set", price: 800, by: "hina")
        let items = try await plan.board(me: "mika").circles[0].items
        let source = try XCTUnwrap(items.first { $0.listedPrice == 500 })
        let target = try XCTUnwrap(items.first { $0.listedPrice == 800 })
        try await plan.mark(source.pricePaidKey, .integer(450), by: "ren")
        try await plan.mark(target.pricePaidKey, .integer(750), by: "hina")
        let group = try await plan.board(me: "mika").circles[0]
        let writes = try Planner.editNameAndPrice(of: source, in: group, name: "Set", price: 800)
        try await plan.apply(writes.mutations, by: "mika")
        let merged = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(merged.price, 750)
        let board = try await plan.board(me: "mika")
        let undo = Planner.undo(writes.undoRecord(), board: board)
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.board(me: "mika").circles[0]
        XCTAssertEqual(restored.communication[source.pricePaidKey], .integer(450))
        XCTAssertEqual(restored.communication[target.pricePaidKey], .integer(750))
        XCTAssertEqual(restored.communication[merged.pricePaidKey], .null)
    }

    func testSheetFollowsUnpricedWantWhenRemovingItsPricedSiblingCollapsesTheSplit() async throws {
        let plan = try await BoardPlan()
        let priced = try await plan.want("Set", price: 500, by: "ren")
        let unpriced = try await plan.want("Set", by: "hina")
        try await plan.want("Set", price: 800, by: "aoi")
        let group = try await plan.board(me: "mika").circles[0]
        let item = try XCTUnwrap(group.items.first { $0.listedPrice == 500 })
        XCTAssertEqual(item.wants.map(\.needID), [priced, unpriced])
        var selection = SharedPlanItemSelection(hash: item.hash)
        selection.follow(item)
        let removal = try Planner.removeWant(item.wants[0], item: item, in: group)
        try await plan.apply(removal.mutations, by: "mika")
        let updated = try await plan.board(me: "mika").circles[0]
        let selected = try XCTUnwrap(selection.item(in: updated))
        XCTAssertNotEqual(selected.hash, item.hash)
        XCTAssertTrue(selected.wants.contains { $0.needID == unpriced })
    }

    func testSheetFollowsOriginalWantAfterMergingIntoAnOlderItemAndUndoing() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Book", by: "ren")
        let id = try await plan.want("Set", by: "hina")
        let group = try await plan.board(me: "mika").circles[0]
        let original = try XCTUnwrap(group.items.first { $0.name == "Set" })
        var selection = SharedPlanItemSelection(hash: original.hash)
        selection.follow(original)
        let writes = try Planner.editNameAndPrice(of: original, in: group, name: "Book", price: nil)
        try await plan.apply(writes.mutations, by: "mika")
        let board = try await plan.board(me: "mika")
        let merged = try XCTUnwrap(selection.item(in: board.circles[0]))
        XCTAssertEqual(merged.wants.map(\.requesterUserID), ["ren", "hina"])
        selection.follow(merged)
        let undo = Planner.undo(writes.undoRecord(), board: board)
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.board(me: "mika").circles[0]
        XCTAssertEqual(selection.item(in: restored)?.wants.map(\.needID), [id])
    }

    // MARK: Decisions

    func testCountBothRecordsBaseAndBothChangesAndClosesTheQuestion() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊セット", qty: 4, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 2, by: "ren")
        try await plan.claim(aoi, buyer: "sora", 2, by: "sora")
        try await plan.bought(aoi, 1, by: "ren")
        let other = try await plan.fork()
        try await plan.bought(aoi, 2, by: "ren")
        try await plan.bought(aoi, 3, by: "sora", in: other)
        try await plan.merge(other)

        var board = try await plan.board(me: "mika")
        // Base 1; Ren +1, Sora +2.
        XCTAssertEqual(board.decisions.map(\.kind), [.boughtCount(base: 1, countBoth: 4)])
        let writes = try Planner.settleBoughtCount(
            of: board.circles[0].items[0].wants[0], to: 4, in: board.circles[0]
        )
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertTrue(board.decisions.isEmpty)
        XCTAssertEqual(board.circles[0].items[0].bought, 4)
    }

    /// Count Both answers a disagreement: two purchases written at once.
    /// One device cannot write two values at once again, so an Undo could
    /// only keep one of them and drop the other's purchase. The answer has
    /// no Undo; it stays what the person chose.
    func testUndoingCountBothNeverDropsOnePurchase() async throws {
        let plan = try await BoardPlan()
        let yuki = try await plan.want("新刊", qty: 2, by: "yuki")
        let other = try await plan.fork()
        try await plan.bought(yuki, 1, by: "aoi")
        try await plan.bought(yuki, 1, by: "sora", in: other)
        try await plan.merge(other)

        var board = try await plan.board(me: "mika")
        XCTAssertEqual(board.decisions.map(\.kind), [.boughtCount(base: 0, countBoth: 2)])
        let writes = try Planner.settleBoughtCount(
            of: board.circles[0].items[0].wants[0], to: 2, in: board.circles[0]
        )
        try await plan.apply(writes.mutations, by: "mika")

        let record = writes.undoRecord()
        XCTAssertEqual(record.entries, [], "an answer to a disagreement offers no Undo")
        board = try await plan.board(me: "mika")
        try await plan.apply(Planner.undo(record, board: board).mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertFalse(
            board.decisions.isEmpty && board.circles[0].items[0].bought == 1,
            "Undo must not settle the question as one side's count"
        )
        XCTAssertEqual(board.circles[0].items[0].bought, 2)
    }

    /// "Both" raises the wanter's quantity; its Undo lowers it again and
    /// the over-claim comes back with both buyers, as it was.
    func testUndoingBothBringsTheOverClaimBack() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("色紙", by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.claim(aoi, buyer: "sora", 1, by: "sora")

        var board = try await plan.board(me: "aoi")
        let before = board.decisions.map(\.kind)
        XCTAssertEqual(before.count, 1)
        let writes = try Planner.changeQuantity(
            of: board.circles[0].items[0].wants[0], to: 2, in: board.circles[0]
        )
        try await plan.apply(writes.mutations, by: "aoi")
        board = try await plan.board(me: "aoi")
        XCTAssertTrue(board.decisions.isEmpty)

        try await plan.apply(Planner.undo(writes.undoRecord(), board: board).mutations, by: "aoi")
        board = try await plan.board(me: "aoi")
        XCTAssertEqual(board.decisions.map(\.kind), before)
        XCTAssertEqual(board.circles[0].items[0].wants[0].buyers.map(\.userID), ["ren", "sora"])
    }

    func testChoosingOneBuyerOfAnOverClaimedWant() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新作カードゲーム", by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.claim(aoi, buyer: "sora", 1, by: "sora")
        var board = try await plan.board(me: "mika")
        let writes = try Planner.keepBuyer(
            "ren", of: board.circles[0].items[0].wants[0], in: board.circles[0]
        )
        XCTAssertEqual(writes.mutations, [
            .setBuyerAllocation(0, buyerUserID: "sora", needID: aoi, circle: circle),
        ])
        try await plan.apply(writes.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        XCTAssertTrue(board.decisions.isEmpty)
        XCTAssertEqual(
            board.circles[0].items[0].status,
            .buying(buyerUserIDs: ["ren"], bought: 0, wanted: 1)
        )
    }

    // MARK: Undo


    func testUndoDoesNotResolveConcurrentPurchasesEvenWhenCountsMatch() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("Book", qty: 2, by: "aoi")
        let peer = try await plan.fork()
        let board = try await plan.board(me: "mika")
        let tick = try Planner.markBought(
            board.circles[0].items[0], quantity: 1, takingOver: false,
            in: board.circles[0], board: board, me: "mika"
        )
        try await plan.apply(tick.mutations, by: "mika")
        try await plan.claim(id, buyer: "ren", 1, by: "ren", in: peer)
        try await plan.bought(id, 1, by: "ren", in: peer)
        try await plan.merge(peer)

        let merged = try await plan.board(me: "mika")
        XCTAssertEqual(merged.decisions.map(\.kind), [.boughtCount(base: 0, countBoth: 2)])
        let undo = Planner.undo(tick.undoRecord(), board: merged)
        XCTAssertTrue(undo.keptLaterChanges)
        XCTAssertEqual(undo.mutations, [])
    }

    func testUndoWholeItemRemovalRestoresOnlyTheRetainedWantForADepartedMember() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Book", by: "kai")
        let board = try await plan.board(me: "mika")
        let removal = try Planner.removeForEveryone(board.circles[0].items[0], in: board.circles[0])
        try await plan.apply(removal.mutations, by: "mika")
        let undo = Planner.undo(removal.undoRecord(), board: try await plan.board(me: "mika"))
        XCTAssertFalse(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "mika")
        let restored = try await plan.onlyItem(me: "mika")
        XCTAssertEqual(restored.wants, board.circles[0].items[0].wants)
        XCTAssertThrowsError(try Planner.addWant(
            for: "kai", item: restored, in: board.circles[0], board: board
        )) {
            XCTAssertEqual($0 as? SharedPlanWritePlanError, .notAnActiveMember("kai"))
        }
    }

    func testCompetingCircleRootsRequireResolutionBeforeRemoval() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let peer = try await plan.fork()
        try await plan.addCircle(by: "mika")
        try await plan.addCircle(by: "ren", in: peer)
        try await plan.merge(peer)
        let before = await plan.document.heads()
        do {
            _ = try await plan.document.removeCircle(
                circle, operationID: UUID(), actorUserID: "mika", authoredAt: Date()
            )
            XCTFail("Remove would target just one root")
        } catch {
            XCTAssertEqual(error as? SharedPlanError, .revisionConflict)
        }
        let after = await plan.document.heads()
        XCTAssertEqual(before, after)
    }

    func testCompetingNeedRootsRequireResolutionBeforeReactivation() async throws {
        let plan = try await BoardPlan()
        let peer = try await plan.fork()
        let need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: "mika", itemName: "Book", unitPrice: nil, wantedQuantity: 1
        )
        for document in [plan.document, peer] {
            _ = try await document.createNeed(
                need, for: circle, operationID: UUID(), actorUserID: "mika", authoredAt: Date()
            )
        }
        try await plan.merge(peer)
        do {
            _ = try await plan.document.createNeed(
                need, for: circle, operationID: UUID(), actorUserID: "mika", authoredAt: Date()
            )
            XCTFail("Reactivation needs a unique root")
        } catch {
            XCTAssertEqual(error as? SharedPlanError, .revisionConflict)
        }
    }

    func testUndoKeepsAPurchaseRecordedInBetween() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", qty: 2, by: "aoi")
        var board = try await plan.board(me: "mika")
        let tick = try Planner.markBought(
            board.circles[0].items[0], quantity: 1, takingOver: false,
            in: board.circles[0], board: board, me: "mika"
        )
        try await plan.apply(tick.mutations, by: "mika")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        try await plan.bought(aoi, 2, by: "ren")

        board = try await plan.board(me: "mika")
        let undo = Planner.undo(tick.undoRecord(), board: board)
        XCTAssertEqual(undo.mutations, [
            .setFulfilledQuantity(1, needID: aoi, circle: circle),
            .setBuyerAllocation(0, buyerUserID: "mika", needID: aoi, circle: circle),
        ])
        XCTAssertTrue(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "mika")
        board = try await plan.board(me: "mika")
        let want = board.circles[0].items[0].wants[0]
        XCTAssertEqual(want.bought, 1)
        XCTAssertEqual(want.buyers.map(\.userID), ["ren"])
        XCTAssertEqual(want.buyer("ren")?.boughtPart, 1)
    }

    func testUndoLeavesARegisterSomeoneChangedSince() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        var board = try await plan.board(me: "mika")
        let claim = try Planner.claim(
            board.circles[0].items[0], for: "mika", in: board.circles[0], board: board
        )
        try await plan.apply(claim.mutations, by: "mika")
        try await plan.claim(aoi, buyer: "mika", 2, by: "aoi")

        board = try await plan.board(me: "mika")
        let undo = Planner.undo(claim.undoRecord(), board: board)
        XCTAssertEqual(undo.mutations, [])
        XCTAssertTrue(undo.keptLaterChanges)
    }

    func testUndoRemovalBringsTheWantBackWithItsBuyer() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        var board = try await plan.board(me: "aoi")
        let item = board.circles[0].items[0]
        let removal = try Planner.removeWant(item.wants[0], item: item, in: board.circles[0])
        try await plan.apply(removal.mutations, by: "aoi")
        board = try await plan.board(me: "aoi")
        XCTAssertTrue(board.circles[0].items.isEmpty)

        let undo = Planner.undo(removal.undoRecord(), board: board)
        XCTAssertFalse(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "aoi")
        board = try await plan.board(me: "aoi")
        XCTAssertEqual(board.circles[0].items.first?.name, "新刊")
        XCTAssertEqual(
            board.circles[0].items.first?.status,
            .buying(buyerUserIDs: ["ren"], bought: 0, wanted: 1)
        )
    }

    func testRebaseOfUndoRemovalRetainsDescendantsOmittedFromCreatePayload() async throws {
        let plan = try await BoardPlan()
        let id = try await plan.want("新刊", by: "aoi")
        try await plan.claim(id, buyer: "ren", 1, by: "ren")
        let board = try await plan.board(me: "aoi")
        let item = board.circles[0].items[0]
        let removal = try Planner.removeWant(item.wants[0], item: item, in: board.circles[0])
        try await plan.apply(removal.mutations, by: "aoi")
        let rebuilt = try await plan.fork()
        let undo = Planner.undo(removal.undoRecord(), board: try await plan.board(me: "aoi"))
        try await plan.apply(undo.mutations, by: "aoi")
        let records = try await plan.document.operationRecords()
        let pending = await plan.document.semanticOperationIDs().subtracting(rebuilt.semanticOperationIDs())
        let record = try XCTUnwrap(records.first { pending.contains($0.id) })
        let replayed = try await rebuilt.applyRebasedMutation(
            record.durableMutation(comiketNo: circle.comiketNo),
            operationID: record.id, actorUserID: record.actorUserID, authoredAt: Date()
        )
        XCTAssertTrue(replayed)
        let source = try await rebuilt.boardSource()
        XCTAssertEqual(source.circles.first?.wants.first?.need.buyerAllocations, ["ren": 1])
    }

    func testPartialBatchUndoCoversOnlyCommittedOperations() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", by: "aoi")
        try await plan.want("新刊", by: "yuki")
        let board = try await plan.board(me: "mika")
        let writes = try Planner.claim(
            board.circles[0].items[0], for: "mika", in: board.circles[0], board: board
        )
        XCTAssertEqual(writes.undoRecord(committed: 1).entries, [
            .allocation(needID: aoi, buyerUserID: "mika", previous: 0, written: 1),
        ])
        XCTAssertEqual(writes.undoRecord().entries.count, 2)
    }

    // MARK: Marks and editing

    func testMarksRespectTheCircleFieldBudget() async throws {
        let plan = try await BoardPlan()
        _ = try await plan.want("新刊", by: "aoi")
        for index in 0..<60 {
            try await plan.mark("note\(index)", .boolean(true), by: "mika")
        }
        let board = try await plan.board(me: "mika")
        let item = board.circles[0].items[0]
        XCTAssertFalse(board.circles[0].canAddMark)
        XCTAssertThrowsError(try Planner.setSoldOut(item, true, in: board.circles[0])) {
            XCTAssertEqual($0 as? SharedPlanWritePlanError, .markBudgetFull)
        }
        // An existing key can still change.
        XCTAssertEqual(
            try Planner.setEverythingSoldOut(false, in: board.circles[0]).mutations,
            []
        )
    }

    func testEditingTheOnlyWantsNameMovesItsMarks() async throws {
        let plan = try await BoardPlan()
        let aoi = try await plan.want("新刊", price: 500, by: "aoi")
        try await plan.claim(aoi, buyer: "ren", 1, by: "ren")
        var board = try await plan.board(me: "aoi")
        var item = board.circles[0].items[0]
        try await plan.mark(item.soldOutKey, .boolean(true), by: "hina")
        board = try await plan.board(me: "aoi")
        item = board.circles[0].items[0]

        let writes = try Planner.editNameAndPrice(
            of: item, in: board.circles[0], name: "新刊セット", price: 800
        )
        let newHash = SharedPlanItemKey.hash(key: "新刊セット", splitPrice: nil)
        XCTAssertEqual(writes.mutations.count, 4)
        XCTAssertEqual(writes.mutations[2], .setCommunication(.boolean(true), key: "so1.\(newHash)", circle: circle))
        XCTAssertEqual(writes.mutations[3], .setCommunication(.null, key: item.soldOutKey, circle: circle))
        try await plan.apply(writes.mutations, by: "aoi")

        board = try await plan.board(me: "aoi")
        item = board.circles[0].items[0]
        XCTAssertEqual(item.name, "新刊セット")
        XCTAssertEqual(item.price, 800)
        XCTAssertNotNil(item.soldOut)
        XCTAssertEqual(item.buyerUserIDs, ["ren"])

        let undo = Planner.undo(writes.undoRecord(), board: board)
        XCTAssertFalse(undo.keptLaterChanges)
        try await plan.apply(undo.mutations, by: "aoi")
        item = try await plan.board(me: "aoi").circles[0].items[0]
        XCTAssertEqual(item.name, "新刊")
        XCTAssertEqual(item.price, 500)
        XCTAssertNotNil(item.soldOut)
    }

    // MARK: Adding circles

    func testAddingCirclesWritesOnePresenceEachThenTheFirstWant() throws {
        let a = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 104, wcID: 1))
        let b = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 104, wcID: 2))
        let c = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 104, wcID: 3))
        XCTAssertEqual(
            Planner.addCircles([a, b, a, c], inPlan: [b]),
            [.setCirclePresence(a, .active), .setCirclePresence(c, .active)]
        )
        let need = SharedPlanPurchaseNeed(
            id: UUID(), requesterUserID: "mika", itemName: "新刊", unitPrice: nil, wantedQuantity: 1
        )
        XCTAssertEqual(
            Planner.addCircles([], inPlan: [], wanting: need, at: c),
            [.setCirclePresence(c, .active), .createNeed(need, circle: c)]
        )
        XCTAssertEqual(
            Planner.addCircles([], inPlan: [c], wanting: need, at: c),
            [.createNeed(need, circle: c)],
            "a circle already in the plan gets only the want"
        )
    }

    func testVerbsWaitWhileACircleIsBeingCombined() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let other = try await plan.fork()
        try await plan.addCircle(by: "mika")
        try await plan.addCircle(by: "aoi", in: other)
        _ = try await plan.want("新刊", by: "mika")
        try await plan.merge(other)
        let board = try await plan.board(me: "mika")
        XCTAssertThrowsError(try Planner.claim(
            board.circles[0].items[0], for: "mika", in: board.circles[0], board: board
        )) {
            XCTAssertEqual($0 as? SharedPlanWritePlanError, .combining)
        }
    }
}
