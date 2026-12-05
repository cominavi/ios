@testable import ComiNavi
import Foundation
import XCTest

/// Two people recording the same value at once (both tick the one copy,
/// both mark it sold out) is the commonest disagreement on the day. Keeping
/// that value has to close the question, although the value does not change.
final class SharedPlanEqualValueConflictTests: XCTestCase {
    func testKeepingTheSharedBoughtCountClosesTheConflict() async throws {
        try await assertKeepingSharedValueCloses(
            field: Self.needPath + ["fulfilledQuantity"],
            write: { .setFulfilledQuantity(1, needID: Self.needID, circle: $0) }
        )
    }

    func testKeepingTheSharedWantedCountClosesTheConflict() async throws {
        try await assertKeepingSharedValueCloses(
            field: Self.needPath + ["wantedQuantity"],
            write: { .setWantedQuantity(3, needID: Self.needID, circle: $0) }
        )
    }

    func testKeepingTheSharedSoldOutMarkClosesTheConflict() async throws {
        try await assertKeepingSharedValueCloses(
            field: ["circles", String(Self.wcID), "communicationState", Self.communicationKey],
            write: { .setCommunication(.boolean(true), key: Self.communicationKey, circle: $0) }
        )
    }

    func testRewritingAnUncontestedValueIsStillANoOp() async throws {
        let circle = try XCTUnwrap(SharedPlanCircleKey(comiketNo: Self.comiketNo, wcID: Self.wcID))
        let document = try SharedPlanAutomergeDocument(
            data: try await baseDocument(circle: circle),
            replicaID: Self.resolverReplicaID
        )
        let result = try await perform(
            .setWantedQuantity(2, needID: Self.needID, circle: circle),
            on: document,
            operation: 40
        )
        XCTAssertNil(result, "The server rejects a write that changes nothing")
    }

    // MARK: Helpers

    private func assertKeepingSharedValueCloses(
        field: [String],
        write: (SharedPlanCircleKey) -> SharedPlanDurableMutation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let circle = try XCTUnwrap(SharedPlanCircleKey(comiketNo: Self.comiketNo, wcID: Self.wcID))
        let base = try await baseDocument(circle: circle)
        let merged = try SharedPlanAutomergeDocument(data: base, replicaID: Self.resolverReplicaID)
        for (offset, replicaID) in [Self.leftReplicaID, Self.rightReplicaID].enumerated() {
            let replica = try SharedPlanAutomergeDocument(data: base, replicaID: replicaID)
            let written = try await perform(write(circle), on: replica, operation: 10 + offset)
            XCTAssertNotNil(written, file: file, line: line)
            try await merged.merge(await replica.save())
        }

        let before = try await merged.conflictInventory().filter { $0.path == field }
        XCTAssertEqual(before.count, 1, "Both writes are one open question", file: file, line: line)
        let conflict = try XCTUnwrap(before.first)
        XCTAssertEqual(conflict.candidates.count, 2, file: file, line: line)
        XCTAssertEqual(conflict.candidates.first?.value, conflict.candidates.last?.value, "Both wrote the same value", file: file, line: line)

        let result = try await perform(write(circle), on: merged, operation: 20)
        XCTAssertNotNil(result, "Keeping the shared value writes a change", file: file, line: line)
        let after = try await merged.conflictInventory().filter { $0.path == field }
        XCTAssertTrue(after.isEmpty, "The question is closed", file: file, line: line)
    }

    /// A plan with one circle and one want of 3 copies, 0 bought.
    private func baseDocument(circle: SharedPlanCircleKey) async throws -> Data {
        let seed = try SharedPlanAutomergeDocument(
            fixturePlanID: Self.planID,
            comiketNo: Self.comiketNo,
            replicaID: Self.seedReplicaID
        )
        let added = try await perform(.setCirclePresence(circle, .active), on: seed, operation: 1)
        XCTAssertNotNil(added)
        let wanted = try await perform(
            .createNeed(
                SharedPlanPurchaseNeed(
                    id: Self.needID,
                    requesterUserID: Self.actorUserID,
                    wantedQuantity: 2,
                    buyerAllocations: [:],
                    fulfilledQuantity: 0
                ),
                circle: circle
            ),
            on: seed,
            operation: 2
        )
        XCTAssertNotNil(wanted)
        return await seed.save()
    }

    private func perform(
        _ mutation: SharedPlanDurableMutation,
        on document: SharedPlanAutomergeDocument,
        operation: Int
    ) async throws -> SharedPlanDurableMutationResult? {
        let operationID = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", operation))!
        return try await document.performDurableMutation(
            mutation,
            operationID: operationID,
            actorUserID: Self.actorUserID,
            authoredAt: Date(timeIntervalSince1970: 1_723_000_000 + TimeInterval(operation)),
            pendingOperationIDs: [operationID]
        ) { _, _ in }
    }

    private static let planID = "equal-value-conflicts"
    private static let comiketNo = 104
    private static let wcID = 9_301
    private static let needID = UUID(uuidString: "13131313-1313-4313-8313-131313131313")!
    private static let needPath = ["circles", String(wcID), "needs", needID.uuidString.lowercased()]
    private static let actorUserID = "11111111111111111111111111111111"
    private static let communicationKey = "meeting.place"
    private static let seedReplicaID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000001")!
    private static let leftReplicaID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000002")!
    private static let rightReplicaID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000003")!
    private static let resolverReplicaID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000004")!
}
