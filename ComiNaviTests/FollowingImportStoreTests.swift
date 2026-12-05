import XCTest

@testable import ComiNavi

final class FollowingImportStoreTests: XCTestCase {
    func testSuccessfulImportsUnionRatherThanReplaceStoredCircles() async throws {
        let store = InMemoryUserPlanStore()
        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = Date(timeIntervalSince1970: 200)
        try await store.mergeFollowingImport(
            state: state(importedAt: firstDate, matchedCircleCount: 1),
            sources: [source(publicID: 101, importedAt: firstDate)]
        )
        try await store.mergeFollowingImport(
            state: state(importedAt: secondDate, matchedCircleCount: 1),
            sources: [source(publicID: 102, importedAt: secondDate)]
        )

        let sources = try await store.importedCircleSources(eventNumber: 108)
        XCTAssertEqual(sources.map(\.publicCircleID), [101, 102])
        let importState = try await store.followingImportState(eventNumber: 108)
        XCTAssertEqual(importState?.importedAt, secondDate)
    }

    func testRepeatedMatchKeepsFirstImportAndUpdatesLastSeen() async throws {
        let store = InMemoryUserPlanStore()
        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = Date(timeIntervalSince1970: 200)
        try await store.mergeFollowingImport(
            state: state(importedAt: firstDate, matchedCircleCount: 1),
            sources: [source(publicID: 101, importedAt: firstDate)]
        )
        try await store.mergeFollowingImport(
            state: state(importedAt: secondDate, matchedCircleCount: 1),
            sources: [source(publicID: 101, importedAt: secondDate)]
        )

        let storedSources = try await store.importedCircleSources(eventNumber: 108)
        let source = try XCTUnwrap(storedSources.first)
        XCTAssertEqual(source.firstImportedAt, firstDate)
        XCTAssertEqual(source.lastSeenAt, secondDate)
    }

    func testClearingOneEventKeepsTheOtherEventsSearch() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("x-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stores: [any UserPlanStoring] = [
            InMemoryUserPlanStore(),
            try SQLiteUserPlanStore(path: directory.appendingPathComponent("plan.sqlite").path),
        ]
        let date = Date(timeIntervalSince1970: 100)
        for store in stores {
            try await store.mergeFollowingImport(
                state: state(importedAt: date, matchedCircleCount: 1),
                sources: [source(publicID: 101, importedAt: date)]
            )
            let otherState = FollowingImportState(
                eventNumber: 109,
                twitterUserName: "owner",
                importedAt: date,
                nextAllowedAt: date,
                followingCount: 1,
                matchedCircleCount: 1
            )
            try await store.mergeFollowingImport(
                state: otherState,
                sources: [source(publicID: 201, importedAt: date, eventNumber: 109)]
            )

            try await store.clearFollowingImport(eventNumber: 108)

            let cleared = try await store.followingImportState(eventNumber: 108)
            XCTAssertNil(cleared)
            let clearedSources = try await store.importedCircleSources(eventNumber: 108)
            XCTAssertTrue(clearedSources.isEmpty)
            let kept = try await store.importedCircleSources(eventNumber: 109)
            XCTAssertEqual(kept.map(\.publicCircleID), [201])
        }
    }

    private func state(
        importedAt: Date,
        matchedCircleCount: Int
    ) -> FollowingImportState {
        FollowingImportState(
            eventNumber: 108,
            twitterUserName: "owner",
            importedAt: importedAt,
            nextAllowedAt: importedAt.addingTimeInterval(6 * 60 * 60),
            followingCount: 100,
            matchedCircleCount: matchedCircleCount
        )
    }

    private func source(publicID: Int, importedAt: Date, eventNumber: Int = 108) -> ImportedCircleSource {
        ImportedCircleSource(
            eventNumber: eventNumber,
            publicCircleID: publicID,
            twitterUserID: "x-\(publicID)",
            twitterUserName: "circle_\(publicID)",
            twitterDisplayName: "Circle \(publicID)",
            profilePictureURL: nil,
            firstImportedAt: importedAt,
            lastSeenAt: importedAt
        )
    }
}
