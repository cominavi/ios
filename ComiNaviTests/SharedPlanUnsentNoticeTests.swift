@testable import ComiNavi
import XCTest

/// The "Some changes didn't reach your friends" notice and Unsent Changes (design §5.19):
/// the notice goes the moment nothing is unsent, and the screen never warns
/// about changes that were sent.
@MainActor
final class SharedPlanUnsentNoticeTests: XCTestCase {
    func testTheUnsentNoticeGoesWhenTryAgainWorksEvenWithoutABoard() {
        var notices = SharedPlanPlanNotices(notices: [.unsent, .decide, .owes], showsYourWants: true)
        notices.follow(hasUnsentChanges: false)
        XCTAssertEqual(notices.notices, [.decide, .owes])
        XCTAssertTrue(notices.showsYourWants, "the rest waits for the board")

        notices.follow(hasUnsentChanges: false)
        XCTAssertEqual(notices.notices, [.decide, .owes], "nothing changes twice")
    }

    func testUnsentChangesComeFirstAndReplaceCantEdit() {
        var notices = SharedPlanPlanNotices(notices: [.decide, .cantEdit])
        notices.follow(hasUnsentChanges: true)
        XCTAssertEqual(notices.notices, [.unsent, .decide])

        notices.follow(hasUnsentChanges: true)
        XCTAssertEqual(notices.notices, [.unsent, .decide], "never twice")
    }

    func testUnsentChangesSaysEverythingWasSentWhenNothingIsWaiting() {
        let settled = SharedPlanUnsentScreen.explanation(issue: nil, limit: nil)
        let refused = SharedPlanUnsentScreen.explanation(issue: .rejectedLocalChanges(supportCode: "SP-SC-001"), limit: nil)
        XCTAssertNotEqual(settled, refused)
        XCTAssertEqual(
            settled,
            String(localized: "Your friends can now see all your changes.", table: "SharedPlans")
        )
    }
}
