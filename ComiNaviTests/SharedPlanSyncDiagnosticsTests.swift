@testable import ComiNavi
import Foundation
import Sentry
import XCTest

@MainActor
final class SharedPlanSyncDiagnosticsTests: XCTestCase {
    func testCorrelatesRejectionAndOnlyReportsRecoveryAfterConfirmedEmptyQueue() async throws {
        var events: [Event] = []
        let monitor = SharedPlanSyncDiagnostics { events.append($0) }
        let plan = try await BoardPlan()
        let board = try await plan.document.boardSource()
        let entry = try XCTUnwrap(board.ledger.last)
        let pending = await plan.document.snapshot(pendingOperationIDs: [entry.operationID])
        let empty = await plan.document.snapshot(pendingOperationIDs: [])
        let failure = SharedPlanSyncFailure(server: .init(
            v: 1, type: "error", code: "invalid_plan_operation", message: "SECRET", retryable: false,
            details: .init(reason: "SECRET", supportCode: "SP-OP-302"),
            diagnosticID: String(repeating: "a", count: 32)
        ))
        for _ in 0..<4 {
            monitor.failed(failure, planID: board.planID, snapshot: pending, board: board)
        }
        monitor.repaired(planID: board.planID, action: .rebase)
        monitor.synchronized(planID: board.planID, snapshot: pending, board: board)
        XCTAssertEqual(events.count, 1)
        let event = try XCTUnwrap(events.first)
        event.extra = ["url": "SECRET"]
        event.tags?["plan"] = board.planID
        event.context?["plan_sync"]?["memo"] = "SECRET"
        event.context?["request"] = ["body": "SECRET"]
        let clean = SharedPlanSyncDiagnostics.scrub(event)
        let values = try XCTUnwrap(clean.context?["plan_sync"])
        XCTAssertEqual(values["server_event_id"] as? String, String(repeating: "a", count: 32))
        XCTAssertEqual(values["pending_types"] as? [String], [entry.type.rawValue])
        XCTAssertEqual(clean.tags?["support_code"], "SP-OP-302")
        XCTAssertNil(clean.tags?["plan"])
        XCTAssertNil(clean.context?["request"])
        XCTAssertNil(clean.extra)
        let serialized = String(describing: clean.serialize())
        for identifier in ["SECRET", board.planID, pending.actorID, entry.operationID.uuidString] {
            XCTAssertFalse(serialized.contains(identifier))
        }

        monitor.synchronized(planID: board.planID, snapshot: empty, board: board)
        monitor.synchronized(planID: board.planID, snapshot: empty, board: board)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last?.tags?["outcome"], "recovered")
        XCTAssertEqual(events.last?.context?["plan_sync"]?["incident"] as? String, values["incident"] as? String)
        XCTAssertEqual(events.last?.context?["plan_sync"]?["recovery"] as? String, "rebase")
        XCTAssertEqual(events.last?.context?["plan_sync"]?["consecutive_failures"] as? Int, 4)
    }

    func testNetworkNoiseIsQuietUnlessRepeatedOrEditsAreWaiting() async throws {
        let plan = try await BoardPlan()
        let empty = await plan.document.snapshot(pendingOperationIDs: [])
        let pending = await plan.document.snapshot(pendingOperationIDs: [UUID()])
        var events: [Event] = []
        let monitor = SharedPlanSyncDiagnostics { events.append($0) }
        let failure = SharedPlanSyncFailure(stage: .receive, error: URLError(.timedOut), retryable: true)
        for _ in 0..<2 {
            monitor.failed(failure, planID: empty.planID, snapshot: empty, board: nil)
        }
        monitor.failed(failure, planID: "not-open", snapshot: nil, board: nil)
        XCTAssertTrue(events.isEmpty)
        monitor.failed(failure, planID: empty.planID, snapshot: empty, board: nil)
        XCTAssertEqual(events.count, 1)
        monitor.reset()
        monitor.synchronized(planID: empty.planID, snapshot: empty, board: nil)
        XCTAssertEqual(events.count, 1)
        monitor.failed(failure, planID: empty.planID, snapshot: pending, board: nil)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last?.tags?["outcome"], "retrying")
        monitor.failed(failure, planID: "another-plan", snapshot: pending, board: nil)
        XCTAssertEqual(events.count, 3)
        XCTAssertNotEqual(events.last?.context?["plan_sync"]?["incident"] as? String,
                          events[1].context?["plan_sync"]?["incident"] as? String)
    }

    func testUnknownWireValuesNeverBecomeTagsOrIDs() {
        let failure = SharedPlanSyncFailure(server: .init(
            v: 1, type: "error", code: "SECRET", message: "SECRET", retryable: false,
            details: .init(reason: "SECRET", supportCode: "SP-OP-999"), diagnosticID: "SECRET"
        ))
        XCTAssertEqual(failure.code, "unknown_server_error")
        XCTAssertNil(failure.supportCode)
        XCTAssertNil(failure.serverEvent)
    }
}
