import Foundation
import XCTest
@testable import ComiNavi

/// Runs the ordered client session against a server document until the
/// client holds every change the server has, and returns the server frames
/// the client applied, in order.
///
/// One request and one reply are not always enough. In its reply the server
/// leaves out any change that the client's Bloom filter reports as already
/// held. The filter is small, so about 1 change in 100 is a false positive.
/// Only on the next round does the client ask for that change by hash. Which
/// change is a false positive depends on the change hashes, and those depend
/// on random IDs and on the second the fixture was created. A test that
/// stops after one reply therefore fails about once in a hundred runs.
///
/// Call it after `receiveHello` and after `server.beginSyncSession`.
/// `firstServerSeq` is the sequence the session expects next.
func exchangeUntilClientHasServerChanges(
    session: SharedPlanSyncSession,
    client: SharedPlanAutomergeDocument,
    server: SharedPlanAutomergeDocument,
    planID: String,
    sessionID: UUID,
    firstServerSeq: UInt64,
    pendingOperationIDs: [UUID] = [],
    maximumRounds: Int = 8,
    file: StaticString = #filePath,
    line: UInt = #line
) async throws -> [SharedPlanServerSyncFrame] {
    var frames: [SharedPlanServerSyncFrame] = []
    for _ in 0..<maximumRounds {
        let serverHeads = await server.heads()
        let reachable = await client.acknowledgedHeadProof(
            serverHeads,
            causallyContain: serverHeads
        )
        if reachable == .contained { return frames }

        let generatedRequest = try await session.nextOutboundFrame(
            pendingOperationIDs: pendingOperationIDs
        )
        let request = try XCTUnwrap(
            generatedRequest,
            "The client stopped asking before it had the server's changes",
            file: file,
            line: line
        )
        try await server.receiveSyncMessage(
            sessionID: sessionID,
            message: try XCTUnwrap(Data(base64URLString: request.payload))
        )
        let generatedReply = try await server.generateSyncMessage(sessionID: sessionID)
        let reply = try XCTUnwrap(
            generatedReply,
            "The server had nothing to send the client",
            file: file,
            line: line
        )
        let frame = SharedPlanServerSyncFrame(
            v: 1,
            type: "sync",
            planID: planID,
            sessionID: sessionID,
            seq: firstServerSeq + UInt64(frames.count),
            frameID: UUID(),
            payload: reply.base64URLEncodedString
        )
        let applied = try await session.receiveServerFrame(frame)
        XCTAssertTrue(applied, file: file, line: line)
        frames.append(frame)
    }
    XCTFail(
        "The client did not get the server's changes in \(maximumRounds) rounds",
        file: file,
        line: line
    )
    return frames
}
