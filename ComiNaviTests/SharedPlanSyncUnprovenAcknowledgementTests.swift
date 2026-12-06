@testable import ComiNavi
import Foundation
import XCTest

/// Two chained local edits (an add, then a memo on that circle) on a client
/// whose server holds only the bootstrap. Every ID and timestamp is fixed,
/// so the change hashes, and so the Bloom false positives, depend only on
/// `bootstrapSecond`.
struct SharedPlanChainedEditFixture {
    static let planID = "11111111-1111-4111-8111-111111111111"
    static let addOperationID = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
    static let memoOperationID = UUID(uuidString: "56565656-5656-4565-8565-565656565656")!

    let client: SharedPlanAutomergeDocument
    let server: SharedPlanSyncServerModel
    let pendingOperationIDs = [addOperationID, memoOperationID]

    init(
        bootstrapSecond: TimeInterval,
        serverBehavior: SharedPlanSyncServerModel.Behavior = .commitsChanges
    ) async throws {
        let seed = try SharedPlanAutomergeDocument(
            fixturePlanID: Self.planID,
            comiketNo: 108,
            replicaID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            bootstrapTimestamp: Date(timeIntervalSince1970: bootstrapSecond)
        )
        let bytes = await seed.save()
        client = try SharedPlanAutomergeDocument(
            data: bytes,
            replicaID: UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        )
        server = SharedPlanSyncServerModel(
            planID: Self.planID,
            bytes: bytes,
            behavior: serverBehavior
        )
        let key = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 108, wcID: 81))
        _ = try await client.addCircle(
            key,
            operationID: Self.addOperationID,
            actorUserID: "user-client",
            authoredAt: Date(timeIntervalSince1970: 1_000)
        )
        _ = try await client.updateMemo(
            "memo",
            for: key,
            operationID: Self.memoOperationID,
            actorUserID: "user-client",
            authoredAt: Date(timeIntervalSince1970: 1_001)
        )
    }

    func session() -> SharedPlanSyncSession {
        SharedPlanSyncSession(planID: Self.planID, document: client)
    }
}

final class SharedPlanSyncUnprovenAcknowledgementTests: XCTestCase {
    /// At this bootstrap second the server's Bloom filter reports the add as
    /// already held, so the client's first change frame carries only the
    /// memo edit. The server cannot apply it without its parent, acks its
    /// old heads, and forgets the memo edit before the next frame.
    static let bloomFalsePositiveSecond: TimeInterval = 1_780_000_096

    func testChainedEditsLeftOutByBloomFalsePositiveAreProvenInTheSameSession() async throws {
        let fixture = try await SharedPlanChainedEditFixture(
            bootstrapSecond: Self.bloomFalsePositiveSecond
        )
        let session = fixture.session()

        let outcome = await runSharedPlanLiveSession(
            session: session,
            server: fixture.server,
            pendingOperationIDs: fixture.pendingOperationIDs
        )

        XCTAssertNil(outcome.error)
        XCTAssertGreaterThan(
            outcome.unprovenAcknowledgements,
            0,
            "The pinned second no longer leaves an edit out of the change frame"
        )
        XCTAssertEqual(outcome.pendingOperationIDs, [])
        XCTAssertEqual(
            outcome.cleared.reduce(into: Set<UUID>()) { $0.formUnion($1) },
            Set(fixture.pendingOperationIDs)
        )
        let serverHeads = try await fixture.server.heads()
        let clientHeads = await fixture.client.heads()
        XCTAssertEqual(serverHeads, clientHeads)
        let state = await session.state
        guard case .connected = state else {
            return XCTFail("The session ended: \(state)")
        }
    }

    /// A server that acks its old heads forever never proves the edits. The
    /// session gives up after a fixed number of unproven acks in a row, and
    /// no ack clears an ID it did not prove.
    func testSessionCannotStallOnUnprovenAcknowledgements() async throws {
        let fixture = try await SharedPlanChainedEditFixture(
            bootstrapSecond: 1_780_000_000,
            serverBehavior: .forgetsEveryChange
        )
        let session = fixture.session()

        let outcome = await runSharedPlanLiveSession(
            session: session,
            server: fixture.server,
            pendingOperationIDs: fixture.pendingOperationIDs
        )

        XCTAssertEqual(outcome.error as? SharedPlanError, .syncProtocolViolation)
        XCTAssertEqual(
            outcome.unprovenAcknowledgements,
            SharedPlanSyncSession.maximumUnprovenAcknowledgements
        )
        XCTAssertEqual(outcome.pendingOperationIDs, fixture.pendingOperationIDs)
        XCTAssertTrue(outcome.cleared.allSatisfy(\.isEmpty))
        // The greeting, then one change frame per unproven ack and the one
        // whose ack ended the session.
        XCTAssertEqual(
            outcome.framesSent,
            SharedPlanSyncSession.maximumUnprovenAcknowledgements + 2
        )
        let state = await session.state
        XCTAssertEqual(state, .failed(code: "sync_protocol_violation", retryable: true))
    }
}
