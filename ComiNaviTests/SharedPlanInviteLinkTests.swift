@testable import ComiNavi
import XCTest

/// The invite link rules of design §5.14: when a new link stops working,
/// and which link is shared again.
final class SharedPlanInviteLinkTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let day = SharedPlanInviteLink.day

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private let lastDay = DateComponents(year: 2026, month: 8, day: 12)

    /// One text item: Copy in the share sheet keeps only the text items, so
    /// the link must be inside the text.
    func testShareTextIsTheMessageAndThenTheLink() {
        let url = URL(string: "https://cominavi.net/join/tok1")!
        let text = SharedPlanInviteLink.shareText(planName: "分点锅", url: url)
        XCTAssertEqual(text, SharedPlanInviteLink.message(planName: "分点锅") + "\nhttps://cominavi.net/join/tok1")
        XCTAssertTrue(text.contains("分点锅"))
    }

    /// Messengers and browsers add tracking parameters and fragments to a
    /// link. The invitation is the path, so the rest is ignored.
    func testInviteLinkWithAQueryOrFragmentStillGivesItsToken() throws {
        let token = "Abcdef12_-XY"
        for suffix in ["?fbclid=IwAR0abc", "?utm_source=line&utm_medium=social", "#top", "/?igshid=x#y", "?"] {
            let url = try XCTUnwrap(URL(string: "https://cominavi.net/join/\(token)\(suffix)"))
            XCTAssertEqual(SharedPlanInvitationLink.token(from: url), token, suffix)
        }
        let pasted = "Join us! https://cominavi.net/join/\(token)?fbclid=IwAR0abc"
        XCTAssertEqual(
            SharedPlanInvitationLink.url(fromPastedText: pasted).flatMap(SharedPlanInvitationLink.token(from:)),
            token
        )
        // The path itself stays exact, and so does the fallback scheme,
        // which only the app's own "Open in ComiNavi" button writes.
        for other in [
            "https://cominavi.net/join/\(token)/more?x=1",
            "https://cominavi.net/join?token=\(token)",
            "https://user@cominavi.net/join/\(token)",
            "https://cominavi.net:8443/join/\(token)",
            "https://example.com/join/\(token)?x=1",
            "cominavi://join/\(token)?x=1",
        ] {
            XCTAssertNil(SharedPlanInvitationLink.token(from: try XCTUnwrap(URL(string: other))), other)
        }
    }

    func testUntilTheEventEndsIsTheEndOfTheDayAfterTheLastDayInTokyo() {
        let now = date(2026, 7, 20, 15)
        XCTAssertEqual(
            SharedPlanInviteLink.untilEventEnds(lastEventDay: lastDay, now: now),
            date(2026, 8, 14)
        )
    }

    func testUntilTheEventEndsIsAtMost90Days() {
        let lastEvening = date(2026, 8, 12, 23)
        XCTAssertEqual(
            SharedPlanInviteLink.untilEventEnds(lastEventDay: lastDay, now: lastEvening),
            date(2026, 8, 14),
            "on the last evening the link still works through the next day"
        )
        let spring = date(2026, 3, 1)
        XCTAssertEqual(
            SharedPlanInviteLink.untilEventEnds(lastEventDay: lastDay, now: spring),
            spring.addingTimeInterval(90 * day)
        )
    }

    func testUntilTheEventEndsIsAWeekWhenTheDatesAreUnknownOrPast() {
        let now = date(2026, 9, 1, 10)
        XCTAssertEqual(
            SharedPlanInviteLink.untilEventEnds(lastEventDay: nil, now: now),
            now.addingTimeInterval(7 * day)
        )
        XCTAssertEqual(
            SharedPlanInviteLink.untilEventEnds(lastEventDay: lastDay, now: now),
            now.addingTimeInterval(7 * day)
        )
    }

    func testTheMenuShowsTheChoiceALinkWasMadeWith() {
        let made = date(2026, 7, 1, 9)
        for choice in SharedPlanInviteLinkDuration.allCases {
            let expiry = choice.expiry(from: made, lastEventDay: lastDay)
            XCTAssertEqual(
                SharedPlanInviteLinkDuration.closest(
                    toLinkMadeAt: made,
                    expiringAt: expiry,
                    lastEventDay: lastDay
                ),
                choice
            )
        }
    }

    func testUntilTheEventEndsIsOfferedOnlyBeforeTheEventIsOver() {
        let lastEvening = date(2026, 8, 12, 23)
        XCTAssertTrue(
            SharedPlanInviteLinkDuration.choices(lastEventDay: lastDay, now: lastEvening)
                .contains(.untilEventEnds)
        )
        XCTAssertEqual(
            SharedPlanInviteLinkDuration.defaultChoice(lastEventDay: lastDay, now: lastEvening),
            .untilEventEnds
        )
        let nextMorning = date(2026, 8, 13, 9)
        XCTAssertFalse(
            SharedPlanInviteLinkDuration.choices(lastEventDay: lastDay, now: nextMorning)
                .contains(.untilEventEnds)
        )
        XCTAssertEqual(
            SharedPlanInviteLinkDuration.defaultChoice(lastEventDay: lastDay, now: nextMorning),
            .oneWeek
        )
        // Unknown dates keep the choice; it then means a week.
        XCTAssertTrue(
            SharedPlanInviteLinkDuration.choices(lastEventDay: nil, now: nextMorning)
                .contains(.untilEventEnds)
        )
    }

    func testALinkMadeUntilTheEventEndsShowsAsAWeekOnceItIsOver() {
        let made = date(2026, 8, 8, 9)
        let expiry = SharedPlanInviteLinkDuration.untilEventEnds.expiry(from: made, lastEventDay: lastDay)
        let later = date(2026, 9, 1)
        XCTAssertEqual(
            SharedPlanInviteLinkDuration.closest(
                toLinkMadeAt: made,
                expiringAt: expiry,
                lastEventDay: lastDay,
                among: SharedPlanInviteLinkDuration.choices(lastEventDay: lastDay, now: later)
            ),
            .oneWeek
        )
    }

    func testTheNewestLinkWithADayLeftIsSharedAgain() {
        let now = date(2026, 8, 1, 12)
        let old = link("old", expiresAt: now.addingTimeInterval(3 * day))
        let newest = link("newest", expiresAt: now.addingTimeInterval(10 * day))
        let ending = link("ending", expiresAt: now.addingTimeInterval(day - 60))
        let otherPlan = link("other", plan: "plan-b", expiresAt: now.addingTimeInterval(20 * day))
        XCTAssertEqual(
            SharedPlanInviteLink.reusable(
                [old, newest, ending, otherPlan], planID: "plan-a", invitations: [], now: now
            )?.invitationID,
            "newest"
        )
        XCTAssertNil(
            SharedPlanInviteLink.reusable([ending], planID: "plan-a", invitations: [], now: now),
            "a link with less than a day left is not shared again"
        )
    }

    func testARevokedLinkIsNeverSharedAgain() {
        let now = date(2026, 8, 1, 12)
        let stopped = link("stopped", expiresAt: now.addingTimeInterval(10 * day))
        let revoked = SharedPlanInvitation(
            invitationID: "stopped",
            createdByUserID: "mika",
            currentUserCanRevoke: true,
            expiresAt: stopped.expiresAt,
            revokedAt: now,
            createdAt: now.addingTimeInterval(-day)
        )
        XCTAssertNil(
            SharedPlanInviteLink.reusable([stopped], planID: "plan-a", invitations: [revoked], now: now)
        )
    }

    private func link(_ id: String, plan: String = "plan-a", expiresAt: Date) -> SharedPlanCreatedInvitation {
        let requestID = UUID()
        return SharedPlanCreatedInvitation(
            requestID: requestID,
            planID: plan,
            invitationID: id,
            token: "tok\(id)",
            expiresAt: expiresAt,
            canonicalURL: URL(string: "https://cominavi.net/join/tok\(id)")!,
            fallbackURL: URL(string: "cominavi://join/tok\(id)")!,
            receipt: SharedPlanMutationReceipt(
                requestID: requestID,
                replayed: false,
                resultRevision: 1,
                resultStatus: .active
            )
        )
    }
}
