import Compression
import CryptoKit
import Foundation

/// A read-only decoder for the part of Automerge's binary change format that
/// shared-plan history validation needs.
///
/// automerge-swift exposes a change only as metadata plus encoded bytes. The
/// only way to learn what a change did was to apply it to a replay document,
/// and Automerge 0.7 applies every change as a batch that walks the touched
/// object and splices the whole op set. One change at a time, that replay is
/// quadratic in history length (about 8 s of CPU-bound work for a
/// 10,000-change plan). Reading the ops straight from the change bytes keeps
/// validation linear.
///
/// Format reference: automerge 0.7.2, `storage/change.rs`,
/// `storage/change/change_op_columns.rs`, and `columnar/encoding`.
struct SharedPlanChangeChunk {
    /// An Automerge operation ID with the actor written out, so IDs from
    /// changes with different actor tables compare directly.
    struct OperationID: Hashable {
        let counter: UInt64
        let actor: [UInt8]
    }

    /// One op of a change. `key` is nil for a list element key.
    struct Operation: Equatable {
        let id: OperationID
        let object: OperationID?
        let key: String?
        let insert: Bool
        let action: UInt64
        let predecessorCount: UInt64
    }

    enum DecodeError: Error {
        case malformed
    }

    static let makeMapAction: UInt64 = 0

    /// The largest body that a deflated change may inflate to. A real change
    /// arrives in a sync message of at most
    /// `maximumDecodedSyncMessageBytes` (1 MiB) or in a saved document of at
    /// most `maximumSavedDocumentBytes` (1.5 MB), so 16 MiB leaves more than
    /// 10 times the headroom. A ratio limit is not used: DEFLATE reaches
    /// about 1032:1, and a long repeated text value in a real change can
    /// compress by more than 64:1.
    static let maximumInflatedBodyBytes = 16 * 1_024 * 1_024

    /// The largest op count that one change may declare. A run-length column
    /// can declare billions of ops in a few bytes. A real change holds one
    /// semantic operation, whose payload is at most
    /// `maximumRetainedOperationPayloadUTF8Bytes` (512 KiB, one op per
    /// character at most), plus at most a 64 KiB memo splice. 2^21 ops leaves
    /// more than 3 times the headroom.
    static let maximumOperationsPerChange = 1 << 21

    /// Lowercase hex, the same spelling as `ChangeHash.debugDescription`.
    let hash: String
    let dependencies: [String]
    let actor: [UInt8]
    let startOp: UInt64
    let message: String?
    /// Index 0 is the change's own actor, as in Automerge's encoding.
    let actors: [[UInt8]]
    /// Where this chunk is in the data that `decodeSequence` read.
    let encodedRange: Range<Int>

    private let body: [UInt8]
    private let columns: [Int: Range<Int>]

    /// Decodes every chunk in `Document.encodeChangesSince(heads:)` output.
    static func decodeSequence(_ data: Data) throws -> [SharedPlanChangeChunk] {
        // Offsets start at zero here, also when `data` is a slice.
        let bytes = [UInt8](data)
        var chunks: [SharedPlanChangeChunk] = []
        var offset = 0
        while offset < bytes.count {
            chunks.append(try decodeChunk(bytes, offset: &offset))
        }
        return chunks
    }

    /// Returns the ops of this change whose object is `object`, in op order.
    func operations(on object: OperationID) throws -> [Operation] {
        try decodeOperations { $0 == object }
    }

    /// Returns every op of this change, in op order.
    func allOperations() throws -> [Operation] {
        try decodeOperations { _ in true }
    }

    // MARK: - Chunk

    private static let magic: [UInt8] = [0x85, 0x6F, 0x4A, 0x83]
    private static let changeChunkType: UInt8 = 1
    private static let compressedChunkType: UInt8 = 2

    private static func decodeChunk(
        _ bytes: [UInt8],
        offset: inout Int
    ) throws -> SharedPlanChangeChunk {
        let start = offset
        guard bytes.count - offset >= 9,
              Array(bytes[offset..<(offset + 4)]) == magic
        else { throw DecodeError.malformed }
        let checksum = Array(bytes[(offset + 4)..<(offset + 8)])
        let chunkType = bytes[offset + 8]
        var reader = ByteReader(bytes: bytes, position: offset + 9, end: bytes.count)
        let length = try reader.readUnsignedInt()
        let dataStart = reader.position
        guard dataStart + length <= bytes.count else { throw DecodeError.malformed }
        let stored = Array(bytes[dataStart..<(dataStart + length)])
        offset = dataStart + length

        let body: [UInt8]
        switch chunkType {
        case changeChunkType:
            body = stored
        case compressedChunkType:
            // A compressed change deflates only the body. Its hash is the
            // hash of the uncompressed change chunk.
            body = try inflate(stored)
        default:
            throw DecodeError.malformed
        }

        var hasher = SHA256()
        var prefix: [UInt8] = [changeChunkType]
        appendUnsignedLEB128(UInt64(body.count), to: &prefix)
        hasher.update(data: prefix)
        hasher.update(data: body)
        let digest = Array(hasher.finalize())
        guard Array(digest.prefix(4)) == checksum else { throw DecodeError.malformed }

        return try SharedPlanChangeChunk(
            body: body,
            hash: hex(digest),
            encodedRange: start..<offset
        )
    }

    private init(body: [UInt8], hash: String, encodedRange: Range<Int>) throws {
        var reader = ByteReader(bytes: body, position: 0, end: body.count)
        let dependencyCount = try reader.readUnsignedInt()
        // Each dependency is a 32-byte hash, so the remaining bytes bound the
        // count before any allocation.
        guard dependencyCount <= reader.remaining / 32 else { throw DecodeError.malformed }
        var dependencies: [String] = []
        dependencies.reserveCapacity(dependencyCount)
        for _ in 0..<dependencyCount {
            dependencies.append(Self.hex(try reader.readBytes(32)))
        }
        let actor = try reader.readBytes(try reader.readUnsignedInt())
        _ = try reader.readUnsigned() // seq
        let startOp = try reader.readUnsigned()
        guard startOp > 0 else { throw DecodeError.malformed }
        _ = try reader.readSigned() // timestamp
        let messageBytes = try reader.readBytes(try reader.readUnsignedInt())
        guard let message = String(bytes: messageBytes, encoding: .utf8) else {
            throw DecodeError.malformed
        }
        let otherActorCount = try reader.readUnsignedInt()
        var actors = [actor]
        // Each entry needs at least one byte; never reserve past the input.
        actors.reserveCapacity(min(otherActorCount, reader.remaining) + 1)
        for _ in 0..<otherActorCount {
            actors.append(try reader.readBytes(try reader.readUnsignedInt()))
        }

        let columnCount = try reader.readUnsignedInt()
        var specs: [(spec: UInt64, length: Int)] = []
        specs.reserveCapacity(min(columnCount, reader.remaining))
        for _ in 0..<columnCount {
            let spec = try reader.readUnsigned()
            let length = try reader.readUnsignedInt()
            specs.append((spec, length))
        }
        var columns: [Int: Range<Int>] = [:]
        var position = reader.position
        for (spec, length) in specs {
            // Change chunks never deflate single columns (bit 3).
            guard spec & 0b1000 == 0,
                  length <= body.count - position
            else { throw DecodeError.malformed }
            guard let normalized = Int(exactly: spec),
                  columns[normalized] == nil
            else { throw DecodeError.malformed }
            columns[normalized] = position..<(position + length)
            position += length
        }

        self.hash = hash
        self.encodedRange = encodedRange
        self.dependencies = dependencies
        self.actor = actor
        self.startOp = startOp
        self.message = message.isEmpty ? nil : message
        self.actors = actors
        self.body = body
        self.columns = columns
    }

    // MARK: - Op columns

    /// Column specs are `(column id << 4) | column type`.
    private enum Column {
        static let objectActor = 0 << 4 | 1
        static let objectCounter = 0 << 4 | 2
        static let keyActor = 1 << 4 | 1
        static let keyCounter = 1 << 4 | 3
        static let keyString = 1 << 4 | 5
        static let insert = 3 << 4 | 4
        static let action = 4 << 4 | 2
        static let predecessorGroup = 7 << 4 | 0
    }

    private func decoder(_ column: Int) -> ByteReader {
        let range = columns[column] ?? 0..<0
        return ByteReader(bytes: body, position: range.lowerBound, end: range.upperBound)
    }

    private func decodeOperations(
        where matches: (OperationID?) -> Bool
    ) throws -> [Operation] {
        // Every op has an action, so the action column sets the op count.
        var actions = RunLengthColumn(reader: decoder(Column.action), kind: .unsigned)
        var actionValues: [UInt64] = []
        while let value = try actions.next() {
            guard let value,
                  actionValues.count < Self.maximumOperationsPerChange
            else { throw DecodeError.malformed }
            actionValues.append(value)
        }

        var objectActors = RunLengthColumn(reader: decoder(Column.objectActor), kind: .unsigned)
        var objectCounters = RunLengthColumn(reader: decoder(Column.objectCounter), kind: .unsigned)
        var keyActors = RunLengthColumn(reader: decoder(Column.keyActor), kind: .unsigned)
        var keyCounters = DeltaColumn(reader: decoder(Column.keyCounter))
        var keyStrings = RunLengthColumn(reader: decoder(Column.keyString), kind: .string)
        var inserts = BooleanColumn(reader: decoder(Column.insert))
        var predecessors = RunLengthColumn(
            reader: decoder(Column.predecessorGroup),
            kind: .unsigned
        )

        var result: [Operation] = []
        for (index, action) in actionValues.enumerated() {
            // A missing or exhausted column means null (or false) for the
            // remaining ops, which is how Automerge reads short columns.
            let objectActor = try objectActors.next() ?? nil
            let objectCounter = try objectCounters.next() ?? nil
            _ = try keyActors.next()
            _ = try keyCounters.next()
            let key = try keyStrings.nextString()
            let insert = try inserts.next() ?? false
            let predecessorCount = (try predecessors.next() ?? nil) ?? 0

            let object: OperationID?
            switch (objectActor, objectCounter) {
            case (nil, nil):
                object = nil
            case let (actorIndex?, counter?):
                guard let actorIndex = Int(exactly: actorIndex),
                      actorIndex < actors.count
                else { throw DecodeError.malformed }
                object = OperationID(counter: counter, actor: actors[actorIndex])
            default:
                throw DecodeError.malformed
            }
            guard matches(object) else { continue }
            let (counter, overflow) = startOp.addingReportingOverflow(UInt64(index))
            guard !overflow else { throw DecodeError.malformed }
            result.append(Operation(
                id: OperationID(counter: counter, actor: actor),
                object: object,
                key: key,
                insert: insert,
                action: action,
                predecessorCount: predecessorCount
            ))
        }
        return result
    }

    // MARK: - Encodings

    private struct ByteReader {
        let bytes: [UInt8]
        var position: Int
        let end: Int

        var isAtEnd: Bool { position >= end }
        var remaining: Int { max(0, end - position) }

        mutating func readUnsigned() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard position < end, shift < 64 else { throw DecodeError.malformed }
                let byte = bytes[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
        }

        mutating func readSigned() throws -> Int64 {
            var result: Int64 = 0
            var shift: Int64 = 0
            while true {
                guard position < end, shift < 64 else { throw DecodeError.malformed }
                let byte = bytes[position]
                position += 1
                result |= Int64(byte & 0x7F) << shift
                shift += 7
                if byte & 0x80 == 0 {
                    if shift < 64, byte & 0x40 != 0 {
                        result |= -1 << shift
                    }
                    return result
                }
            }
        }

        mutating func readUnsignedInt() throws -> Int {
            let value = try readUnsigned()
            guard value <= UInt64(Int32.max), let result = Int(exactly: value) else {
                throw DecodeError.malformed
            }
            return result
        }

        mutating func readBytes(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= end - position else { throw DecodeError.malformed }
            defer { position += count }
            return Array(bytes[position..<(position + count)])
        }
    }

    /// Automerge's run-length encoding: a signed count, then one value for a
    /// repeated run (count > 0), |count| literal values (count < 0), or an
    /// unsigned null count (count == 0).
    private struct RunLengthColumn {
        enum Kind {
            case unsigned
            case signed
            case string
        }

        var reader: ByteReader
        let kind: Kind
        private var remaining: UInt64 = 0
        private var literal = false
        private var repeated: UInt64?
        private var repeatedString: String?

        init(reader: ByteReader, kind: Kind) {
            self.reader = reader
            self.kind = kind
        }

        /// Returns nil at the end of the column, `.some(nil)` for a null.
        mutating func next() throws -> UInt64?? {
            guard try advance() else { return nil }
            if literal { return .some(try readValue()) }
            return .some(repeated)
        }

        mutating func nextString() throws -> String? {
            guard try advance() else { return nil }
            if literal { return try readString() }
            return repeatedString
        }

        private mutating func advance() throws -> Bool {
            while remaining == 0 {
                if reader.isAtEnd { return false }
                let count = try reader.readSigned()
                if count > 0 {
                    remaining = UInt64(count)
                    literal = false
                    if kind == .string {
                        repeatedString = try readString()
                    } else {
                        repeated = try readValue()
                    }
                } else if count < 0 {
                    guard count != .min else { throw DecodeError.malformed }
                    remaining = UInt64(-count)
                    literal = true
                } else {
                    remaining = try reader.readUnsigned()
                    literal = false
                    repeated = nil
                    repeatedString = nil
                }
            }
            remaining -= 1
            return true
        }

        private mutating func readValue() throws -> UInt64 {
            switch kind {
            case .unsigned:
                return try reader.readUnsigned()
            case .signed:
                return UInt64(bitPattern: try reader.readSigned())
            case .string:
                throw DecodeError.malformed
            }
        }

        private mutating func readString() throws -> String {
            let bytes = try reader.readBytes(try reader.readUnsignedInt())
            guard let string = String(bytes: bytes, encoding: .utf8) else {
                throw DecodeError.malformed
            }
            return string
        }
    }

    /// Run-length encoded signed deltas from zero.
    private struct DeltaColumn {
        private var deltas: RunLengthColumn
        private var value: Int64 = 0

        init(reader: ByteReader) {
            deltas = RunLengthColumn(reader: reader, kind: .signed)
        }

        mutating func next() throws -> Int64?? {
            guard let delta = try deltas.next() else { return nil }
            guard let delta else { return .some(nil) }
            value = value &+ Int64(bitPattern: delta)
            return .some(value)
        }
    }

    /// Alternating run lengths of false and true values, false first.
    private struct BooleanColumn {
        var reader: ByteReader
        private var remaining: UInt64 = 0
        private var value = true

        init(reader: ByteReader) {
            self.reader = reader
        }

        mutating func next() throws -> Bool? {
            while remaining == 0 {
                if reader.isAtEnd { return nil }
                remaining = try reader.readUnsigned()
                value.toggle()
            }
            remaining -= 1
            return value
        }
    }

    // MARK: - Helpers

    /// Inflates a raw DEFLATE stream, and stops with an error as soon as the
    /// output passes `maximumInflatedBodyBytes`.
    private static func inflate(_ stored: [UInt8]) throws -> [UInt8] {
        var output: [UInt8] = []
        let filter = try OutputFilter(.decompress, using: .zlib) { data in
            guard let data else { return }
            guard data.count <= maximumInflatedBodyBytes - output.count else {
                throw DecodeError.malformed
            }
            output.append(contentsOf: data)
        }
        do {
            try filter.write(stored)
            try filter.finalize()
        } catch {
            throw DecodeError.malformed
        }
        guard !output.isEmpty else { throw DecodeError.malformed }
        return output
    }

    private static func appendUnsignedLEB128(_ value: UInt64, to bytes: inout [UInt8]) {
        var value = value
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value != 0
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        var characters: [UInt8] = []
        characters.reserveCapacity(64)
        for byte in bytes {
            characters.append(hexDigits[Int(byte >> 4)])
            characters.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: characters, as: UTF8.self)
    }

    /// Reads the operation ID that automerge-swift 0.7 serializes into a
    /// non-root `ObjId`: a tag byte, the length-prefixed actor, the actor's
    /// table index, and the op counter (automerge `ExId::to_bytes`).
    ///
    /// automerge-swift keeps `ObjId.bytes` internal, so this parses the hex
    /// in `debugDescription`. That text is not a stable API.
    /// `SharedPlanChangeChunkTests` guards the format; check the format
    /// again before any automerge-swift update.
    static func operationID(ofObjectDescription description: String) -> OperationID? {
        let prefix = "ObjId("
        guard description.hasPrefix(prefix), description.hasSuffix(")") else { return nil }
        let hexDigits = Array(description.utf8.dropFirst(prefix.count).dropLast())
        guard hexDigits.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hexDigits.count / 2)
        var index = 0
        while index < hexDigits.count {
            guard let high = nibble(hexDigits[index]),
                  let low = nibble(hexDigits[index + 1])
            else { return nil }
            bytes.append(high << 4 | low)
            index += 2
        }
        guard bytes.first == 0x10 else { return nil }
        var reader = ByteReader(bytes: bytes, position: 1, end: bytes.count)
        guard let actorLength = try? reader.readUnsignedInt(),
              let actor = try? reader.readBytes(actorLength),
              (try? reader.readUnsigned()) != nil,
              let counter = try? reader.readUnsigned(),
              reader.isAtEnd
        else { return nil }
        return OperationID(counter: counter, actor: actor)
    }

    private static func nibble(_ character: UInt8) -> UInt8? {
        switch character {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): character - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): character - UInt8(ascii: "a") + 10
        default: nil
        }
    }
}
