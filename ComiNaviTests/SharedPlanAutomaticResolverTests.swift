@testable import ComiNavi
import XCTest

/// The automatic resolver (design §3.6, §9.4): which conflicts settle
/// themselves, with which operation, on which device, and when an unsettled
/// one becomes a question.
@MainActor
final class SharedPlanAutomaticResolverTests: XCTestCase {
    func testEachAutomaticCaseSettlesWithTheOperationAPersonWouldSend() throws {
        let circle = BoardPlan.circle
        let root1 = UUID()
        let root2 = UUID()
        func resolution(
            _ kind: SharedPlanBoard.AutomaticResolution.Kind,
            path: [String],
            candidates: [(String, SharedPlanJSONValue)],
            needID: UUID? = nil,
            oldest: UUID? = nil
        ) -> SharedPlanBoard.AutomaticResolution {
            SharedPlanBoard.AutomaticResolution(
                kind: kind,
                conflict: SharedPlanDocumentConflict(
                    conflictID: "c-\(kind)",
                    kind: kind == .combine ? .parent : .scalar,
                    path: path,
                    candidates: candidates.map {
                        SharedPlanConflictCandidate(
                            changeHash: $0.0,
                            operationID: UUID(),
                            actorUserID: "aoi",
                            value: $0.1,
                            rootOperationID: nil
                        )
                    },
                    parentRootOperationIDs: [root1, root2]
                ),
                wcID: circle.wcID,
                needID: needID,
                isDesignatedHere: true,
                oldestRootOperationID: oldest,
                happenedAt: nil
            )
        }
        typealias Resolver = SharedPlanAutomaticResolver
        XCTAssertEqual(
            Resolver.settlement(for: resolution(.equalValues, path: ["circles", "1", "communicationState", "so1.x"], candidates: [("b", .boolean(true)), ("a", .boolean(true))]), comiketNo: 104),
            .selectCandidate(conflictID: "c-equalValues", changeHash: "a")
        )
        let presence = ["circles", "\(circle.wcID)", "needs", UUID().uuidString.lowercased(), "presence"]
        let removalCandidates: [(String, SharedPlanJSONValue)] = [
            ("r", .object(["state": .string("removed")])),
            ("k", .object(["state": .string("active")])),
        ]
        XCTAssertEqual(
            Resolver.settlement(for: resolution(.keep, path: presence, candidates: removalCandidates), comiketNo: 104),
            .selectCandidate(conflictID: "c-keep", changeHash: "k")
        )
        XCTAssertEqual(
            Resolver.settlement(for: resolution(.removalStands, path: presence, candidates: removalCandidates), comiketNo: 104),
            .selectCandidate(conflictID: "c-removalStands", changeHash: "r")
        )
        XCTAssertEqual(
            Resolver.settlement(for: resolution(.combine, path: ["circles", "\(circle.wcID)"], candidates: [], oldest: root1), comiketNo: 104),
            .combineCircle(circle, keeping: root1)
        )
    }

    func testOnlyTheDesignatedDeviceSettlesAndOnlyOnceWhileInSync() async throws {
        let plan = try await BoardPlan(addCircle: false)
        let other = try await plan.fork()
        try await plan.addCircle(by: "mika")
        try await plan.addCircle(by: "aoi", in: other)
        try await other.merge(await plan.document.save())
        try await plan.merge(other)

        let here = SharedPlanBoard.automaticResolutions(in: try await plan.source())
        let there = SharedPlanBoard.automaticResolutions(in: try await other.boardSource())
        XCTAssertEqual(here.map(\.kind), [.combine])
        XCTAssertEqual([here, there].filter { $0.first?.isDesignatedHere == true }.count, 1)
        let designated = here.first?.isDesignatedHere == true ? here : there
        let bystander = here.first?.isDesignatedHere == true ? there : here

        let resolver = SharedPlanAutomaticResolver()
        func input(_ resolutions: [SharedPlanBoard.AutomaticResolution], inSync: Bool) -> SharedPlanAutomaticResolver.Input {
            .init(comiketNo: 104, resolutions: resolutions, isInSync: inSync, canWrite: true)
        }
        XCTAssertTrue(resolver.examine(planID: "p", input(designated, inSync: false)).isEmpty, "never on a stale view")
        XCTAssertEqual(resolver.examine(planID: "p", input(designated, inSync: true)).count, 1)
        XCTAssertTrue(resolver.examine(planID: "p", input(designated, inSync: true)).isEmpty, "sent once")
        XCTAssertTrue(SharedPlanAutomaticResolver().examine(planID: "p", input(bystander, inSync: true)).isEmpty)
    }

    func testAnUnsettledCaseBecomesADecisionAfterTenMinutesInSync() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let resolver = SharedPlanAutomaticResolver(clock: { now })
        let resolution = SharedPlanBoard.AutomaticResolution(
            kind: .combine,
            conflict: SharedPlanDocumentConflict(conflictID: "c1", kind: .parent, path: ["circles", "1"], candidates: []),
            wcID: 1,
            needID: nil,
            isDesignatedHere: false,
            oldestRootOperationID: UUID(),
            happenedAt: nil
        )
        func examine(inSync: Bool) {
            _ = resolver.examine(planID: "p", .init(comiketNo: 104, resolutions: [resolution], isInSync: inSync, canWrite: true))
        }
        examine(inSync: false)
        now += 3_600
        resolver.reevaluate(planID: "p")
        XCTAssertNil(resolver.unsettledConflictIDs["p"], "time offline does not count")

        examine(inSync: true)
        now += 9 * 60
        resolver.reevaluate(planID: "p")
        XCTAssertNil(resolver.unsettledConflictIDs["p"])
        now += 60
        resolver.reevaluate(planID: "p")
        XCTAssertEqual(resolver.unsettledConflictIDs["p"], ["c1"])

        _ = resolver.examine(planID: "p", .init(comiketNo: 104, resolutions: [], isInSync: true, canWrite: true))
        XCTAssertNil(resolver.unsettledConflictIDs["p"], "settled elsewhere, the question goes away")
    }

    func testTheTenMinutesOutliveARelaunch() throws {
        let suite = "SharedPlanAutomaticResolverTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = SharedPlanAutomaticResolver.Storage(defaults: defaults, key: "firstSeen")
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let resolution = SharedPlanBoard.AutomaticResolution(
            kind: .combine,
            conflict: SharedPlanDocumentConflict(conflictID: "c1", kind: .parent, path: ["circles", "1"], candidates: []),
            wcID: 1,
            needID: nil,
            isDesignatedHere: false,
            oldestRootOperationID: UUID(),
            happenedAt: nil
        )
        func examine(_ resolver: SharedPlanAutomaticResolver, inSync: Bool) {
            _ = resolver.examine(planID: "p", .init(comiketNo: 104, resolutions: [resolution], isInSync: inSync, canWrite: true))
        }

        examine(SharedPlanAutomaticResolver(clock: { now }, storage: storage), inSync: true)
        now += 6 * 60
        let relaunched = SharedPlanAutomaticResolver(clock: { now }, storage: storage)
        examine(relaunched, inSync: false)
        now += 5 * 60
        relaunched.reevaluate(planID: "p")
        XCTAssertNil(relaunched.unsettledConflictIDs["p"], "never on a copy that is not in sync")
        examine(relaunched, inSync: true)
        XCTAssertEqual(relaunched.unsettledConflictIDs["p"], ["c1"], "the ten minutes did not start again")

        relaunched.forgetAll()
        XCTAssertNil(defaults.object(forKey: "firstSeen"))
        let afterSignOut = SharedPlanAutomaticResolver(clock: { now }, storage: storage)
        examine(afterSignOut, inSync: true)
        XCTAssertNil(afterSignOut.unsettledConflictIDs["p"])
    }

    func testSomeoneElseKeepsARemovedWantWithoutNamingTheItem() async throws {
        let plan = try await BoardPlan()
        let need = try await plan.want("新刊", price: 500, by: "aoi")
        try await plan.claim(need, buyer: "ren", 1, by: "ren")
        let other = try await plan.fork()
        try await plan.removeWant(need, by: "aoi")
        try await plan.bought(need, 1, by: "ren", in: other)
        try await plan.merge(other)
        let before = try await plan.board(me: "mika")
        XCTAssertEqual(before.automaticResolutions.map(\.kind), [.keep])

        // Only the wanter names an item; anyone else reactivates it as it stands.
        let kept = SharedPlanPurchaseNeed(
            id: need,
            requesterUserID: "aoi",
            wantedQuantity: 1,
            buyerAllocations: ["ren": 1],
            fulfilledQuantity: 1
        )
        try await plan.apply([.createNeed(kept, circle: BoardPlan.circle)], by: "ren")

        let board = try await plan.board(me: "mika")
        XCTAssertTrue(board.automaticResolutions.isEmpty)
        let item = try XCTUnwrap(board.circles.first?.items.first)
        XCTAssertEqual(item.name, "新刊")
        XCTAssertEqual(item.listedPrice, 500)
        XCTAssertEqual(item.bought, 1)
    }
}
