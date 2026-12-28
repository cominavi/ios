#if DEBUG
@testable import ComiNavi
import XCTest

@MainActor
final class SharedPlanMenuItemTests: XCTestCase {
    private let me = ScenarioCast.mika.userID
    private let key = SharedPlanCircleKey(comiketNo: ScenarioSeed.comiketNo, wcID: ScenarioSeed.smycke)!

    private func detail(_ scenario: AppScenario.Name = .signedIn) async -> SharedPlanCircleDetailModel {
        let server = ScenarioSharedPlanServer(scenario: scenario, restLatency: .zero)
        let store = SharedPlanStore(
            persistence: InMemorySharedPlanPersistence(),
            remote: server,
            syncRequestAuthorizer: server,
            syncConnector: server,
            actorUserID: { ScenarioCast.mika.userID }
        )
        await store.refresh()
        let detail = SharedPlanCircleDetailModel(
            store: store, me: me, key: key, circleName: "Example", catalogDataSource: nil
        )
        await detail.load()
        return detail
    }

    /// The store publishes board sources after committing the document.
    private func waitForBoard(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("The committed change did not reach the board")
                throw CancellationError()
            }
            await Task.yield()
        }
    }

    func testParsedOffers() throws {
        XCTAssertNil(SharedPlanMenuItem(.init(name: "Card", isBonus: true)))
        XCTAssertEqual(SharedPlanMenuItem(.init(name: "Card", priceJPY: 100, isBonus: true))?.unitPrice, 100)
        for price in [nil, 0, -1] {
            let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Book", priceJPY: price)))
            XCTAssertEqual(item.name, "Book")
            XCTAssertNil(item.unitPrice)
        }
        let set = try XCTUnwrap(SharedPlanMenuItem(.init(contents: [
            .init(name: "Book", quantity: 1), .init(name: "Stand", quantity: 2),
        ])))
        XCTAssertEqual(set.name, "Book + Stand\u{00A0}×2")
        XCTAssertEqual(SharedPlanMenuItem(.init(name: " "))?.name, String(localized: "Set"))
    }

    func testLongTitlesKeepVolumeNumbersAndFitThePlan() throws {
        for word in ["Book", "👨‍👩‍👧‍👦"] {
            let title = String(repeating: word, count: 50) + " Vol. 2"
            let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: title)))
            XCTAssertTrue(item.name.hasSuffix("Vol. 2"))
            XCTAssertLessThanOrEqual(item.name.count, 80)
            XCTAssertLessThanOrEqual(item.name.utf8.count, 512)
        }
    }

    func testFirstWantAndCircleShareABatchAndUndoNamesTheNewWant() throws {
        let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Book", priceJPY: 500)))
        let writes = try item.writes(at: key, circle: nil, me: me)
        XCTAssertEqual(writes.mutations.count, 2)
        XCTAssertEqual(writes.mutations.first, .setCirclePresence(key, .active))
        guard case let .createNeed(need, circle) = writes.mutations.last else { return XCTFail() }
        XCTAssertEqual(circle, key)
        XCTAssertEqual(need, SharedPlanPurchaseNeed(
            id: need.id, requesterUserID: me, itemName: "Book", unitPrice: 500, wantedQuantity: 1
        ))
        XCTAssertEqual(writes.undoRecord().entries, [.activatedCircle(previous: nil), .createdNeed(needID: need.id)])
        XCTAssertEqual(writes.undoRecord(committed: 1).entries, [.activatedCircle(previous: nil)])
    }

    func testCreateThenQuickAddAndRepeatedTapOpensTheMatchingItem() async throws {
        let detail = await detail()
        let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Book 1", priceJPY: 900)))
        detail.quickAdd(item)
        guard case let .newPlan(pending) = detail.sheet else { return XCTFail("Expected New Plan") }
        XCTAssertEqual(pending, item)
        let plan = try await detail.store.createPlan(name: "Market", comiketNo: key.comiketNo)
        detail.sheet = nil
        detail.planCreated(plan.id, item: pending)
        detail.sheetDismissed()
        let same = try XCTUnwrap(SharedPlanMenuItem(.init(name: "book1", priceJPY: 800)))
        await detail.quickAdd(same)?.value

        try await waitForBoard { detail.menuCircle(in: plan.id) != nil }
        let circle = try XCTUnwrap(detail.menuCircle(in: plan.id))
        let reference = try XCTUnwrap(same.existing(in: circle, me: me))
        guard case let .item(planID, opened) = detail.sheet else { return XCTFail("Expected item sheet") }
        XCTAssertEqual(planID, plan.id)
        XCTAssertEqual(opened, reference)
        XCTAssertEqual(circle.items.flatMap(\.wants).map(\.itemName), [item.name])
        XCTAssertEqual(circle.items.first?.listedPrice, 900)
        XCTAssertEqual(try item.writes(at: key, circle: circle, me: me).steps.count, 1)
        let record = try XCTUnwrap(detail.quickAddActions?.undoOffer?.record)
        try await detail.store.undo(record, planID: plan.id, me: me)
        try await waitForBoard { detail.menuCircle(in: plan.id) == nil }
    }

    func testUndoKeepsLaterAdditionsToTheCircle() async throws {
        let detail = await detail()
        let plan = try await detail.store.createPlan(name: "Market", comiketNo: key.comiketNo)
        let book = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Book")))
        let card = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Card")))
        await detail.quickAdd(book)?.value
        let record = try XCTUnwrap(detail.quickAddActions?.undoOffer?.record)
        await detail.quickAdd(card)?.value
        let kept = try await detail.store.undo(record, planID: plan.id, me: me)
        XCTAssertTrue(kept)
        try await waitForBoard { book.existing(in: detail.menuCircle(in: plan.id), me: me) == nil }
        let circle = try XCTUnwrap(detail.menuCircle(in: plan.id))
        XCTAssertEqual(circle.items.map(\.name), ["Card"])
    }

    func testAnExistingSplitOnlyShowsMyWantAtThatPrice() async throws {
        let plan = try await BoardPlan()
        try await plan.want("Book", price: 500, by: "mika")
        try await plan.want("Book", price: 1000, by: "ren")
        let board = try await plan.board(me: "mika")
        let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: "book", priceJPY: 1000)))
        XCTAssertNil(item.existing(in: board.circles.first, me: "mika"))
        XCTAssertNotNil(item.existing(in: board.circles.first, me: "ren"))
    }

    func testSystemUndoRestoresRemovalButKeepsLaterMemoEdits() async throws {
        let detail = await detail()
        let plan = try await detail.store.createPlan(name: "Market", comiketNo: key.comiketNo)
        let first = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Book")))
        let next = try XCTUnwrap(SharedPlanMenuItem(.init(name: "Card")))
        await detail.quickAdd(first)?.value
        try await detail.store.updateMemo("Original", circle: key, planID: plan.id)
        try await detail.store.removeCircle(key, from: plan.id)
        try await waitForBoard { detail.menuCircle(in: plan.id) == nil }

        await detail.quickAdd(first)?.value
        let restore = try XCTUnwrap(detail.quickAddActions?.undoOffer?.record)
        XCTAssertEqual(restore.entries.count, 1, "Reactivating restores the same want without another copy")
        try await detail.store.undo(restore, planID: plan.id, me: me)
        try await waitForBoard { detail.menuCircle(in: plan.id) == nil }

        let manager = UndoManager()
        detail.quickAddUndoManager = manager
        await detail.quickAdd(next)?.value
        try await waitForBoard { detail.menuCircle(in: plan.id)?.items.count == 2 }
        XCTAssertTrue(manager.canUndo)
        manager.undo()
        try await waitForBoard { detail.menuCircle(in: plan.id) == nil }

        await detail.quickAdd(next)?.value
        let record = try XCTUnwrap(detail.quickAddActions?.undoOffer?.record)
        try await detail.store.updateMemo("Later", circle: key, planID: plan.id)
        let kept = try await detail.store.undo(record, planID: plan.id, me: me)
        XCTAssertTrue(kept)
        try await waitForBoard { detail.menuCircle(in: plan.id)?.items.count == 1 }
        XCTAssertEqual(detail.menuCircle(in: plan.id)?.memo, "Later")
        XCTAssertEqual(detail.menuCircle(in: plan.id)?.items.first?.name, first.name)
    }

    func testOtherPlanAndOtherMembersWants() async throws {
        let detail = await detail(.team)
        let planID = ScenarioSeed.planA.id
        let set = try XCTUnwrap(detail.menuCircle(in: planID)?.items.first { $0.listedPrice == 1500 })
        let item = try XCTUnwrap(SharedPlanMenuItem(.init(name: set.sourceName, priceJPY: 1500)))
        await detail.quickAdd(item, to: planID)?.value
        guard case let .item(opened, _) = detail.sheet else { return XCTFail("Mika already wants this set") }
        XCTAssertEqual(opened, planID)
        XCTAssertNil(detail.quickAddActions)
        let another = ScenarioSeed.planB.id
        await detail.quickAdd(item, to: another)?.value
        XCTAssertEqual(detail.quickAddActions?.planID, another)
        try await waitForBoard { detail.menuCircle(in: another) != nil }
        let circle = try XCTUnwrap(detail.menuCircle(in: another))
        XCTAssertNotNil(item.existing(in: circle, me: me))
        XCTAssertNil(item.existing(in: circle, me: ScenarioCast.aoi.userID))
    }
}
#endif
