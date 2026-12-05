@testable import ComiNavi
import Observation
import XCTest

/// The wanted items circle detail lists for each plan, and the preset names
/// offered when adding one.
@MainActor
final class SharedPlanCirclePurchasePreviewTests: XCTestCase {
    private static let planID = "11111111-1111-4111-8111-111111111111"
    private static let userID = "00000000000000000000000000000001"
    private static let circle = SharedPlanCircleKey(comiketNo: 108, wcID: 101)!
    private static let setNeed = SharedPlanPurchaseNeed(
        id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
        requesterUserID: userID,
        itemName: "新刊セット",
        unitPrice: 2_000,
        wantedQuantity: 2
    )
    private static let standNeed = SharedPlanPurchaseNeed(
        id: UUID(uuidString: "88888888-8888-4888-8888-888888888888")!,
        requesterUserID: userID,
        itemName: "アクリルスタンド",
        wantedQuantity: 1
    )

    func testPurchaseItemPresetsCoverCommonComiketMerchandise() {
        XCTAssertEqual(
            SharedPlanPurchaseItemPreset.allCases.map(\.rawValue),
            ["newReleaseSet", "newReleaseOnly", "acrylicKeychain", "acrylicStand", "stickerSet"]
        )
        XCTAssertTrue(SharedPlanPurchaseItemPreset.allCases.allSatisfy { !$0.itemName.isEmpty })
    }

    func testACircleWithNothingWantedHasNoGroup() {
        XCTAssertNil(SharedPlanCirclePurchaseGroup(snapshot: Self.snapshot(needs: []), circle: Self.circle))
    }

    func testThePreviewFollowsThePlanAndMarksItemsWithAConflict() async {
        let source = ProjectionSourceStub(Self.snapshot(needs: [Self.setNeed], conflictOn: Self.setNeed))
        let model = SharedPlanCirclePurchasePreviewModel()
        let observation = Task { await model.run(circle: Self.circle, planIDs: [Self.planID], using: source) }

        source.publish(nil)
        await Self.wait(for: model) { $0.first?.purchases.count == 1 }
        XCTAssertEqual(model.groups.first?.planName, "共同購入")
        XCTAssertEqual(model.groups.first?.purchases.first?.need, Self.setNeed)
        XCTAssertEqual(model.groups.first?.purchases.first?.hasConflict, true)

        source.publish(Self.snapshot(needs: [Self.setNeed, Self.standNeed], conflictOn: Self.setNeed))
        await Self.wait(for: model) { $0.first?.purchases.count == 2 }
        XCTAssertEqual(model.groups.first?.purchases.map(\.need), [Self.setNeed, Self.standNeed])
        XCTAssertEqual(model.groups.first?.purchases.map(\.hasConflict), [true, false])

        observation.cancel()
        await observation.value
    }

    // MARK: Helpers

    /// Returns once `groups` satisfies the condition. Each change to
    /// `groups` wakes the check; nothing polls.
    private static func wait(
        for model: SharedPlanCirclePurchasePreviewModel,
        until condition: ([SharedPlanCirclePurchaseGroup]) -> Bool
    ) async {
        while !condition(model.groups) {
            await withCheckedContinuation { continuation in
                withObservationTracking {
                    _ = model.groups
                } onChange: {
                    continuation.resume()
                }
            }
        }
    }

    private static func snapshot(
        needs: [SharedPlanPurchaseNeed],
        conflictOn conflicted: SharedPlanPurchaseNeed? = nil
    ) -> SharedPlanEditorSnapshot {
        let date = Date(timeIntervalSince1970: 1_786_276_800)
        let plan = SharedPlan(
            id: planID, name: "共同購入", comiketNo: 108, ownership: .owned, role: .owner,
            lifecycle: .active, revision: 1, circleKeys: [circle], createdAt: date, updatedAt: date
        )
        let conflicts = conflicted.map { need in
            [SharedPlanDocumentConflict(
                conflictID: "scalar-wanted",
                kind: .scalar,
                path: ["circles", "101", "needs", need.id.uuidString.lowercased(), "wantedQuantity"],
                sourceChangeHashes: [],
                candidates: [],
                parentRootOperationIDs: []
            )]
        } ?? []
        return SharedPlanEditorSnapshot(
            plan: plan,
            circles: [SharedPlanCircleContent(key: circle, presence: .present, memo: "", needs: needs, communicationState: [:])],
            conflicts: conflicts,
            syncStatus: .synchronized(mutationsEnabled: true, pendingOperationCount: 0),
            pendingOperationCount: 0,
            localEditLimit: nil,
            syncIssue: nil,
            recoveryDocument: nil,
            recoveryRebaseAvailable: false,
            permitsContentMutations: true
        )
    }
}

@MainActor
private final class ProjectionSourceStub: SharedPlanProjectionSource {
    private var snapshot: SharedPlanEditorSnapshot
    private var generation: UInt64 = 0
    private var continuations: [AsyncStream<UInt64>.Continuation] = []
    private var pending: [UInt64] = []

    init(_ snapshot: SharedPlanEditorSnapshot) {
        self.snapshot = snapshot
    }

    /// Replaces the projection (or keeps it, for nil) and tells subscribers.
    func publish(_ snapshot: SharedPlanEditorSnapshot?) {
        if let snapshot { self.snapshot = snapshot }
        generation += 1
        if continuations.isEmpty {
            pending.append(generation)
        }
        continuations.forEach { $0.yield(generation) }
    }

    func editorProjection(planID: String) async throws -> SharedPlanEditorProjection {
        SharedPlanEditorProjection(generation: generation, snapshot: snapshot)
    }

    func editorProjectionUpdates(planID: String) -> AsyncStream<UInt64> {
        let (stream, continuation) = AsyncStream<UInt64>.makeStream()
        pending.forEach { continuation.yield($0) }
        pending = []
        continuations.append(continuation)
        return stream
    }
}
