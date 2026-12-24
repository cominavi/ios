import Foundation
import XCTest
@testable import ComiNavi

/// Two devices that edit in turn write changes that depend on the peer's
/// change and also on their own previous change. `Document.forkAt(heads:)` of
/// automerge-swift 0.7.2 fails at one point or more of almost every such
/// history, with a Swift error or a Rust panic. Which points fail depends on
/// the change hashes, so each test uses several fresh histories.
final class SharedPlanTurnTakingHistoryTests: XCTestCase {
    private static let trials = 8
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    func testEveryHistoricalPointCanBeCopied() async throws {
        for _ in 0..<Self.trials {
            let (document, _) = try await turnTakingPair()
            let records = try await document.operationRecords()
            var changesWithTwoDependencies = 0
            for record in records {
                let hash = try XCTUnwrap(record.changeHash)
                let dependencies = try await document.dependencies(of: record)
                if dependencies.count > 1 { changesWithTwoDependencies += 1 }

                let before = try await copy(of: document, at: dependencies)
                let upTo = try await copy(of: document, at: [hash])
                let operationsBefore = Set(try await before.operationRecords().map(\.id))
                let operationsUpTo = Set(try await upTo.operationRecords().map(\.id))
                XCTAssertFalse(operationsBefore.contains(record.id))
                XCTAssertEqual(operationsUpTo, operationsBefore.union([record.id]))
                let heads = await upTo.heads()
                XCTAssertEqual(heads, [hash])
            }
            XCTAssertGreaterThan(changesWithTwoDependencies, 0, "The history does not have the shape under test")
        }
    }

    /// Concurrent edits before the copied point, and a note long enough for
    /// Automerge to deflate its change.
    func testAPointAfterConcurrentEditsAndALongNoteCanBeCopied() async throws {
        for _ in 0..<Self.trials {
            let (document, key) = try await turnTakingPair()
            let peer = try SharedPlanAutomergeDocument(data: await document.save(), replicaID: UUID())
            let longNote = String(repeating: "新刊セット ", count: 400)
            _ = try await document.updateMemo(
                longNote, for: key, operationID: UUID(), actorUserID: "me", authoredAt: start
            )
            let otherKey = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 109, wcID: 43))
            try await peer.addCircle(otherKey, operationID: UUID(), actorUserID: "peer", authoredAt: start)
            try await document.merge(peer.save())
            let heads = await document.heads()
            XCTAssertEqual(heads.count, 2)
            let operations = await document.semanticOperationIDs()

            // A later change that the copy must not contain.
            _ = try await document.updateMemo(
                "later", for: key, operationID: UUID(), actorUserID: "me", authoredAt: start
            )
            let copied = try await copy(of: document, at: heads)
            let copiedHeads = await copied.heads()
            XCTAssertEqual(copiedHeads, heads)
            let copiedOperations = await copied.semanticOperationIDs()
            XCTAssertEqual(copiedOperations, operations)
            let copiedMemo = try await copied.memo(for: key)
            XCTAssertEqual(copiedMemo, longNote)
        }
    }

    func testAFailedSaveRollsBackAndTheDocumentStaysUsable() async throws {
        for _ in 0..<Self.trials {
            let (document, key) = try await turnTakingPair()
            let headsBefore = await document.heads()
            let memoBefore = try await document.memo(for: key)
            do {
                _ = try await document.performDurableMutation(
                    .replaceMemo("not saved", circle: key),
                    operationID: UUID(),
                    actorUserID: "me",
                    authoredAt: start,
                    pendingOperationIDs: [],
                    persist: { _, _ in throw SharedPlanError.persistenceFailed }
                )
                XCTFail("The save must fail")
            } catch {
                XCTAssertEqual(error as? SharedPlanError, .persistenceFailed)
            }
            try await assertUsable(document, key: key, heads: headsBefore, memo: memoBefore)
        }
    }

    func testARejectedEditRollsBackAndTheDocumentStaysUsable() async throws {
        for _ in 0..<Self.trials {
            let (document, key) = try await turnTakingPair()
            let headsBefore = await document.heads()
            let memoBefore = try await document.memo(for: key)
            let recorded = try await document.operationRecords()
            let usedID = try XCTUnwrap(recorded.first).id
            do {
                // The memo text is already written when the used ID stops the edit.
                _ = try await document.updateMemo(
                    "rejected", for: key, operationID: usedID, actorUserID: "me", authoredAt: start
                )
                XCTFail("A used operation ID must stop the edit")
            } catch {
                XCTAssertEqual(error as? SharedPlanError, .persistenceFailed)
            }
            try await assertUsable(document, key: key, heads: headsBefore, memo: memoBefore)
        }
    }

    /// The member was told that the edit failed, so nobody else may see it.
    /// The sync session reads the document in memory, not the saved one.
    func testAnEditWhoseSaveFailedIsNotSentByTheNextSync() async throws {
        for _ in 0..<Self.trials {
            let (document, key) = try await turnTakingPair()
            let memoBefore = try await document.memo(for: key)
            let server = try SharedPlanAutomergeDocument(data: await document.save(), replicaID: UUID())
            let operationsBefore = await server.semanticOperationIDs()
            _ = try? await document.performDurableMutation(
                .replaceMemo("not saved", circle: key),
                operationID: UUID(),
                actorUserID: "me",
                authoredAt: start,
                pendingOperationIDs: [],
                persist: { _, _ in throw SharedPlanError.persistenceFailed }
            )

            let sessionID = UUID()
            await document.beginSyncSession(id: sessionID)
            await server.beginSyncSession(id: sessionID)
            var isQuiet = false
            for _ in 0..<10 where !isQuiet {
                let sent = try await document.generateSyncMessage(sessionID: sessionID)
                if let sent { try await server.receiveSyncMessage(sessionID: sessionID, message: sent) }
                let answer = try await server.generateSyncMessage(sessionID: sessionID)
                if let answer { try await document.receiveSyncMessage(sessionID: sessionID, message: answer) }
                isQuiet = sent == nil && answer == nil
            }
            XCTAssertTrue(isQuiet, "The two documents must finish the sync")
            let memoOnServer = try await server.memo(for: key)
            XCTAssertEqual(memoOnServer, memoBefore)
            let operationsOnServer = await server.semanticOperationIDs()
            XCTAssertEqual(operationsOnServer, operationsBefore)
        }
    }

    // MARK: Support

    private func assertUsable(
        _ document: SharedPlanAutomergeDocument,
        key: SharedPlanCircleKey,
        heads: [String],
        memo: String?
    ) async throws {
        let headsAfter = await document.heads()
        XCTAssertEqual(headsAfter, heads)
        let actorAfter = await document.actorID()
        XCTAssertEqual(actorAfter, document.replicaID.uuidString.lowercased().replacingOccurrences(of: "-", with: ""))
        let memoAfter = try await document.memo(for: key)
        XCTAssertEqual(memoAfter, memo)
        let next = UUID()
        _ = try await document.updateMemo(
            "next", for: key, operationID: next, actorUserID: "me", authoredAt: start
        )
        let reloaded = try SharedPlanAutomergeDocument(data: await document.save(), replicaID: UUID())
        let memoReloaded = try await reloaded.memo(for: key)
        XCTAssertEqual(memoReloaded, "next")
        let operationIDs = await reloaded.semanticOperationIDs()
        XCTAssertTrue(operationIDs.contains(next))
    }

    private func copy(
        of document: SharedPlanAutomergeDocument,
        at heads: [String]
    ) async throws -> SharedPlanAutomergeDocument {
        try SharedPlanAutomergeDocument(data: await document.history(at: heads), replicaID: UUID())
    }

    /// Six turns after the circle is added. The returned document wrote the
    /// last turn, so its own next change has the shape under test too.
    private func turnTakingPair() async throws -> (SharedPlanAutomergeDocument, SharedPlanCircleKey) {
        let key = try XCTUnwrap(SharedPlanCircleKey(comiketNo: 109, wcID: 42))
        let first = try SharedPlanAutomergeDocument(
            fixturePlanID: UUID().uuidString.lowercased(), comiketNo: 109, replicaID: UUID()
        )
        try await first.addCircle(key, operationID: UUID(), actorUserID: "me", authoredAt: start)
        let second = try SharedPlanAutomergeDocument(data: await first.save(), replicaID: UUID())
        for turn in 0..<6 {
            let (writer, reader) = turn.isMultiple(of: 2) ? (second, first) : (first, second)
            _ = try await writer.updateMemo(
                "turn \(turn)", for: key, operationID: UUID(), actorUserID: "me", authoredAt: start
            )
            try await reader.merge(writer.save())
        }
        return (first, key)
    }
}
