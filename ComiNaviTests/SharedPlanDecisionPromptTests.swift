@testable import ComiNavi
import XCTest

/// Questions for a person (design §3.6, §5.7): what each one offers and
/// what each answer writes.
@MainActor
final class SharedPlanDecisionPromptTests: XCTestCase {
    private typealias Prompt = SharedPlanDecisionPrompt

    // MARK: Questions for a person

    func testOverClaimedOffersOneChoicePerBuyerAndBothOnlyToTheWanter() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新作カードゲーム", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "sora", 1, by: "sora")

        let mika = try await plan.board(me: "mika")
        let decision = try XCTUnwrap(mika.decisions.first)
        XCTAssertNotNil(decision.happenedAt, "the sentence can say when they claimed it")
        let prompt = Prompt.make(decision, board: mika, subject: .init(itemName: "新作カードゲーム", circleName: "全部アイツのせい"))
        XCTAssertEqual(prompt.choices.map(\.action), [.keepBuyer("ren"), .keepBuyer("sora")])
        XCTAssertEqual(prompt.choices.map(\.faceUserIDs), [["ren"], ["sora"]])

        let aoi = try await plan.board(me: "aoi")
        let wanterPrompt = Prompt.make(try XCTUnwrap(aoi.decisions.first), board: aoi, subject: .init(itemName: "新作カードゲーム", circleName: ""))
        XCTAssertEqual(
            wanterPrompt.choices.map(\.action),
            [.keepBuyer("ren"), .keepBuyer("sora"), .wantEvery(2)],
            "only the wanter can keep both by wanting two"
        )
    }

    func testKeepingOneBuyerLowersTheOthersClaimAndClosesTheQuestion() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新作カードゲーム", by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        try await plan.claim(need, buyer: "sora", 1, by: "sora")
        let board = try await plan.board(me: "mika")
        let circle = try XCTUnwrap(board.circles.first)
        let want = try XCTUnwrap(circle.items.first?.wants.first)

        let writes = try SharedPlanWritePlanner.keepBuyer("ren", of: want, in: circle)
        try await plan.apply(writes.mutations, by: "mika")

        let after = try await plan.board(me: "mika")
        XCTAssertTrue(after.decisions.isEmpty)
        XCTAssertEqual(after.circles[0].items[0].wants[0].buyers.map(\.userID), ["ren"])
    }

    func testBoughtTwiceOffersCountBothThenEachDistinctCount() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", qty: 2, by: "yuki")
        let other = try await plan.fork()
        try await plan.bought(need, 1, by: "aoi")
        try await plan.bought(need, 1, by: "sora", in: other)
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        let decision = try XCTUnwrap(board.decisions.first)
        XCTAssertEqual(decision.kind, .boughtCount(base: 0, countBoth: 2))
        let prompt = Prompt.make(decision, board: board, subject: .init(itemName: "新刊", circleName: ""))
        XCTAssertEqual(prompt.choices.first?.action, .settleBoughtCount(2))
        // Count Both reads against how many were wanted.
        let detail = try XCTUnwrap(prompt.detail)
        XCTAssertTrue(detail.hasSuffix("wants 2."), detail)
        // Both wrote 1: one answer "1", recorded by both, not two silent ones.
        XCTAssertEqual(prompt.choices.count, 2)
        guard case .selectCandidate = prompt.choices[1].action else {
            return XCTFail("the second answer keeps a candidate")
        }
        XCTAssertEqual(Set(prompt.choices[1].faceUserIDs), ["aoi", "sora"])

        // Count Both is a write that depends on both candidates, so it closes.
        let circle = try XCTUnwrap(board.circles.first)
        let want = try XCTUnwrap(circle.items.first?.wants.first)
        try await plan.apply(
            try SharedPlanWritePlanner.settleBoughtCount(of: want, to: 2, in: circle).mutations,
            by: "mika"
        )
        let after = try await plan.board(me: "mika")
        XCTAssertTrue(after.decisions.isEmpty)
        XCTAssertEqual(after.circles[0].items[0].bought, 2)
    }

    func testWhenNamesTheDayOnlyForAnotherDay() throws {
        let now = Date()
        let earlier = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -3, to: now))
        let day = { (date: Date) in date.formatted(.dateTime.month(.abbreviated).day()) }
        XCTAssertFalse(Prompt.whenText(now).contains(day(now)))
        XCTAssertTrue(Prompt.whenText(earlier).contains(day(earlier)))
        XCTAssertTrue(Prompt.whenText(earlier).contains(earlier.formatted(date: .omitted, time: .shortened)))
    }

    func testSentencesJoinWithASpaceOnlyAfterALatinFullStop() {
        XCTAssertEqual(Prompt.paragraph(["Aoi bought it.", "Yuki wants 1."]), "Aoi bought it. Yuki wants 1.")
        XCTAssertEqual(Prompt.paragraph(["記録しました。", "Yukiは1個欲しい。"]), "記録しました。Yukiは1個欲しい。")
    }

    func testSoldOutAndPriceAnswersNameTheirValues() async throws {
        let plan = try await BoardPlan()
        _ = try await plan.want("新刊", by: "aoi")
        let item = try await plan.onlyItem(me: "mika")
        let other = try await plan.fork()
        try await plan.mark(item.soldOutKey, .boolean(true), by: "hina")
        try await plan.mark(item.soldOutKey, .null, by: "sora", in: other)
        try await plan.mark(item.pricePaidKey, .integer(1_000), by: "ren")
        try await plan.mark(item.pricePaidKey, .integer(1_200), by: "hina", in: other)
        try await plan.merge(other)

        let board = try await plan.board(me: "mika")
        XCTAssertEqual(board.decisions.count, 2)
        XCTAssertTrue(board.decisions.contains { $0.kind == .soldOut(key: item.soldOutKey) })
        XCTAssertTrue(board.decisions.contains { $0.kind == .pricePaid(key: item.pricePaidKey) })
        for decision in board.decisions {
            let prompt = Prompt.make(decision, board: board, subject: .init(itemName: "新刊", circleName: ""))
            XCTAssertEqual(prompt.choices.count, 2)
            XCTAssertTrue(prompt.choices.allSatisfy { $0.faceUserIDs.count == 1 })
            if case .pricePaid = decision.kind {
                XCTAssertEqual(
                    Set(prompt.choices.map(\.title)),
                    [SharedPlanText.yen(1_000), SharedPlanText.yen(1_200)]
                )
            }
        }
    }

    func testValueGroupsKeepEqualValuesTogetherInAStableOrder() {
        func candidate(_ hash: String, _ value: Int64, _ actor: String) -> SharedPlanConflictCandidate {
            SharedPlanConflictCandidate(
                changeHash: hash,
                operationID: UUID(),
                actorUserID: actor,
                value: .integer(value),
                rootOperationID: nil
            )
        }
        let groups = Prompt.valueGroups([
            candidate("c", 2, "hina"),
            candidate("a", 1, "aoi"),
            candidate("b", 1, "sora"),
        ])
        XCTAssertEqual(groups.map(\.value), [.integer(1), .integer(2)])
        XCTAssertEqual(groups[0].candidates.map(\.actorUserID), ["aoi", "sora"])
    }
}
