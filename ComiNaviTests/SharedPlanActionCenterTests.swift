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
