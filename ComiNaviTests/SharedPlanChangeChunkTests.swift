@testable import ComiNavi
import Automerge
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
