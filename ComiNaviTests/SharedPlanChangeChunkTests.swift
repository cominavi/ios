@testable import ComiNavi
import Automerge
import CryptoKit
import Foundation
import XCTest

final class SharedPlanChangeChunkTests: XCTestCase {
    func testDecodesMetadataAndOperationsOfPlainAndCompressedChanges() throws {
        let document = Document(textEncoding: .unicodeScalar)
        document.actor = ActorId(uuid: Self.writerReplicaID)
        let operations = try document.putObject(obj: .ROOT, key: "operations", ty: .Map)
        try document.put(obj: .ROOT, key: "schemaVersion", value: .Int(1))
        document.commitWith(message: nil, timestamp: Date(timeIntervalSince1970: 1))

        let entry = try document.putObject(obj: operations, key: "first", ty: .Map)
        let text = try document.putObject(obj: entry, key: "note", ty: .Text)
        // Long enough that Automerge deflates the encoded change.
        try document.spliceText(
            obj: text,
            start: 0,
            delete: 0,
            value: String(repeating: "東西南北", count: 200)
        )
        document.commitWith(message: "second", timestamp: Date(timeIntervalSince1970: 2))

        try document.put(obj: operations, key: "first", value: .Int(7))
        document.commitWith(message: "third", timestamp: Date(timeIntervalSince1970: 3))

        let encoded = try document.encodeChangesSince(heads: [])
        XCTAssertTrue(chunkTypes(in: encoded).contains(2))
        let chunks = try SharedPlanChangeChunk.decodeSequence(encoded)
        let history = document.getHistory()
        XCTAssertEqual(chunks.map(\.hash), history.map(\.debugDescription))
        XCTAssertEqual(chunks.map(\.message), [nil, "second", "third"])
        XCTAssertEqual(chunks[0].dependencies, [])
        XCTAssertEqual(chunks[1].dependencies, [history[0].debugDescription])
        XCTAssertEqual(chunks[2].dependencies, [history[1].debugDescription])
        let actor = try XCTUnwrap(chunks.first?.actor)
        XCTAssertTrue(chunks.allSatisfy { $0.actor == actor })

        let rootOperations = try chunks[0].allOperations().filter { $0.object == nil }
        XCTAssertEqual(rootOperations.map(\.key), ["operations", "schemaVersion"])
        let operationsMap = rootOperations[0].id
        XCTAssertEqual(rootOperations[0].action, SharedPlanChangeChunk.makeMapAction)
        XCTAssertEqual(
            SharedPlanChangeChunk.operationID(
                ofObjectDescription: operations.debugDescription
            ),
            operationsMap
        )
        XCTAssertEqual(
            SharedPlanChangeChunk.operationID(ofObjectDescription: entry.debugDescription),
            OperationIDProbe.firstOperation(of: chunks[1])
        )

        let created = try chunks[1].operations(on: operationsMap)
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.key, "first")
        XCTAssertEqual(created.first?.action, SharedPlanChangeChunk.makeMapAction)
        XCTAssertEqual(created.first?.insert, false)
        XCTAssertEqual(created.first?.predecessorCount, 0)
        XCTAssertEqual(try chunks[1].allOperations().count, 2 + 800)
        let textOperations = try chunks[1].allOperations().filter {
            $0.object != nil && $0.object != operationsMap
                && $0.object != created.first?.id
        }
        XCTAssertEqual(textOperations.count, 800)
        XCTAssertTrue(textOperations.allSatisfy { $0.insert && $0.key == nil })

        let overwritten = try chunks[2].operations(on: operationsMap)
        XCTAssertEqual(overwritten.count, 1)
        XCTAssertEqual(overwritten.first?.key, "first")
        XCTAssertEqual(overwritten.first?.action, 1)
        XCTAssertEqual(overwritten.first?.predecessorCount, 1)
    }

    func testDecodesChangesSinceHeadsAndRejectsCorruption() throws {
        let document = Document(textEncoding: .unicodeScalar)
        document.actor = ActorId(uuid: Self.writerReplicaID)
        try document.put(obj: .ROOT, key: "a", value: .Int(1))
        document.commitWith(message: nil, timestamp: Date(timeIntervalSince1970: 1))
        let heads = document.heads()
        try document.put(obj: .ROOT, key: "b", value: .Int(2))
        document.commitWith(message: "later", timestamp: Date(timeIntervalSince1970: 2))

        let encoded = try document.encodeChangesSince(heads: heads)
        let chunks = try SharedPlanChangeChunk.decodeSequence(encoded)
        XCTAssertEqual(chunks.map(\.message), ["later"])
        XCTAssertEqual(chunks.map(\.hash), [document.getHistory()[1].debugDescription])

        var corrupted = encoded
        corrupted[corrupted.count - 1] ^= 0x01
        XCTAssertThrowsError(try SharedPlanChangeChunk.decodeSequence(corrupted))
        XCTAssertThrowsError(
            try SharedPlanChangeChunk.decodeSequence(encoded.dropLast())
        )
    }

    func testEncodedChangesKeepHistoryOrderAcrossConcurrentBranches() throws {
        // validateCanonicalBootstrap takes history zero from the decoded
        // list, so its order must equal getHistory() order.
        let base = Document(textEncoding: .unicodeScalar)
        base.actor = ActorId(uuid: Self.writerReplicaID)
        try base.put(obj: .ROOT, key: "seed", value: .Int(0))
        base.commitWith(message: nil, timestamp: Date(timeIntervalSince1970: 1))
        let actors = [
            "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "11111111-1111-4111-8111-111111111111",
            "77777777-7777-4777-8777-777777777777",
        ]
        let branches = try actors.map { actor -> Document in
            let branch = base.fork()
            branch.actor = ActorId(uuid: try XCTUnwrap(UUID(uuidString: actor)))
            for step in 0..<3 {
                try branch.put(obj: .ROOT, key: "\(actor)-\(step)", value: .Int(Int64(step)))
                branch.commitWith(
                    message: "\(actor)-\(step)",
                    timestamp: Date(timeIntervalSince1970: Double(10 + step))
                )
            }
            return branch
        }
        for branch in branches {
            try base.merge(other: branch)
        }
        try base.put(obj: .ROOT, key: "join", value: .Int(1))
        base.commitWith(message: "join", timestamp: Date(timeIntervalSince1970: 20))

        let decoded = try SharedPlanChangeChunk.decodeSequence(
            try base.encodeChangesSince(heads: [])
        )
        XCTAssertEqual(decoded.count, 11)
        XCTAssertEqual(decoded.map(\.hash), base.getHistory().map(\.debugDescription))
        XCTAssertNil(decoded.first?.message)
    }

    func testColumnSpecAboveIntMaxThrowsInsteadOfTrapping() {
        // 2^63 fits in UInt64 but not in Int, and has no deflate bit.
        let body = header() + unsigned(1) + unsigned(1 << 63) + unsigned(0)
        XCTAssertThrowsError(try SharedPlanChangeChunk.decodeSequence(chunk(body)))
    }

    func testCountsLargerThanTheInputThrowBeforeAllocation() {
        let maximumCount = UInt64(Int32.max)
        let bodies: [(String, [UInt8])] = [
            ("dependencies", unsigned(maximumCount) + [UInt8](repeating: 0, count: 31)),
            (
                "actors",
                unsigned(0) + unsigned(1) + [0x01] + unsigned(1) + unsigned(1)
                    + signed(0) + unsigned(0) + unsigned(maximumCount)
            ),
            ("columns", header() + unsigned(maximumCount) + [0x42]),
        ]
        for (label, body) in bodies {
            XCTAssertThrowsError(
                try SharedPlanChangeChunk.decodeSequence(chunk(body)),
                label
            )
        }
    }

    func testDeflatedChunkAboveTheInflateLimitThrows() throws {
        // A valid change body with zero-filled extra bytes. Automerge keeps
        // extra bytes, so only the inflate limit can reject the larger one.
        let limit = SharedPlanChangeChunk.maximumInflatedBodyBytes
        let prefix = header() + unsigned(0)
        let below = try deflatedChunk(prefix + [UInt8](repeating: 0, count: limit - prefix.count))
        XCTAssertEqual(try SharedPlanChangeChunk.decodeSequence(below).count, 1)

        let above = try deflatedChunk(prefix + [UInt8](repeating: 0, count: limit))
        XCTAssertLessThan(above.count, 1_024 * 1_024)
        XCTAssertThrowsError(try SharedPlanChangeChunk.decodeSequence(above))
    }

    func testRunLengthOpCountAboveTheLimitThrows() throws {
        let declared = UInt64(SharedPlanChangeChunk.maximumOperationsPerChange) + 1
        let actionColumn = signed(Int64(declared)) + unsigned(1)
        let body = header() + unsigned(1) + unsigned(Self.actionColumnSpec)
            + unsigned(UInt64(actionColumn.count)) + actionColumn
        let chunks = try SharedPlanChangeChunk.decodeSequence(chunk(body))
        XCTAssertThrowsError(try chunks[0].allOperations())
        XCTAssertEqual(try operations(count: 3, startOp: 1).count, 3)
    }

    func testOperationCounterOverflowThrowsInsteadOfTrapping() throws {
        XCTAssertEqual(try operations(count: 1, startOp: .max).first?.id.counter, .max)
        XCTAssertThrowsError(try operations(count: 2, startOp: .max))
    }

    private func operations(
        count: Int64,
        startOp: UInt64
    ) throws -> [SharedPlanChangeChunk.Operation] {
        let actionColumn = signed(count) + unsigned(1)
        let body = header(startOp: startOp) + unsigned(1)
            + unsigned(Self.actionColumnSpec)
            + unsigned(UInt64(actionColumn.count)) + actionColumn
        return try SharedPlanChangeChunk.decodeSequence(chunk(body))[0].allOperations()
    }

    /// Frames `body` as a deflated change chunk with a valid checksum.
    private func deflatedChunk(_ body: [UInt8]) throws -> Data {
        let plain = chunk(body)
        let deflated = [UInt8](try (Data(body) as NSData).compressed(using: .zlib) as Data)
        return Data([0x85, 0x6F, 0x4A, 0x83] + plain[4..<8] + [2])
            + Data(unsigned(UInt64(deflated.count)) + deflated)
    }

    /// The fields of a change body before its column metadata: no
    /// dependencies, a one-byte actor, seq 1, no message, no other actors.
    private func header(startOp: UInt64 = 1) -> [UInt8] {
        unsigned(0) + unsigned(1) + [0x01] + unsigned(1) + unsigned(startOp)
            + signed(0) + unsigned(0) + unsigned(0)
    }

    /// Frames `body` as a plain change chunk with a valid checksum.
    private func chunk(_ body: [UInt8]) -> Data {
        var hasher = SHA256()
        hasher.update(data: [1] + unsigned(UInt64(body.count)))
        hasher.update(data: body)
        let checksum = Array(hasher.finalize().prefix(4))
        return Data([0x85, 0x6F, 0x4A, 0x83] + checksum + [1] + unsigned(UInt64(body.count)) + body)
    }

    private func unsigned(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value != 0
        return bytes
    }

    private func signed(_ value: Int64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        while true {
            let byte = UInt8(value & 0x7F)
            value >>= 7
            let done = (value == 0 && byte & 0x40 == 0)
                || (value == -1 && byte & 0x40 != 0)
            bytes.append(done ? byte : byte | 0x80)
            if done { return bytes }
        }
    }

    /// Column 4 (action), type 2 (unsigned integer).
    private static let actionColumnSpec: UInt64 = 4 << 4 | 2

    private func chunkTypes(in data: Data) -> [UInt8] {
        let bytes = [UInt8](data)
        var types: [UInt8] = []
        var offset = 0
        while offset + 9 <= bytes.count {
            types.append(bytes[offset + 8])
            var position = offset + 9
            var length = 0
            var shift = 0
            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                length |= Int(byte & 0x7F) << shift
                shift += 7
                if byte & 0x80 == 0 { break }
            }
            offset = position + length
        }
        return types
    }

    private static let writerReplicaID = UUID(
        uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    )!
}

private enum OperationIDProbe {
    static func firstOperation(
        of chunk: SharedPlanChangeChunk
    ) -> SharedPlanChangeChunk.OperationID {
        SharedPlanChangeChunk.OperationID(counter: chunk.startOp, actor: chunk.actor)
    }
}
