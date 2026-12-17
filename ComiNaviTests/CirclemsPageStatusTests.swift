@testable import ComiNavi
import XCTest

/// The Circle.ms page's status card: one headline per state, what it says
/// under it, its tone, and which actions it offers.
@MainActor
final class CirclemsPageStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testOnAndOffSayWhatHappensBeforeTheFirstCopy() {
        let on = CirclemsPageStatus(isEnabled: true, isCopying: false, lastOutcome: nil)
        XCTAssertEqual(on.kind, .on)
        XCTAssertEqual(on.tone, .active)
        XCTAssertEqual(on.headline, "Copying is on")
        XCTAssertEqual(on.detail, "Favorites you change are copied a moment later.")
        XCTAssertNil(on.footnote)
        XCTAssertTrue(on.offersCopyNow)
        XCTAssertEqual(on.signIn, .none)

        let off = CirclemsPageStatus(isEnabled: false, isCopying: false, lastOutcome: nil)
        XCTAssertEqual(off.kind, .off)
        XCTAssertEqual(off.tone, .idle)
        XCTAssertEqual(off.headline, "Copying is off")
        XCTAssertEqual(off.detail, "Turn it on below, or copy once with Copy Now.")
        XCTAssertTrue(off.offersCopyNow)
    }

    func testACopiedResultIsTheDetailWhetherCopyingIsOnOrOff() {
        var copied = CirclemsCopyStore.Outcome(kind: .copied, date: now, eventNumber: 104)
        copied.addedCount = 3
        copied.updatedCount = 1
        let time = ProfileFormatting.relativeDayAndTime(now)

        let on = CirclemsPageStatus(isEnabled: true, isCopying: false, lastOutcome: copied)
        XCTAssertEqual(on.kind, .on)
        XCTAssertEqual(on.detail, "Last copied \(time)")
        XCTAssertEqual(on.footnote, "3 added, 1 updated")

        let off = CirclemsPageStatus(isEnabled: false, isCopying: false, lastOutcome: copied)
        XCTAssertEqual(off.kind, .off)
        XCTAssertEqual(off.detail, "Last copied \(time)")
        XCTAssertEqual(off.footnote, "3 added, 1 updated")
    }

    func testACopyInProgressReplacesEveryOtherState() {
        let signIn = CirclemsCopyStore.Outcome(kind: .needsSignIn, date: now, eventNumber: 104)
        let copying = CirclemsPageStatus(isEnabled: false, isCopying: true, lastOutcome: signIn)
        XCTAssertEqual(copying.kind, .copying)
        XCTAssertEqual(copying.tone, .busy)
        XCTAssertEqual(copying.headline, "Copying to Circle.ms…")
        XCTAssertEqual(copying.signIn, .none)
        // Copy Now stays in place, turned off, so nothing moves under the finger.
        XCTAssertTrue(copying.offersCopyNow)
    }

    func testCirclemsAskingForSignInMakesSignInTheActionAndHidesCopyNow() {
        let signIn = CirclemsCopyStore.Outcome(kind: .needsSignIn, date: now, eventNumber: 104)
        let status = CirclemsPageStatus(isEnabled: true, isCopying: false, lastOutcome: signIn)
        XCTAssertEqual(status.kind, .needsSignIn)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.headline, "Sign in to Circle.ms again")
        XCTAssertEqual(status.detail, "Circle.ms asked you to sign in again. Copying is paused until you do.")
        XCTAssertEqual(status.signIn, .required)
        XCTAssertFalse(status.offersCopyNow)
    }

    func testARefusedConnectionOffersSignInBesideCopyNow() {
        var refused = CirclemsCopyStore.Outcome(kind: .failed, date: now, eventNumber: 104)
        refused.reason = .circlemsConnection
        let status = CirclemsPageStatus(isEnabled: true, isCopying: false, lastOutcome: refused)
        XCTAssertEqual(status.kind, .couldNotConnect)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.headline, "Couldn't connect to Circle.ms")
        XCTAssertEqual(status.detail, CirclemsCopyStore.FailureReason.circlemsConnection.text)
        XCTAssertEqual(status.footnote, "Tried to copy \(ProfileFormatting.relativeDayAndTime(now))")
        XCTAssertEqual(status.signIn, .offered)
        XCTAssertTrue(status.offersCopyNow)
    }

    func testEveryStateCoversEachKindToneAndAction() {
        let states = CirclemsPageStatus.everyState(date: now)
        XCTAssertEqual(
            Set(states.map(\.kind)),
            [.copying, .needsSignIn, .couldNotConnect, .didNotFinish, .on, .off]
        )
        // Each failure reason's own line is among the states the card makes room for.
        for reason in CirclemsCopyStore.FailureReason.allCases {
            XCTAssertTrue(states.contains { $0.detail == reason.text }, "\(reason)")
        }
        XCTAssertTrue(states.contains { $0.footnote == "999 added, 999 updated" })
    }

    func testAnotherFailureSaysWhyAndWhenWithoutOfferingSignIn() {
        var offline = CirclemsCopyStore.Outcome(kind: .failed, date: now, eventNumber: 104)
        offline.reason = .offline
        let status = CirclemsPageStatus(isEnabled: false, isCopying: false, lastOutcome: offline)
        XCTAssertEqual(status.kind, .didNotFinish)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.headline, "The last copy didn't finish")
        XCTAssertEqual(status.detail, CirclemsCopyStore.FailureReason.offline.text)
        XCTAssertEqual(status.footnote, "Tried to copy \(ProfileFormatting.relativeDayAndTime(now))")
        XCTAssertEqual(status.signIn, .none)

        // A result stored before reasons were recorded still says something.
        let unknown = CirclemsCopyStore.Outcome(kind: .failed, date: now, eventNumber: 104)
        XCTAssertEqual(
            CirclemsPageStatus(isEnabled: true, isCopying: false, lastOutcome: unknown).detail,
            CirclemsCopyStore.FailureReason.unavailable.text
        )
    }
}
