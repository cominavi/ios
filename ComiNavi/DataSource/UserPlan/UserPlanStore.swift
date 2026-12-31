import Foundation
import GRDB

enum BookmarkColor: Int, CaseIterable, Codable, Identifiable, Sendable {
    case memoOnly = 0
    case orange
    case magenta
    case yellow
    case green
    case cyan
    case purple
    case blue
    case lime
    case red

    var id: Int { rawValue }

    static var selectableColors: [BookmarkColor] {
        allCases.filter { $0 != .memoOnly }
    }

    /// Circle.ms uses color zero for a memo without a checked/favorited circle.
    var isFavorite: Bool { self != .memoOnly }
}

enum BookmarkSyncState: String, Codable, Sendable {
    case synced
    case pendingUpsert
    case pendingDelete
    case quarantined
}

struct MapBookmark: Identifiable, Equatable, Sendable {
    var id: Int { publicCircleID }

    let eventNumber: Int
    let publicCircleID: Int
    let catalogCircleID: Int
    let updateID: Int?
    let day: Int
    let mapID: Int
    let tableID: CatalogMapTable.ID
    let subspace: Int
    var color: BookmarkColor
    var memo: String
    // Retained only so databases and sync payloads written by older builds remain readable.
    var modifiedAt: Date
    var syncState: BookmarkSyncState

    var isFavorite: Bool {
        color.isFavorite && syncState != .pendingDelete
    }
}

private actor UserPlanBookmarkUpdateBroker {
    private var revisionsByEventNumber: [Int: UInt64] = [:]
    private var continuationsByEventNumber:
        [Int: [UUID: AsyncStream<UInt64>.Continuation]] = [:]

    func updates(eventNumber: Int) -> AsyncStream<UInt64> {
        let continuationID = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuationsByEventNumber[eventNumber, default: [:]][continuationID] = continuation
            continuation.yield(revisionsByEventNumber[eventNumber, default: 0])
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeContinuation(
                        eventNumber: eventNumber,
                        continuationID: continuationID
                    )
                }
            }
        }
    }

    func publish(eventNumbers: Set<Int>) {
        for eventNumber in eventNumbers {
            revisionsByEventNumber[eventNumber, default: 0] &+= 1
            let revision = revisionsByEventNumber[eventNumber, default: 0]
            guard let continuations = continuationsByEventNumber[eventNumber] else { continue }
            for continuation in continuations.values {
                continuation.yield(revision)
            }
        }
    }

    private func removeContinuation(eventNumber: Int, continuationID: UUID) {
        continuationsByEventNumber[eventNumber]?[continuationID] = nil
        if continuationsByEventNumber[eventNumber]?.isEmpty == true {
            continuationsByEventNumber[eventNumber] = nil
        }
    }
}

struct FollowingImportState: Equatable, Sendable {
    let eventNumber: Int
    let twitterUserName: String
    let importedAt: Date
    let nextAllowedAt: Date
    let followingCount: Int
    let matchedCircleCount: Int
}

struct ImportedCircleSource: Equatable, Hashable, Sendable {
    let eventNumber: Int
    let publicCircleID: Int
    let twitterUserID: String
    let twitterUserName: String
    let twitterDisplayName: String
    let profilePictureURL: URL?
    let firstImportedAt: Date
    let lastSeenAt: Date
}

protocol UserPlanStoring: Sendable {
    func bookmarkUpdates(eventNumber: Int) async -> AsyncStream<UInt64>
    func bookmark(eventNumber: Int, publicCircleID: Int) async throws -> MapBookmark?
    func bookmarks(eventNumber: Int, day: Int, mapID: Int) async throws -> [MapBookmark]
    func allBookmarks(eventNumber: Int) async throws -> [MapBookmark]
    func pendingChanges(eventNumber: Int) async throws -> [MapBookmark]
    func upsert(_ bookmark: MapBookmark) async throws
    func upsert(_ bookmarks: [MapBookmark]) async throws
    func remove(eventNumber: Int, publicCircleID: Int) async throws
    func pendingCanonicalFavoriteMutation(
        eventNumber: Int
    ) async throws -> PendingCanonicalFavoriteMutation?
    func savePendingCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws
    func acknowledgeCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws
    func discardCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws
    func quarantinedCanonicalFavoriteMutations(
        eventNumber: Int
    ) async throws -> [QuarantinedCanonicalFavoriteMutation]
    @discardableResult
    func quarantineCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation,
        code: String,
        message: String,
        affectedPublicCircleIDs: [Int],
        rejectedAt: Date
    ) async throws -> QuarantinedCanonicalFavoriteMutation
    func discardQuarantinedCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws
    func hasCompletedInitialCirclemsFavoriteImport(eventNumber: Int) async throws -> Bool
    @discardableResult
    func completeInitialCirclemsFavoriteImport(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        completedAt: Date
    ) async throws -> Int
    func hasCirclemsFavoriteImportBaseline(eventNumber: Int) async throws -> Bool
    func seenCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int>
    func removedCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int>
    func recordSeenCirclemsFavoriteIDs(
        eventNumber: Int,
        publicCircleIDs: Set<Int>
    ) async throws
    @discardableResult
    func mergeImportedCirclemsFavorites(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        seenPublicCircleIDs: Set<Int>,
        markInitialCompleted: Bool,
        recordedAt: Date
    ) async throws -> Int
    func followingImportState(eventNumber: Int) async throws -> FollowingImportState?
    func importedCircleSources(eventNumber: Int) async throws -> [ImportedCircleSource]
    func mergeFollowingImport(
        state: FollowingImportState,
        sources: [ImportedCircleSource]
    ) async throws
    /// Forgets the X search of `eventNumber`: its state and matched
    /// accounts. Favorites are not touched.
    func clearFollowingImport(eventNumber: Int) async throws
}

actor SQLiteUserPlanStore: UserPlanStoring {
    private let database: DatabasePool
    private let bookmarkUpdateBroker = UserPlanBookmarkUpdateBroker()

    init(path: String) throws {
        database = try DatabasePool(path: path)

        var migrator = DatabaseMigrator()
        migrator.registerMigration("create-user-plan") { database in
            try database.create(table: BookmarkRecord.databaseTableName) { table in
                table.column("eventNumber", .integer).notNull()
                table.column("publicCircleID", .integer).notNull()
                table.column("catalogCircleID", .integer).notNull()
                table.column("updateID", .integer)
                table.column("day", .integer).notNull()
                table.column("mapID", .integer).notNull()
                table.column("blockID", .integer).notNull()
                table.column("spaceNumber", .integer).notNull()
                table.column("subspace", .integer).notNull()
                table.column("color", .integer).notNull()
                table.column("memo", .text).notNull().defaults(to: "")
                table.column("routeOrder", .integer)
                table.column("modifiedAt", .datetime).notNull()
                table.column("syncState", .text).notNull()
                table.primaryKey(["eventNumber", "publicCircleID"])
            }
            try database.create(
                index: "bookmark_map",
                on: BookmarkRecord.databaseTableName,
                columns: ["eventNumber", "day", "mapID"]
            )
            try database.create(
                index: "bookmark_route",
                on: BookmarkRecord.databaseTableName,
                columns: ["eventNumber", "routeOrder"]
            )
        }
        migrator.registerMigration("create-following-import-cache") { database in
            try database.create(table: FollowingImportStateRecord.databaseTableName) { table in
                table.column("eventNumber", .integer).primaryKey()
                table.column("twitterUserName", .text).notNull()
                table.column("importedAt", .datetime).notNull()
                table.column("nextAllowedAt", .datetime).notNull()
                table.column("followingCount", .integer).notNull()
                table.column("matchedCircleCount", .integer).notNull()
            }
            try database.create(table: ImportedCircleSourceRecord.databaseTableName) { table in
                table.column("eventNumber", .integer).notNull()
                table.column("publicCircleID", .integer).notNull()
                table.column("twitterUserID", .text).notNull()
                table.column("twitterUserName", .text).notNull()
                table.column("twitterDisplayName", .text).notNull()
                table.column("profilePictureURL", .text)
                table.column("firstImportedAt", .datetime).notNull()
                table.column("lastSeenAt", .datetime).notNull()
                table.primaryKey(["eventNumber", "publicCircleID", "twitterUserID"])
            }
            try database.create(
                index: "imported_circle_event",
                on: ImportedCircleSourceRecord.databaseTableName,
                columns: ["eventNumber", "publicCircleID"]
            )
        }
        migrator.registerMigration("retire-route-order") { database in
            try database.execute(sql: "DROP INDEX IF EXISTS bookmark_route")
            try database.execute(sql: "ALTER TABLE bookmark DROP COLUMN routeOrder")
        }
        migrator.registerMigration("create-canonical-favorite-outbox") { database in
            try database.create(table: CanonicalFavoriteMutationRecord.databaseTableName) { table in
                table.column("eventNumber", .integer).primaryKey()
                table.column("mutationID", .text).notNull()
                table.column("baseRevision", .integer).notNull()
                table.column("favorites", .blob).notNull()
            }
        }
        migrator.registerMigration("create-canonical-favorite-quarantine") { database in
            try database.create(table: CanonicalFavoriteQuarantineRecord.databaseTableName) {
                table in
                table.column("eventNumber", .integer).notNull()
                table.column("mutationID", .text).notNull()
                table.column("baseRevision", .integer).notNull()
                table.column("favorites", .blob).notNull()
                table.column("code", .text).notNull()
                table.column("message", .text).notNull()
                table.column("affectedPublicCircleIDs", .blob).notNull()
                table.column("rejectedAt", .datetime).notNull()
                table.primaryKey(["eventNumber", "mutationID"])
            }
        }
        migrator.registerMigration("track-initial-circlems-favorite-import") { database in
            try database.create(
                table: CirclemsFavoriteImportCompletionRecord.databaseTableName
            ) { table in
                table.column("eventNumber", .integer).primaryKey()
                table.column("completedAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("track-seen-circlems-favorites") { database in
            try database.create(
                table: CirclemsFavoriteImportSeenRecord.databaseTableName
            ) { table in
                table.column("eventNumber", .integer).notNull()
                table.column("publicCircleID", .integer).notNull()
                table.primaryKey(["eventNumber", "publicCircleID"])
            }
            try database.create(
                table: CirclemsFavoriteLocalRemovalRecord.databaseTableName
            ) { table in
                table.column("eventNumber", .integer).notNull()
                table.column("publicCircleID", .integer).notNull()
                table.primaryKey(["eventNumber", "publicCircleID"])
            }
            try database.create(
                table: CirclemsFavoriteImportBaselineRecord.databaseTableName
            ) { table in
                table.column("eventNumber", .integer).primaryKey()
                table.column("recordedAt", .datetime).notNull()
            }
        }
        try migrator.migrate(database)
    }

    func bookmarkUpdates(eventNumber: Int) async -> AsyncStream<UInt64> {
        await bookmarkUpdateBroker.updates(eventNumber: eventNumber)
    }

    func bookmark(eventNumber: Int, publicCircleID: Int) async throws -> MapBookmark? {
        try await database.read { database in
            try BookmarkRecord
                .filter(Column("eventNumber") == eventNumber)
                .filter(Column("publicCircleID") == publicCircleID)
                .fetchOne(database)?
                .bookmark
        }
    }

    func bookmarks(eventNumber: Int, day: Int, mapID: Int) async throws -> [MapBookmark] {
        try await database.read { database in
            try BookmarkRecord
                .filter(Column("eventNumber") == eventNumber)
                .filter(Column("day") == day)
                .filter(Column("mapID") == mapID)
                .filter(Column("syncState") != BookmarkSyncState.pendingDelete.rawValue)
                .order(Column("modifiedAt"))
                .fetchAll(database)
                .compactMap(\.bookmark)
        }
    }

    func upsert(_ bookmark: MapBookmark) async throws {
        try await database.write { database in
            let previous = try BookmarkRecord.fetchOne(
                database,
                key: ["eventNumber": bookmark.eventNumber, "publicCircleID": bookmark.publicCircleID]
            )?.bookmark
            try BookmarkRecord(bookmark).save(database)
            try Self.recordCirclemsImportTracking(for: bookmark, previous: previous, in: database)
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [bookmark.eventNumber])
    }

    func upsert(_ bookmarks: [MapBookmark]) async throws {
        try await database.write { database in
            for bookmark in bookmarks {
                let previous = try BookmarkRecord.fetchOne(
                    database,
                    key: ["eventNumber": bookmark.eventNumber, "publicCircleID": bookmark.publicCircleID]
                )?.bookmark
                try BookmarkRecord(bookmark).save(database)
                try Self.recordCirclemsImportTracking(for: bookmark, previous: previous, in: database)
            }
        }
        await bookmarkUpdateBroker.publish(eventNumbers: Set(bookmarks.map(\.eventNumber)))
    }

    func pendingChanges(eventNumber: Int) async throws -> [MapBookmark] {
        try await database.read { database in
            try BookmarkRecord
                .filter(Column("eventNumber") == eventNumber)
                .filter([
                    BookmarkSyncState.pendingUpsert.rawValue,
                    BookmarkSyncState.pendingDelete.rawValue,
                ].contains(Column("syncState")))
                .order(Column("modifiedAt"))
                .fetchAll(database)
                .compactMap(\.bookmark)
        }
    }

    func allBookmarks(eventNumber: Int) async throws -> [MapBookmark] {
        try await database.read { database in
            try BookmarkRecord
                .filter(Column("eventNumber") == eventNumber)
                .fetchAll(database)
                .compactMap(\.bookmark)
        }
    }

    func remove(eventNumber: Int, publicCircleID: Int) async throws {
        try await database.write { database in
            _ =
                try BookmarkRecord
                .filter(Column("eventNumber") == eventNumber)
                .filter(Column("publicCircleID") == publicCircleID)
                .deleteAll(database)
            if publicCircleID > 0 {
                try CirclemsFavoriteImportSeenRecord(
                    eventNumber: eventNumber,
                    publicCircleID: publicCircleID
                ).save(database)
                try CirclemsFavoriteLocalRemovalRecord(
                    eventNumber: eventNumber,
                    publicCircleID: publicCircleID
                ).save(database)
            }
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
    }

    func pendingCanonicalFavoriteMutation(
        eventNumber: Int
    ) async throws -> PendingCanonicalFavoriteMutation? {
        try await database.read { database in
            guard let record = try CanonicalFavoriteMutationRecord.fetchOne(
                database,
                key: eventNumber
            ) else { return nil }
            guard let mutation = record.mutation else {
                throw UserPlanStoreError.invalidPendingFavoriteMutation
            }
            return mutation
        }
    }

    func savePendingCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws {
        try await database.write { database in
            if let record = try CanonicalFavoriteMutationRecord.fetchOne(
                database,
                key: mutation.eventNumber
            ) {
                guard let existing = record.mutation else {
                    throw UserPlanStoreError.invalidPendingFavoriteMutation
                }
                guard existing == mutation else {
                    throw UserPlanStoreError.pendingFavoriteMutationConflict
                }
            }
            try CanonicalFavoriteMutationRecord(mutation).save(database)
        }
    }

    func acknowledgeCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws {
        try await database.write { database in
            guard let record = try CanonicalFavoriteMutationRecord.fetchOne(
                database,
                key: mutation.eventNumber
            ) else { throw UserPlanStoreError.pendingFavoriteMutationConflict }
            guard let stored = record.mutation else {
                throw UserPlanStoreError.invalidPendingFavoriteMutation
            }
            guard stored == mutation else {
                throw UserPlanStoreError.pendingFavoriteMutationConflict
            }

            _ = try CanonicalFavoriteMutationRecord
                .filter(Column("eventNumber") == mutation.eventNumber)
                .deleteAll(database)
            let acknowledged = Dictionary(
                uniqueKeysWithValues: mutation.favorites.map { ($0.publicCircleID, $0) }
            )
            let pending = try BookmarkRecord
                .filter(Column("eventNumber") == mutation.eventNumber)
                .filter(Column("syncState") != BookmarkSyncState.synced.rawValue)
                .fetchAll(database)
            for record in pending {
                guard var bookmark = record.bookmark else { continue }
                switch bookmark.syncState {
                case .pendingDelete where acknowledged[bookmark.publicCircleID] == nil:
                    _ = try BookmarkRecord
                        .filter(Column("eventNumber") == mutation.eventNumber)
                        .filter(Column("publicCircleID") == bookmark.publicCircleID)
                        .deleteAll(database)
                    if bookmark.publicCircleID > 0 {
                        try CirclemsFavoriteLocalRemovalRecord(
                            eventNumber: mutation.eventNumber,
                            publicCircleID: bookmark.publicCircleID
                        ).save(database)
                    }
                case .pendingUpsert:
                    if bookmark.color.isFavorite {
                        guard let favorite = acknowledged[bookmark.publicCircleID],
                              favorite.color == bookmark.color
                        else { continue }
                    } else {
                        guard acknowledged[bookmark.publicCircleID] == nil else { continue }
                    }
                    bookmark.syncState = .synced
                    bookmark.modifiedAt = Date()
                    try BookmarkRecord(bookmark).save(database)
                case .synced, .pendingDelete, .quarantined:
                    continue
                }
            }
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [mutation.eventNumber])
    }

    func discardCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws {
        try await database.write { database in
            guard let record = try CanonicalFavoriteMutationRecord.fetchOne(
                database,
                key: eventNumber
            ) else { return }
            guard record.mutationID == mutationID.uuidString.lowercased() else {
                throw UserPlanStoreError.pendingFavoriteMutationConflict
            }
            try record.delete(database)
        }
    }

    func quarantinedCanonicalFavoriteMutations(
        eventNumber: Int
    ) async throws -> [QuarantinedCanonicalFavoriteMutation] {
        try await database.read { database in
            try CanonicalFavoriteQuarantineRecord
                .filter(Column("eventNumber") == eventNumber)
                .order(Column("rejectedAt").desc)
                .fetchAll(database)
                .map { record in
                    guard let quarantine = record.quarantine else {
                        throw UserPlanStoreError.invalidPendingFavoriteMutation
                    }
                    return quarantine
                }
        }
    }

    @discardableResult
    func quarantineCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation,
        code: String,
        message: String,
        affectedPublicCircleIDs: [Int],
        rejectedAt: Date
    ) async throws -> QuarantinedCanonicalFavoriteMutation {
        let quarantine = try await database.write { database in
            guard let pending = try CanonicalFavoriteMutationRecord.fetchOne(
                database,
                key: mutation.eventNumber
            ), pending.mutation == mutation
            else { throw UserPlanStoreError.pendingFavoriteMutationConflict }

            let localPending = try BookmarkRecord
                .filter(Column("eventNumber") == mutation.eventNumber)
                .filter([
                    BookmarkSyncState.pendingUpsert.rawValue,
                    BookmarkSyncState.pendingDelete.rawValue,
                ].contains(Column("syncState")))
                .fetchAll(database)
            let pendingIDs = Set(localPending.map(\.publicCircleID))
            let requestedIDs = Set(affectedPublicCircleIDs.filter { $0 > 0 })
            let affected = (requestedIDs.isEmpty ? pendingIDs : requestedIDs.intersection(pendingIDs))
                .sorted()
            let quarantine = QuarantinedCanonicalFavoriteMutation(
                mutation: mutation,
                code: code,
                message: message,
                affectedPublicCircleIDs: affected,
                rejectedAt: rejectedAt
            )
            try CanonicalFavoriteQuarantineRecord(quarantine).save(database)
            try pending.delete(database)
            for record in localPending where affected.contains(record.publicCircleID) {
                guard var bookmark = record.bookmark else { continue }
                bookmark.syncState = .quarantined
                try BookmarkRecord(bookmark).save(database)
            }
            return quarantine
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [mutation.eventNumber])
        return quarantine
    }

    func discardQuarantinedCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws {
        try await database.write { database in
            let key: [String: DatabaseValueConvertible] = [
                "eventNumber": eventNumber,
                "mutationID": mutationID.uuidString.lowercased(),
            ]
            guard let record = try CanonicalFavoriteQuarantineRecord.fetchOne(
                database,
                key: key
            ) else { return }
            guard let quarantine = record.quarantine else {
                throw UserPlanStoreError.invalidPendingFavoriteMutation
            }
            for publicCircleID in quarantine.affectedPublicCircleIDs {
                _ = try BookmarkRecord
                    .filter(Column("eventNumber") == eventNumber)
                    .filter(Column("publicCircleID") == publicCircleID)
                    .filter(Column("syncState") == BookmarkSyncState.quarantined.rawValue)
                    .deleteAll(database)
            }
            try record.delete(database)
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
    }

    func hasCompletedInitialCirclemsFavoriteImport(eventNumber: Int) async throws -> Bool {
        try await database.read { database in
            try CirclemsFavoriteImportCompletionRecord.fetchOne(
                database,
                key: eventNumber
            ) != nil
        }
    }

    @discardableResult
    func completeInitialCirclemsFavoriteImport(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        completedAt: Date
    ) async throws -> Int {
        let importedCount = try await database.write { database in
            if try CirclemsFavoriteImportCompletionRecord.fetchOne(
                database,
                key: eventNumber
            ) != nil {
                return 0
            }

            var importedCount = 0
            for bookmark in bookmarks where bookmark.eventNumber == eventNumber {
                let key: [String: DatabaseValueConvertible] = [
                    "eventNumber": eventNumber,
                    "publicCircleID": bookmark.publicCircleID,
                ]
                guard try BookmarkRecord.fetchOne(database, key: key) == nil else { continue }
                try BookmarkRecord(bookmark).save(database)
                importedCount += 1
            }
            try CirclemsFavoriteImportCompletionRecord(
                eventNumber: eventNumber,
                completedAt: completedAt
            ).insert(database)
            return importedCount
        }
        if importedCount > 0 {
            await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
        }
        return importedCount
    }

    func hasCirclemsFavoriteImportBaseline(eventNumber: Int) async throws -> Bool {
        try await database.read { database in
            try CirclemsFavoriteImportBaselineRecord.fetchOne(
                database,
                key: eventNumber
            ) != nil
        }
    }

    func seenCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int> {
        try await database.read { database in
            let rows = try CirclemsFavoriteImportSeenRecord
                .filter(Column("eventNumber") == eventNumber)
                .fetchAll(database)
            return Set(rows.map(\.publicCircleID))
        }
    }

    func removedCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int> {
        try await database.read { database in
            let rows = try CirclemsFavoriteLocalRemovalRecord
                .filter(Column("eventNumber") == eventNumber)
                .fetchAll(database)
            return Set(rows.map(\.publicCircleID))
        }
    }

    func recordSeenCirclemsFavoriteIDs(
        eventNumber: Int,
        publicCircleIDs: Set<Int>
    ) async throws {
        let validIDs = publicCircleIDs.filter { $0 > 0 }
        guard !validIDs.isEmpty else { return }
        try await database.write { database in
            for publicCircleID in validIDs {
                try CirclemsFavoriteImportSeenRecord(
                    eventNumber: eventNumber,
                    publicCircleID: publicCircleID
                ).save(database)
            }
        }
    }

    private static func recordCirclemsImportTracking(
        for bookmark: MapBookmark,
        previous: MapBookmark?,
        in database: Database
    ) throws {
        guard bookmark.publicCircleID > 0 else { return }
        try CirclemsFavoriteImportSeenRecord(
            eventNumber: bookmark.eventNumber,
            publicCircleID: bookmark.publicCircleID
        ).save(database)
        let downgradedFavorite = bookmark.syncState == .pendingUpsert
            && !bookmark.color.isFavorite
            && (previous?.color.isFavorite == true)
        if bookmark.syncState == .pendingDelete || downgradedFavorite {
            try CirclemsFavoriteLocalRemovalRecord(
                eventNumber: bookmark.eventNumber,
                publicCircleID: bookmark.publicCircleID
            ).save(database)
        } else if bookmark.syncState == .pendingUpsert && bookmark.color.isFavorite {
            _ = try CirclemsFavoriteLocalRemovalRecord
                .filter(Column("eventNumber") == bookmark.eventNumber)
                .filter(Column("publicCircleID") == bookmark.publicCircleID)
                .deleteAll(database)
        }
    }

    @discardableResult
    func mergeImportedCirclemsFavorites(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        seenPublicCircleIDs: Set<Int>,
        markInitialCompleted: Bool,
        recordedAt: Date
    ) async throws -> Int {
        let changedCount = try await database.write { database in
            var changedCount = 0
            var allSeen = seenPublicCircleIDs
            for bookmark in bookmarks where bookmark.eventNumber == eventNumber {
                allSeen.insert(bookmark.publicCircleID)
                let key: [String: DatabaseValueConvertible] = [
                    "eventNumber": eventNumber,
                    "publicCircleID": bookmark.publicCircleID,
                ]
                if let existing = try BookmarkRecord.fetchOne(database, key: key)?.bookmark {
                    if existing.color == .memoOnly,
                       existing.syncState == .synced,
                       bookmark.color.isFavorite
                    {
                        var upgraded = bookmark
                        if !existing.memo.isEmpty {
                            upgraded.memo = existing.memo
                        }
                        upgraded.syncState = .pendingUpsert
                        try BookmarkRecord(upgraded).save(database)
                        changedCount += 1
                    }
                } else {
                    try BookmarkRecord(bookmark).save(database)
                    changedCount += 1
                }
            }
            for publicCircleID in allSeen where publicCircleID > 0 {
                try CirclemsFavoriteImportSeenRecord(
                    eventNumber: eventNumber,
                    publicCircleID: publicCircleID
                ).save(database)
            }
            try CirclemsFavoriteImportBaselineRecord(
                eventNumber: eventNumber,
                recordedAt: recordedAt
            ).save(database)
            if markInitialCompleted,
               try CirclemsFavoriteImportCompletionRecord.fetchOne(
                   database,
                   key: eventNumber
               ) == nil
            {
                try CirclemsFavoriteImportCompletionRecord(
                    eventNumber: eventNumber,
                    completedAt: recordedAt
                ).insert(database)
            }
            return changedCount
        }
        if changedCount > 0 {
            await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
        }
        return changedCount
    }

    func followingImportState(eventNumber: Int) async throws -> FollowingImportState? {
        try await database.read { database in
            try FollowingImportStateRecord.fetchOne(database, key: eventNumber)?.state
        }
    }

    func importedCircleSources(eventNumber: Int) async throws -> [ImportedCircleSource] {
        try await database.read { database in
            try ImportedCircleSourceRecord
                .filter(Column("eventNumber") == eventNumber)
                .order(Column("publicCircleID"), Column("twitterUserName").collating(.nocase))
                .fetchAll(database)
                .compactMap(\.source)
        }
    }

    func mergeFollowingImport(
        state: FollowingImportState,
        sources: [ImportedCircleSource]
    ) async throws {
        try await database.write { database in
            try FollowingImportStateRecord(state).save(database)
            for source in sources where source.eventNumber == state.eventNumber {
                let key: [String: DatabaseValueConvertible] = [
                    "eventNumber": source.eventNumber,
                    "publicCircleID": source.publicCircleID,
                    "twitterUserID": source.twitterUserID,
                ]
                let firstImportedAt =
                    try ImportedCircleSourceRecord
                    .fetchOne(database, key: key)?
                    .firstImportedAt ?? source.firstImportedAt
                try ImportedCircleSourceRecord(
                    source,
                    firstImportedAt: firstImportedAt
                ).save(database)
            }
        }
    }

    func clearFollowingImport(eventNumber: Int) async throws {
        try await database.write { database in
            _ = try FollowingImportStateRecord.deleteOne(database, key: eventNumber)
            _ = try ImportedCircleSourceRecord
                .filter(Column("eventNumber") == eventNumber)
                .deleteAll(database)
        }
    }
}

enum UserPlanStoreError: Error, Equatable, Sendable {
    case pendingFavoriteMutationConflict
    case invalidPendingFavoriteMutation
}

private struct CanonicalFavoriteMutationRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "canonicalFavoriteMutation"

    let eventNumber: Int
    let mutationID: String
    let baseRevision: Int
    let favorites: Data

    init(_ mutation: PendingCanonicalFavoriteMutation) throws {
        eventNumber = mutation.eventNumber
        mutationID = mutation.mutationID.uuidString.lowercased()
        baseRevision = mutation.baseRevision
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        favorites = try encoder.encode(mutation.favorites)
    }

    var mutation: PendingCanonicalFavoriteMutation? {
        guard let id = UUID(uuidString: mutationID),
              mutationID == id.uuidString.lowercased(),
              eventNumber > 0,
              baseRevision >= 0,
              let decoded = try? JSONDecoder().decode([CominaviFavorite].self, from: favorites),
              decoded.allSatisfy({ $0.publicCircleID > 0 })
        else { return nil }
        return PendingCanonicalFavoriteMutation(
            eventNumber: eventNumber,
            mutationID: id,
            baseRevision: baseRevision,
            favorites: decoded
        )
    }
}

private struct CanonicalFavoriteQuarantineRecord: Codable, FetchableRecord,
    PersistableRecord
{
    static let databaseTableName = "canonicalFavoriteMutationQuarantine"

    let eventNumber: Int
    let mutationID: String
    let baseRevision: Int
    let favorites: Data
    let code: String
    let message: String
    let affectedPublicCircleIDs: Data
    let rejectedAt: Date

    init(_ quarantine: QuarantinedCanonicalFavoriteMutation) throws {
        eventNumber = quarantine.mutation.eventNumber
        mutationID = quarantine.mutation.mutationID.uuidString.lowercased()
        baseRevision = quarantine.mutation.baseRevision
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        favorites = try encoder.encode(quarantine.mutation.favorites)
        code = quarantine.code
        message = quarantine.message
        affectedPublicCircleIDs = try encoder.encode(quarantine.affectedPublicCircleIDs)
        rejectedAt = quarantine.rejectedAt
    }

    var quarantine: QuarantinedCanonicalFavoriteMutation? {
        guard let id = UUID(uuidString: mutationID),
              mutationID == id.uuidString.lowercased(),
              eventNumber > 0,
              baseRevision >= 0,
              !code.isEmpty,
              let decodedFavorites = try? JSONDecoder().decode(
                  [CominaviFavorite].self,
                  from: favorites
              ),
              decodedFavorites.allSatisfy({ $0.publicCircleID > 0 }),
              let affected = try? JSONDecoder().decode(
                  [Int].self,
                  from: affectedPublicCircleIDs
              ),
              affected.allSatisfy({ $0 > 0 })
        else { return nil }
        return QuarantinedCanonicalFavoriteMutation(
            mutation: PendingCanonicalFavoriteMutation(
                eventNumber: eventNumber,
                mutationID: id,
                baseRevision: baseRevision,
                favorites: decodedFavorites
            ),
            code: code,
            message: message,
            affectedPublicCircleIDs: affected,
            rejectedAt: rejectedAt
        )
    }
}

private struct CirclemsFavoriteImportCompletionRecord: Codable, FetchableRecord,
    PersistableRecord
{
    static let databaseTableName = "circlemsFavoriteImportCompletion"

    let eventNumber: Int
    let completedAt: Date
}

private struct CirclemsFavoriteImportSeenRecord: Codable, FetchableRecord,
    PersistableRecord
{
    static let databaseTableName = "circlemsFavoriteImportSeen"

    let eventNumber: Int
    let publicCircleID: Int
}

private struct CirclemsFavoriteLocalRemovalRecord: Codable, FetchableRecord,
    PersistableRecord
{
    static let databaseTableName = "circlemsFavoriteLocalRemoval"

    let eventNumber: Int
    let publicCircleID: Int
}

private struct CirclemsFavoriteImportBaselineRecord: Codable, FetchableRecord,
    PersistableRecord
{
    static let databaseTableName = "circlemsFavoriteImportBaseline"

    let eventNumber: Int
    let recordedAt: Date
}

private struct BookmarkRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "bookmark"

    let eventNumber: Int
    let publicCircleID: Int
    let catalogCircleID: Int
    let updateID: Int?
    let day: Int
    let mapID: Int
    let blockID: Int
    let spaceNumber: Int
    let subspace: Int
    let color: Int
    let memo: String
    let modifiedAt: Date
    let syncState: String

    init(_ bookmark: MapBookmark) {
        eventNumber = bookmark.eventNumber
        publicCircleID = bookmark.publicCircleID
        catalogCircleID = bookmark.catalogCircleID
        updateID = bookmark.updateID
        day = bookmark.day
        mapID = bookmark.mapID
        blockID = bookmark.tableID.blockID
        spaceNumber = bookmark.tableID.spaceNumber
        subspace = bookmark.subspace
        color = bookmark.color.rawValue
        memo = bookmark.memo
        modifiedAt = bookmark.modifiedAt
        syncState = bookmark.syncState.rawValue
    }

    var bookmark: MapBookmark? {
        guard let color = BookmarkColor(rawValue: color),
            let syncState = BookmarkSyncState(rawValue: syncState)
        else {
            return nil
        }
        return MapBookmark(
            eventNumber: eventNumber,
            publicCircleID: publicCircleID,
            catalogCircleID: catalogCircleID,
            updateID: updateID,
            day: day,
            mapID: mapID,
            tableID: .init(blockID: blockID, spaceNumber: spaceNumber),
            subspace: subspace,
            color: color,
            memo: memo,
            modifiedAt: modifiedAt,
            syncState: syncState
        )
    }
}

private struct FollowingImportStateRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "followingImportState"

    let eventNumber: Int
    let twitterUserName: String
    let importedAt: Date
    let nextAllowedAt: Date
    let followingCount: Int
    let matchedCircleCount: Int

    init(_ state: FollowingImportState) {
        eventNumber = state.eventNumber
        twitterUserName = state.twitterUserName
        importedAt = state.importedAt
        nextAllowedAt = state.nextAllowedAt
        followingCount = state.followingCount
        matchedCircleCount = state.matchedCircleCount
    }

    var state: FollowingImportState {
        FollowingImportState(
            eventNumber: eventNumber,
            twitterUserName: twitterUserName,
            importedAt: importedAt,
            nextAllowedAt: nextAllowedAt,
            followingCount: followingCount,
            matchedCircleCount: matchedCircleCount
        )
    }
}

private struct ImportedCircleSourceRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "importedCircleSource"

    let eventNumber: Int
    let publicCircleID: Int
    let twitterUserID: String
    let twitterUserName: String
    let twitterDisplayName: String
    let profilePictureURL: String?
    let firstImportedAt: Date
    let lastSeenAt: Date

    init(_ source: ImportedCircleSource, firstImportedAt: Date? = nil) {
        eventNumber = source.eventNumber
        publicCircleID = source.publicCircleID
        twitterUserID = source.twitterUserID
        twitterUserName = source.twitterUserName
        twitterDisplayName = source.twitterDisplayName
        profilePictureURL = source.profilePictureURL?.absoluteString
        self.firstImportedAt = firstImportedAt ?? source.firstImportedAt
        lastSeenAt = source.lastSeenAt
    }

    var source: ImportedCircleSource? {
        let profileURL = profilePictureURL.flatMap(URL.init(string:))
        guard profilePictureURL == nil || profileURL != nil else { return nil }
        return ImportedCircleSource(
            eventNumber: eventNumber,
            publicCircleID: publicCircleID,
            twitterUserID: twitterUserID,
            twitterUserName: twitterUserName,
            twitterDisplayName: twitterDisplayName,
            profilePictureURL: profileURL,
            firstImportedAt: firstImportedAt,
            lastSeenAt: lastSeenAt
        )
    }
}

actor InMemoryUserPlanStore: UserPlanStoring {
    private let bookmarkUpdateBroker = UserPlanBookmarkUpdateBroker()
    private var storedBookmarks: [Int: MapBookmark] = [:]
    private var canonicalFavoriteMutations: [Int: PendingCanonicalFavoriteMutation] = [:]
    private var canonicalFavoriteQuarantines:
        [Int: [UUID: QuarantinedCanonicalFavoriteMutation]] = [:]
    private var followingStates: [Int: FollowingImportState] = [:]
    private var importedSources: [ImportedSourceKey: ImportedCircleSource] = [:]
    private var completedInitialCirclemsFavoriteImports: Set<Int> = []
    private var circlemsFavoriteImportBaselines: Set<Int> = []
    private var seenCirclemsFavoriteIDsByEvent: [Int: Set<Int>] = [:]
    private var removedCirclemsFavoriteIDsByEvent: [Int: Set<Int>] = [:]

    func bookmarkUpdates(eventNumber: Int) async -> AsyncStream<UInt64> {
        await bookmarkUpdateBroker.updates(eventNumber: eventNumber)
    }

    func bookmark(eventNumber: Int, publicCircleID: Int) async throws -> MapBookmark? {
        guard let bookmark = storedBookmarks[publicCircleID],
            bookmark.eventNumber == eventNumber
        else { return nil }
        return bookmark
    }

    func bookmarks(eventNumber: Int, day: Int, mapID: Int) async throws -> [MapBookmark] {
        storedBookmarks.values
            .filter { $0.eventNumber == eventNumber && $0.day == day && $0.mapID == mapID }
            .sorted { $0.modifiedAt < $1.modifiedAt }
    }

    func upsert(_ bookmark: MapBookmark) async throws {
        let previous = storedBookmarks[bookmark.publicCircleID]
        storedBookmarks[bookmark.publicCircleID] = bookmark
        recordCirclemsImportTracking(for: bookmark, previous: previous)
        await bookmarkUpdateBroker.publish(eventNumbers: [bookmark.eventNumber])
    }

    func upsert(_ bookmarks: [MapBookmark]) async throws {
        for bookmark in bookmarks {
            let previous = storedBookmarks[bookmark.publicCircleID]
            storedBookmarks[bookmark.publicCircleID] = bookmark
            recordCirclemsImportTracking(for: bookmark, previous: previous)
        }
        await bookmarkUpdateBroker.publish(eventNumbers: Set(bookmarks.map(\.eventNumber)))
    }

    private func recordCirclemsImportTracking(
        for bookmark: MapBookmark,
        previous: MapBookmark?
    ) {
        guard bookmark.publicCircleID > 0 else { return }
        seenCirclemsFavoriteIDsByEvent[bookmark.eventNumber, default: []].insert(
            bookmark.publicCircleID
        )
        let downgradedFavorite = bookmark.syncState == .pendingUpsert
            && !bookmark.color.isFavorite
            && (previous?.color.isFavorite == true)
        if bookmark.syncState == .pendingDelete || downgradedFavorite {
            removedCirclemsFavoriteIDsByEvent[bookmark.eventNumber, default: []].insert(
                bookmark.publicCircleID
            )
        } else if bookmark.syncState == .pendingUpsert && bookmark.color.isFavorite {
            removedCirclemsFavoriteIDsByEvent[bookmark.eventNumber]?.remove(
                bookmark.publicCircleID
            )
        }
    }

    func allBookmarks(eventNumber: Int) async throws -> [MapBookmark] {
        storedBookmarks.values.filter { $0.eventNumber == eventNumber }
    }

    func pendingChanges(eventNumber: Int) async throws -> [MapBookmark] {
        storedBookmarks.values
            .filter {
                $0.eventNumber == eventNumber
                    && ($0.syncState == .pendingUpsert || $0.syncState == .pendingDelete)
            }
            .sorted { $0.modifiedAt < $1.modifiedAt }
    }

    func remove(eventNumber: Int, publicCircleID: Int) async throws {
        storedBookmarks[publicCircleID] = nil
        if publicCircleID > 0 {
            seenCirclemsFavoriteIDsByEvent[eventNumber, default: []].insert(publicCircleID)
            removedCirclemsFavoriteIDsByEvent[eventNumber, default: []].insert(publicCircleID)
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
    }

    func pendingCanonicalFavoriteMutation(
        eventNumber: Int
    ) async throws -> PendingCanonicalFavoriteMutation? {
        canonicalFavoriteMutations[eventNumber]
    }

    func savePendingCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws {
        if let existing = canonicalFavoriteMutations[mutation.eventNumber],
           existing != mutation
        {
            throw UserPlanStoreError.pendingFavoriteMutationConflict
        }
        canonicalFavoriteMutations[mutation.eventNumber] = mutation
    }

    func acknowledgeCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation
    ) async throws {
        guard canonicalFavoriteMutations[mutation.eventNumber] == mutation else {
            throw UserPlanStoreError.pendingFavoriteMutationConflict
        }
        canonicalFavoriteMutations[mutation.eventNumber] = nil
        let acknowledged = Dictionary(
            uniqueKeysWithValues: mutation.favorites.map { ($0.publicCircleID, $0) }
        )
        for (publicCircleID, var bookmark) in storedBookmarks
        where bookmark.eventNumber == mutation.eventNumber && bookmark.syncState != .synced {
            switch bookmark.syncState {
            case .pendingDelete where acknowledged[publicCircleID] == nil:
                storedBookmarks[publicCircleID] = nil
                if publicCircleID > 0 {
                    removedCirclemsFavoriteIDsByEvent[mutation.eventNumber, default: []].insert(
                        publicCircleID
                    )
                }
            case .pendingUpsert:
                if bookmark.color.isFavorite {
                    guard acknowledged[publicCircleID]?.color == bookmark.color else { continue }
                } else {
                    guard acknowledged[publicCircleID] == nil else { continue }
                }
                bookmark.syncState = .synced
                bookmark.modifiedAt = Date()
                storedBookmarks[publicCircleID] = bookmark
            case .synced, .pendingDelete, .quarantined:
                continue
            }
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [mutation.eventNumber])
    }

    func discardCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws {
        guard let existing = canonicalFavoriteMutations[eventNumber] else { return }
        guard existing.mutationID == mutationID else {
            throw UserPlanStoreError.pendingFavoriteMutationConflict
        }
        canonicalFavoriteMutations[eventNumber] = nil
    }

    func quarantinedCanonicalFavoriteMutations(
        eventNumber: Int
    ) async throws -> [QuarantinedCanonicalFavoriteMutation] {
        (canonicalFavoriteQuarantines[eventNumber] ?? [:]).values.sorted {
            $0.rejectedAt > $1.rejectedAt
        }
    }

    @discardableResult
    func quarantineCanonicalFavoriteMutation(
        _ mutation: PendingCanonicalFavoriteMutation,
        code: String,
        message: String,
        affectedPublicCircleIDs: [Int],
        rejectedAt: Date
    ) async throws -> QuarantinedCanonicalFavoriteMutation {
        guard canonicalFavoriteMutations[mutation.eventNumber] == mutation else {
            throw UserPlanStoreError.pendingFavoriteMutationConflict
        }
        let pendingIDs: Set<Int> = Set(storedBookmarks.values.compactMap {
            bookmark -> Int? in
            guard bookmark.eventNumber == mutation.eventNumber,
                  bookmark.syncState == .pendingUpsert || bookmark.syncState == .pendingDelete
            else { return nil }
            return bookmark.publicCircleID
        })
        let requestedIDs = Set(affectedPublicCircleIDs.filter { $0 > 0 })
        let affected = (requestedIDs.isEmpty ? pendingIDs : requestedIDs.intersection(pendingIDs))
            .sorted()
        let quarantine = QuarantinedCanonicalFavoriteMutation(
            mutation: mutation,
            code: code,
            message: message,
            affectedPublicCircleIDs: affected,
            rejectedAt: rejectedAt
        )
        canonicalFavoriteMutations[mutation.eventNumber] = nil
        canonicalFavoriteQuarantines[mutation.eventNumber, default: [:]][mutation.mutationID] =
            quarantine
        for publicCircleID in affected {
            guard var bookmark = storedBookmarks[publicCircleID],
                  bookmark.eventNumber == mutation.eventNumber
            else { continue }
            bookmark.syncState = .quarantined
            storedBookmarks[publicCircleID] = bookmark
        }
        await bookmarkUpdateBroker.publish(eventNumbers: [mutation.eventNumber])
        return quarantine
    }

    func discardQuarantinedCanonicalFavoriteMutation(
        eventNumber: Int,
        mutationID: UUID
    ) async throws {
        guard let quarantine = canonicalFavoriteQuarantines[eventNumber]?[mutationID] else {
            return
        }
        for publicCircleID in quarantine.affectedPublicCircleIDs
        where storedBookmarks[publicCircleID]?.syncState == .quarantined {
            storedBookmarks[publicCircleID] = nil
        }
        canonicalFavoriteQuarantines[eventNumber]?[mutationID] = nil
        await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
    }

    func hasCompletedInitialCirclemsFavoriteImport(eventNumber: Int) async throws -> Bool {
        completedInitialCirclemsFavoriteImports.contains(eventNumber)
    }

    @discardableResult
    func completeInitialCirclemsFavoriteImport(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        completedAt: Date
    ) async throws -> Int {
        guard completedInitialCirclemsFavoriteImports.insert(eventNumber).inserted else {
            return 0
        }
        var importedCount = 0
        for bookmark in bookmarks
        where bookmark.eventNumber == eventNumber
            && storedBookmarks[bookmark.publicCircleID] == nil
        {
            storedBookmarks[bookmark.publicCircleID] = bookmark
            importedCount += 1
        }
        if importedCount > 0 {
            await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
        }
        return importedCount
    }

    func hasCirclemsFavoriteImportBaseline(eventNumber: Int) async throws -> Bool {
        circlemsFavoriteImportBaselines.contains(eventNumber)
    }

    func seenCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int> {
        seenCirclemsFavoriteIDsByEvent[eventNumber] ?? []
    }

    func removedCirclemsFavoriteIDs(eventNumber: Int) async throws -> Set<Int> {
        removedCirclemsFavoriteIDsByEvent[eventNumber] ?? []
    }

    func recordSeenCirclemsFavoriteIDs(
        eventNumber: Int,
        publicCircleIDs: Set<Int>
    ) async throws {
        let validIDs = publicCircleIDs.filter { $0 > 0 }
        guard !validIDs.isEmpty else { return }
        seenCirclemsFavoriteIDsByEvent[eventNumber, default: []].formUnion(validIDs)
    }

    @discardableResult
    func mergeImportedCirclemsFavorites(
        eventNumber: Int,
        bookmarks: [MapBookmark],
        seenPublicCircleIDs: Set<Int>,
        markInitialCompleted: Bool,
        recordedAt: Date
    ) async throws -> Int {
        var changedCount = 0
        var allSeen = seenPublicCircleIDs.filter { $0 > 0 }
        for bookmark in bookmarks where bookmark.eventNumber == eventNumber {
            if bookmark.publicCircleID > 0 {
                allSeen.insert(bookmark.publicCircleID)
            }
            if let existing = storedBookmarks[bookmark.publicCircleID],
               existing.eventNumber == eventNumber
            {
                if existing.color == .memoOnly,
                   existing.syncState == .synced,
                   bookmark.color.isFavorite
                {
                    var upgraded = bookmark
                    if !existing.memo.isEmpty {
                        upgraded.memo = existing.memo
                    }
                    upgraded.syncState = .pendingUpsert
                    storedBookmarks[bookmark.publicCircleID] = upgraded
                    changedCount += 1
                }
            } else {
                storedBookmarks[bookmark.publicCircleID] = bookmark
                changedCount += 1
            }
        }
        if !allSeen.isEmpty {
            seenCirclemsFavoriteIDsByEvent[eventNumber, default: []].formUnion(allSeen)
        }
        circlemsFavoriteImportBaselines.insert(eventNumber)
        if markInitialCompleted {
            completedInitialCirclemsFavoriteImports.insert(eventNumber)
        }
        if changedCount > 0 {
            await bookmarkUpdateBroker.publish(eventNumbers: [eventNumber])
        }
        return changedCount
    }

    func followingImportState(eventNumber: Int) async throws -> FollowingImportState? {
        followingStates[eventNumber]
    }

    func importedCircleSources(eventNumber: Int) async throws -> [ImportedCircleSource] {
        importedSources.values
            .filter { $0.eventNumber == eventNumber }
            .sorted {
                ($0.publicCircleID, $0.twitterUserName.lowercased())
                    < ($1.publicCircleID, $1.twitterUserName.lowercased())
            }
    }

    func mergeFollowingImport(
        state: FollowingImportState,
        sources: [ImportedCircleSource]
    ) async throws {
        followingStates[state.eventNumber] = state
        for source in sources where source.eventNumber == state.eventNumber {
            let key = ImportedSourceKey(source: source)
            let firstImportedAt = importedSources[key]?.firstImportedAt ?? source.firstImportedAt
            importedSources[key] = ImportedCircleSource(
                eventNumber: source.eventNumber,
                publicCircleID: source.publicCircleID,
                twitterUserID: source.twitterUserID,
                twitterUserName: source.twitterUserName,
                twitterDisplayName: source.twitterDisplayName,
                profilePictureURL: source.profilePictureURL,
                firstImportedAt: firstImportedAt,
                lastSeenAt: source.lastSeenAt
            )
        }
    }

    func clearFollowingImport(eventNumber: Int) async throws {
        followingStates[eventNumber] = nil
        importedSources = importedSources.filter { $0.value.eventNumber != eventNumber }
    }
}

private struct ImportedSourceKey: Hashable {
    let eventNumber: Int
    let publicCircleID: Int
    let twitterUserID: String

    init(source: ImportedCircleSource) {
        eventNumber = source.eventNumber
        publicCircleID = source.publicCircleID
        twitterUserID = source.twitterUserID
    }
}
