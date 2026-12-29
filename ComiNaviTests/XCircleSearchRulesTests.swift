@testable import ComiNavi
import XCTest

final class XCircleSearchRulesTests: XCTestCase {
    func testUserNameAcceptsWhatXAccepts() {
        XCTAssertEqual(XCircleSearchRules.normalizedUserName(" @Mika_CM "), "mika_cm")
        XCTAssertEqual(XCircleSearchRules.normalizedUserName("a23456789012345"), "a23456789012345")
        XCTAssertNil(XCircleSearchRules.normalizedUserName("a234567890123456"))
        XCTAssertNil(XCircleSearchRules.normalizedUserName("@"))
        XCTAssertNil(XCircleSearchRules.normalizedUserName("mika.cm"))
        XCTAssertNil(XCircleSearchRules.normalizedUserName("ミカ"))
    }

    func testFavoritesAreNeverSelectedOrAddedAgain() {
        let selection = XCircleSearchRules.defaultSelection(matchIDs: [1, 2, 3], favoriteIDs: [2])
        XCTAssertEqual(selection, [1, 3])

        // A circle favorited elsewhere after the review opened is skipped,
        // so its colour is not changed.
        XCTAssertEqual(XCircleSearchRules.idsToAdd(selection: [1, 3], favoriteIDs: [2, 3]), [1])
    }

    func testStoredResultsStayInReviewUntilThePersonAddsFromThatSearch() {
        let searched = Date(timeIntervalSince1970: 1_796_000_000)

        // Stored results, nothing added: the review comes back after a relaunch.
        XCTAssertTrue(XCircleSearchRules.isReviewing(
            importedAt: searched, addedFromSearchAt: nil, matchIDs: [1, 2, 3], favoriteIDs: [2]
        ))
        // Added from this search: its results never ask again, even with
        // matches that the person left out or removed later.
        XCTAssertFalse(XCircleSearchRules.isReviewing(
            importedAt: searched, addedFromSearchAt: searched, matchIDs: [1, 2, 3], favoriteIDs: [2]
        ))
        // A newer search is reviewed again.
        XCTAssertTrue(XCircleSearchRules.isReviewing(
            importedAt: searched.addingTimeInterval(7 * 60 * 60),
            addedFromSearchAt: searched,
            matchIDs: [1, 4],
            favoriteIDs: [1]
        ))
        // Every match already a favorite, or no search: nothing to review.
        XCTAssertFalse(XCircleSearchRules.isReviewing(
            importedAt: searched, addedFromSearchAt: nil, matchIDs: [1, 2], favoriteIDs: [1, 2]
        ))
        XCTAssertFalse(XCircleSearchRules.isReviewing(
            importedAt: nil, addedFromSearchAt: nil, matchIDs: [], favoriteIDs: []
        ))
    }

    func testSectionsFollowWalkingOrderAndPutUnplacedLast() {
        func place(day: Int, hall: Int, block: Int, space: Int) -> XCircleSearchPlace {
            XCircleSearchPlace(day: day, hallOrder: hall, blockOrder: block, spaceNumber: space, subspace: 0)
        }
        let items: [(name: String, place: XCircleSearchPlace?)] = [
            ("day 2 east", place(day: 2, hall: 0, block: 1, space: 4)),
            ("unknown", nil),
            ("day 1 west b", place(day: 1, hall: 1, block: 5, space: 2)),
            ("day 1 east later", place(day: 1, hall: 0, block: 2, space: 9)),
            ("day 1 east first", place(day: 1, hall: 0, block: 2, space: 1)),
        ]

        let sections = XCircleSearchRules.sections(items, place: \.place).map { $0.map(\.name) }

        XCTAssertEqual(sections, [
            ["day 1 east first", "day 1 east later"],
            ["day 1 west b"],
            ["day 2 east"],
            ["unknown"],
        ])
    }

    func testServiceErrorsMapToTheirReasonByCode() {
        let next = Date(timeIntervalSince1970: 1_000)
        for code in ["import_cooldown", "following_import_rate_limited", "rate_limited"] {
            let issue = XCircleSearchIssue(FollowingImportAPIError.server(code: code, message: "slow down", nextAllowedAt: next))
            XCTAssertEqual(issue, .rateLimited(until: next), code)
            XCTAssertFalse(issue.canRetry, code)
        }
        let inProgress = XCircleSearchIssue(FollowingImportAPIError.server(code: "import_in_progress", message: "running", nextAllowedAt: next))
        XCTAssertEqual(inProgress, .didNotFinish)
        XCTAssertTrue(inProgress.canRetry)
        XCTAssertEqual(
            XCircleSearchIssue(FollowingImportAPIError.server(
                code: "twitter_following_limit_exceeded",
                message: "",
                nextAllowedAt: nil
            )),
            .tooManyFollows
        )
        XCTAssertEqual(
            XCircleSearchIssue(FollowingImportAPIError.server(code: "twitter_api_error", message: "raw", nextAllowedAt: nil)),
            .didNotFinish
        )
        XCTAssertEqual(XCircleSearchIssue(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(XCircleSearchIssue(FollowingImportAPIError.notLoggedIn), .notSignedIn)
        XCTAssertFalse(XCircleSearchIssue.rateLimited(until: next).canRetry)
    }
}
