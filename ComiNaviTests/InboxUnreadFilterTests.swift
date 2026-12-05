@testable import ComiNavi
import XCTest

final class InboxUnreadFilterTests: XCTestCase {
    func testARowReadDuringTheVisitStaysInUnread() {
        var filter = InboxUnreadFilter()
        // The Inbox opens with two unread rows.
        filter.note(unread: ["a", "b"])

        // A second on screen marks both read; Unread still lists them.
        filter.note(unread: [])
        XCTAssertTrue(filter.shows("a", isUnread: false))
        XCTAssertTrue(filter.shows("b", isUnread: false))
    }

    func testARowReadBeforeTheVisitIsNotInUnread() {
        var filter = InboxUnreadFilter()
        filter.note(unread: ["a"])

        XCTAssertFalse(filter.shows("old", isUnread: false))
    }

    func testARowThatArrivesUnreadIsShownBeforeItIsNoted() {
        let filter = InboxUnreadFilter()
        // A refresh brings a new row; it shows in the same update, before
        // the change is noted.
        XCTAssertTrue(filter.shows("new", isUnread: true))
    }
}
