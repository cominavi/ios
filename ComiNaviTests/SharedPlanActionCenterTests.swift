#if DEBUG
@testable import ComiNavi
import XCTest

/// Where a toast shows when a sheet with its own action center closes
/// (design §5.7).
@MainActor
final class SharedPlanActionCenterTests: XCTestCase {
    private func makeCenters() -> (screen: SharedPlanActionCenter, sheet: SharedPlanActionCenter) {
        let server = ScenarioSharedPlanServer(scenario: .team, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        let planID = ScenarioSeed.planA.id
        return (
            SharedPlanActionCenter(store: store, planID: planID, board: { nil }),
            SharedPlanActionCenter(store: store, planID: planID, board: { nil })
        )
    }

    func testClosingTheSheetMovesItsToastToThePresentingScreen() {
        let (screen, sheet) = makeCenters()
        sheet.explain("Shown over the sheet")
        XCTAssertEqual(sheet.undoOffer?.message, "Shown over the sheet")

        sheet.handOffToast(to: screen)
        XCTAssertNil(sheet.undoOffer)
        XCTAssertEqual(screen.undoOffer?.message, "Shown over the sheet")
    }

    /// An answer whose write finishes after the sheet closed offers its
    /// toast on the sheet's center, which is no longer on screen.
    func testAToastOfferedAfterTheSheetClosedShowsOnThePresentingScreen() {
        let (screen, sheet) = makeCenters()
        sheet.handOffToast(to: screen)

        sheet.explain("Offered late")
        XCTAssertNil(sheet.undoOffer)
        XCTAssertEqual(screen.undoOffer?.message, "Offered late")
    }

    /// The Undo toast clears the item sheet's bottom bar in every layout,
    /// including Sold Out alone and the marks-full reason line.
    func testTheItemSheetToastClearsEveryBottomBar() {
        let clearance = SharedPlanItemSheet.toastClearance
        XCTAssertEqual(clearance(false, true, nil), 58, "Sold Out alone")
        XCTAssertEqual(clearance(true, true, nil), 58)
        XCTAssertEqual(clearance(true, false, "Full"), 84)
        XCTAssertEqual(clearance(false, true, "Full"), 84, "Sold Out under the marks-full line")
        XCTAssertEqual(clearance(false, false, "Off"), 30)
        XCTAssertEqual(clearance(false, false, nil), 0)
    }

    /// Every way to mark an item sold out asks once first; Available Again
    /// does not ask (owner feedback 2026-12-18, §5.6).
    func testMarkingSoldOutAsksOnceAndWritesOnlyOnTheAnswer() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRun, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        let planID = ScenarioSeed.summerRun.id
        let me = ScenarioCast.mika.userID
        await store.refresh()
        await store.startSync(planID: planID)
        try await waitUntil("Summer Run to synchronize") {
            if case .synchronized(let mutationsEnabled, _) = store.syncStatuses[planID] { return mutationsEnabled }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planID)
        await store.loadBoard(planID: planID)
        let center = SharedPlanActionCenter(store: store, planID: planID, board: { store.board(planID: planID, me: me) })
        func item() throws -> (SharedPlanBoard.Item, SharedPlanBoard.Circle) {
            let board = try XCTUnwrap(store.board(planID: planID, me: me))
            let circle = try XCTUnwrap(board.circle(ScenarioSeed.sabotagest))
            let key = SharedPlanItemKey.key(for: "既刊セット")
            return (try XCTUnwrap(circle.items.first { $0.key == key }), circle)
        }

        let (unsold, circle) = try item()
        XCTAssertNil(unsold.soldOut)
        center.setSoldOut(unsold, in: circle, true)
        let question = try XCTUnwrap(center.question)
        XCTAssertEqual(question.title, String(localized: "Is \(unsold.name) sold out?", table: "SharedPlans"))
        XCTAssertEqual(question.choices.map(\.title), [String(localized: "Mark as Sold Out", table: "SharedPlans")])
        XCTAssertNil(try item().0.soldOut, "Nothing is written before the answer")

        center.answer(question, with: question.choices[0])
        try await waitUntil("the item to be sold out") { try item().0.soldOut != nil }

        let (sold, soldCircle) = try item()
        center.setSoldOut(sold, in: soldCircle, false)
        XCTAssertNil(center.question, "Available Again does not ask")
        try await waitUntil("the item to be available") { try item().0.soldOut == nil }
    }

    /// A friend marks the item sold out while the question is open. The
    /// answer plans from the board at that time: the write is empty, so
    /// there is no Undo that would clear the friend's mark. Planned from
    /// the item read at the tap, Undo held a previous value of nil.
    func testMarkingSoldOutPlansFromTheBoardAtTheAnswer() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRun, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        let planID = ScenarioSeed.summerRun.id
        let me = ScenarioCast.mika.userID
        await store.refresh()
        await store.startSync(planID: planID)
        try await waitUntil("Summer Run to synchronize") {
            if case .synchronized(let mutationsEnabled, _) = store.syncStatuses[planID] { return mutationsEnabled }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planID)
        await store.loadBoard(planID: planID)
        let board = { store.board(planID: planID, me: me) }
        let center = SharedPlanActionCenter(store: store, planID: planID, board: board)
        let other = SharedPlanActionCenter(store: store, planID: planID, board: board)
        func item() throws -> (SharedPlanBoard.Item, SharedPlanBoard.Circle) {
            let board = try XCTUnwrap(board())
            let circle = try XCTUnwrap(board.circle(ScenarioSeed.sabotagest))
            let key = SharedPlanItemKey.key(for: "既刊セット")
            return (try XCTUnwrap(circle.items.first { $0.key == key }), circle)
        }

        // Read at the tap, before the other mark.
        let (unsold, circle) = try item()
        XCTAssertNil(unsold.soldOut)
        XCTAssertFalse(try center.soldOutPlan(unsold, in: circle, true).isEmpty)

        other.setSoldOut(unsold, in: circle, true)
        let question = try XCTUnwrap(other.question)
        other.answer(question, with: question.choices[0])
        try await waitUntil("the other mark") { try item().0.soldOut != nil }

        XCTAssertTrue(
            try center.soldOutPlan(unsold, in: circle, true).isEmpty,
            "the mark is already there: nothing to write, nothing to undo"
        )
        XCTAssertFalse(try center.soldOutPlan(unsold, in: circle, false).isEmpty)
    }

    func testConsecutiveBuyerTapsUseTheLastCommitAndUndoJustTheSecond() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRun, restLatency: .zero)
        let me = ScenarioCast.mika.userID
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { me }
        )
        let planID = ScenarioSeed.summerRun.id
        await store.refresh()
        await store.startSync(planID: planID)
        try await waitUntil("Summer Run to synchronize") {
            if case .synchronized(let enabled, _) = store.syncStatuses[planID] { return enabled }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planID)
        await store.loadBoard(planID: planID)
        let board = { store.board(planID: planID, me: me) }
        let center = SharedPlanActionCenter(store: store, planID: planID, board: board)
        let circle = try XCTUnwrap(board()?.circle(ScenarioSeed.kensouOgawa))
        let hina = ScenarioCast.hina.userID
        let ren = ScenarioCast.ren.userID
        let item = try XCTUnwrap(circle.items.first { $0.buyerQuantities == [hina: 2] })
        func quantities() -> [String: Int]? {
            board()?.item(wcID: circle.key.wcID, hash: item.hash)?.buyerQuantities
        }

        // No yield between taps. Both controls still see Hina buying two.
        center.editBuyer(ren, .adjust(by: 1), of: item, in: circle)
        center.editBuyer(ren, .adjust(by: 1), of: item, in: circle)
        XCTAssertNil(center.question)
        try await waitUntil("Ren to be buying both") { quantities() == [ren: 2] }
        let record = try XCTUnwrap(center.undoOffer?.record)
        center.undo(record)
        try await waitUntil("the split to return") { quantities() == [hina: 1, ren: 1] }
        await store.stopSync(planID: planID)
    }

    func testClampingAndRemovingBoughtWantOfferUndoWithoutQuestions() async throws {
        let server = ScenarioSharedPlanServer(scenario: .summerRun, restLatency: .zero)
        let me = ScenarioCast.mika.userID
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(), remote: server,
            syncRequestAuthorizer: server, syncConnector: server, actorUserID: { me }
        )
        let planID = ScenarioSeed.summerRun.id
        await store.refresh()
        await store.startSync(planID: planID)
        try await waitUntil("Summer Run to synchronize") {
            if case .synchronized(let enabled, _) = store.syncStatuses[planID] { return enabled }
            return false
        }
        try await store.refreshAllAllocationMembers(planID: planID)
        await store.loadBoard(planID: planID)
        let board = { store.board(planID: planID, me: me) }
        let center = SharedPlanActionCenter(store: store, planID: planID, board: board)
        let circle = try XCTUnwrap(board()?.circle(ScenarioSeed.smycke))
        let item = try XCTUnwrap(circle.items.first { $0.bought == 2 })
        let want = try XCTUnwrap(item.wants.first { $0.bought == 2 })
        func current() -> SharedPlanBoard.Want? {
            board()?.item(wcID: circle.key.wcID, hash: item.hash)?.wants.first { $0.id == want.id }
        }

        center.adjust(.wanted, by: -1, for: want, item: item, in: circle)
        XCTAssertNil(center.question)
        try await waitUntil("the smaller want and its purchase") {
            current()?.wanted == 1 && current()?.bought == 1 && current()?.claimed == 1
        }
        let record = try XCTUnwrap(center.undoOffer?.record)
        center.undo(record)
        // Undo writes a new assignment by the editor. Check the purchase
        // and buyer that it restores, independently of that writer.
        try await waitUntil("all three counts to return") {
            current()?.wanted == want.wanted && current()?.bought == want.bought
                && current()?.allocations == want.allocations
        }
        let restored = try XCTUnwrap(current())
        XCTAssertEqual(restored.buyer(ScenarioCast.aoi.userID)?.boughtPart, 2)

        center.removeWant(restored, item: item, in: circle)
        XCTAssertNil(center.question)
        try await waitUntil("the want to leave the list") { current() == nil }
        center.undo(try XCTUnwrap(center.undoOffer?.record))
        try await waitUntil("the want to return") { current() == restored }
        center.removeForEveryone(item, in: circle)
        XCTAssertNotNil(center.question?.message)
        await store.stopSync(planID: planID)
    }

    func testDigitsKeyboardAvoidsNumberPadPopoverOnIPad() {
        XCTAssertEqual(SharedPlanDigitsKeyboard.keyboardType(for: .phone), .numberPad)
        XCTAssertEqual(SharedPlanDigitsKeyboard.keyboardType(for: .pad), .numbersAndPunctuation)
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(30),
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out waiting for \(description)")
        throw CancellationError()
    }
}
#endif
