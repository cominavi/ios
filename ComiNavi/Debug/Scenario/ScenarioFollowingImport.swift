#if DEBUG
import Foundation

/// Import from X without X: returns 40 followed accounts in three progress
/// pages, twelve of which are C104 circles in the bundled demo catalog.
/// Profile pictures are nil, so nothing loads from an external host.
struct ScenarioFollowingImportService: FollowingImportServicing {
    var pageDelay: Duration = .milliseconds(900)

    func importXFollowings(userName: String) async throws -> FollowingImportPayload {
        try await importXFollowings(userName: userName) { _ in }
    }

    func importXFollowings(
        userName: String,
        onProgress: @escaping FollowingImportProgressHandler
    ) async throws -> FollowingImportPayload {
        let accounts = Self.accounts
        let pageSize = (accounts.count + 2) / 3
        var fetched: [FollowingAccount] = []
        for (index, start) in stride(from: 0, to: accounts.count, by: pageSize).enumerated() {
            try await Task.sleep(for: pageDelay)
            fetched += accounts[start ..< min(start + pageSize, accounts.count)]
            await onProgress(FollowingImportProgress(
                page: index + 1,
                fetchedCount: fetched.count,
                maximumCount: FollowingImportProgress.maximumFollowingCount,
                followings: fetched
            ))
        }
        let now = Date()
        return FollowingImportPayload(
            twitterUserName: userName,
            importedAt: now,
            nextAllowedAt: now.addingTimeInterval(6 * 60 * 60),
            followings: fetched,
            source: .twitterAPI
        )
    }

    static var accounts: [FollowingAccount] {
        ScenarioSeed.xAccounts.enumerated().map { index, account in
            FollowingAccount(
                id: String(1_700_000_000_000_000_000 + index * 7_919),
                userName: account.userName,
                name: account.name,
                url: URL(string: "https://x.com/\(account.userName)")!,
                profilePicture: nil
            )
        }
    }

    /// The result of an import made the day before, for scenarios that open
    /// Import from X on its results.
    static func storedResult(
        eventNumber: Int,
        importedAt: Date
    ) -> (state: FollowingImportState, sources: [ImportedCircleSource]) {
        // One source per matched space, as a real search stores them.
        let matched = zip(ScenarioSeed.xAccounts, accounts).flatMap { seed, account in
            seed.wcIDs.map { (wcID: $0, account: account) }
        }
        let sources = matched.map { match in
            ImportedCircleSource(
                eventNumber: eventNumber,
                publicCircleID: match.wcID,
                twitterUserID: match.account.id,
                twitterUserName: match.account.userName,
                twitterDisplayName: match.account.name,
                profilePictureURL: nil,
                firstImportedAt: importedAt,
                lastSeenAt: importedAt
            )
        }
        let state = FollowingImportState(
            eventNumber: eventNumber,
            twitterUserName: ScenarioSeed.xUserName,
            importedAt: importedAt,
            nextAllowedAt: importedAt.addingTimeInterval(6 * 60 * 60),
            followingCount: accounts.count,
            matchedCircleCount: Set(matched.map(\.wcID)).count
        )
        return (state, sources)
    }
}
#endif
