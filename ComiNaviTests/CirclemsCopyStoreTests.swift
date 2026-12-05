@testable import ComiNavi
import XCTest

@MainActor
final class CirclemsCopyStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testAutomaticCopyWaitsTenMinutesAndNeverRunsWhileSignInIsNeeded() {
        let recent = CirclemsCopyStore.Outcome(kind: .copied, date: now.addingTimeInterval(-60), eventNumber: 104)
        let old = CirclemsCopyStore.Outcome(kind: .failed, date: now.addingTimeInterval(-601), eventNumber: 104)
        let signIn = CirclemsCopyStore.Outcome(kind: .needsSignIn, date: now.addingTimeInterval(-3_600), eventNumber: 104)

        XCTAssertFalse(CirclemsCopyStore.isDue(isEnabled: false, lastOutcome: nil, now: now))
        XCTAssertTrue(CirclemsCopyStore.isDue(isEnabled: true, lastOutcome: nil, now: now))
        XCTAssertFalse(CirclemsCopyStore.isDue(isEnabled: true, lastOutcome: recent, now: now))
        XCTAssertTrue(CirclemsCopyStore.isDue(isEnabled: true, lastOutcome: old, now: now))
        XCTAssertFalse(CirclemsCopyStore.isDue(isEnabled: true, lastOutcome: signIn, now: now))
    }

    func testAFavoriteChangeIsCopiedAfterAQuietPeriodAndSpacedFromTheLastCopy() {
        let changedAt = now
        XCTAssertEqual(
            CirclemsCopyStore.copyDate(afterChangeAt: changedAt, lastOutcome: nil),
            now.addingTimeInterval(20)
        )
        let longAgo = CirclemsCopyStore.Outcome(kind: .copied, date: now.addingTimeInterval(-3_600), eventNumber: 104)
        XCTAssertEqual(
            CirclemsCopyStore.copyDate(afterChangeAt: changedAt, lastOutcome: longAgo),
            now.addingTimeInterval(20)
        )
        let justNow = CirclemsCopyStore.Outcome(kind: .failed, date: now.addingTimeInterval(-30), eventNumber: 104)
        XCTAssertEqual(
            CirclemsCopyStore.copyDate(afterChangeAt: changedAt, lastOutcome: justNow),
            now.addingTimeInterval(90)
        )
        let signIn = CirclemsCopyStore.Outcome(kind: .needsSignIn, date: now.addingTimeInterval(-3_600), eventNumber: 104)
        XCTAssertNil(CirclemsCopyStore.copyDate(afterChangeAt: changedAt, lastOutcome: signIn))
    }

    func testAChangeTheLastCopyCarriedIsNotCopiedAgain() {
        var copied = CirclemsCopyStore.Outcome(kind: .copied, date: now, eventNumber: 104)
        copied.includesChangesUntil = now.addingTimeInterval(-5)

        // The copy's own sync sent this change before it asked the service.
        XCTAssertTrue(CirclemsCopyStore.hasCopied(
            changeAt: now.addingTimeInterval(-6), eventNumber: 104, lastOutcome: copied
        ))
        // A change sent after that, or for another Comiket, still needs a copy.
        XCTAssertFalse(CirclemsCopyStore.hasCopied(
            changeAt: now.addingTimeInterval(-4), eventNumber: 104, lastOutcome: copied
        ))
        XCTAssertFalse(CirclemsCopyStore.hasCopied(
            changeAt: now.addingTimeInterval(-6), eventNumber: 105, lastOutcome: copied
        ))
        // A failed copy carried nothing; an outcome saved before the date
        // was recorded cannot say.
        var failed = CirclemsCopyStore.Outcome(kind: .failed, date: now, eventNumber: 104)
        failed.includesChangesUntil = now
        XCTAssertFalse(CirclemsCopyStore.hasCopied(
            changeAt: now.addingTimeInterval(-6), eventNumber: 104, lastOutcome: failed
        ))
        XCTAssertFalse(CirclemsCopyStore.hasCopied(
            changeAt: now.addingTimeInterval(-6),
            eventNumber: 104,
            lastOutcome: CirclemsCopyStore.Outcome(kind: .copied, date: now, eventNumber: 104)
        ))
    }

    func testACopyFailureIsExplainedInPlainWords() {
        XCTAssertEqual(CirclemsCopyStore.failureReason(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(CirclemsCopyStore.failureReason(URLError(.timedOut)), .offline)
        XCTAssertEqual(CirclemsCopyStore.failureReason(CominaviServiceError.notLoggedIn), .signedOut)
        XCTAssertEqual(
            CirclemsCopyStore.failureReason(CominaviServiceError.server(code: "unauthorized", message: "", status: 401)),
            .signedOut
        )
        XCTAssertEqual(
            CirclemsCopyStore.failureReason(
                CominaviServiceError.server(code: "circlems_favorite_sync_failed", message: "upstream 502", status: 502)
            ),
            .unavailable
        )
    }

    func testARefusedCirclemsConnectionOffersSignInWithoutPausingCopies() {
        // The service answers this when Circle.ms won't renew the connection
        // it keeps, and also when Circle.ms can't be reached to renew it.
        let refused = CominaviServiceError.server(
            code: "provider_credential_unavailable", message: "", status: 404
        )
        XCTAssertEqual(CirclemsCopyStore.failureReason(refused), .circlemsConnection)
        XCTAssertFalse(CirclemsCopyStore.asksForSignIn(refused))

        var outcome = CirclemsCopyStore.Outcome(kind: .failed, date: now, eventNumber: 104)
        outcome.reason = .circlemsConnection
        XCTAssertTrue(outcome.offersSignIn)
        // It may pass, so automatic copying keeps trying.
        XCTAssertTrue(CirclemsCopyStore.isDue(isEnabled: true, lastOutcome: outcome, now: now.addingTimeInterval(601)))

        outcome.reason = .unavailable
        XCTAssertFalse(outcome.offersSignIn)
    }

    func testOnlyACirclemsRefusalAsksForSignIn() {
        XCTAssertTrue(CirclemsCopyStore.asksForSignIn(
            CominaviServiceError.server(code: "circlems_reauthorization_required", message: "", status: 401)
        ))
        XCTAssertFalse(CirclemsCopyStore.asksForSignIn(
            CominaviServiceError.server(code: "circlems_favorite_sync_failed", message: "", status: 502)
        ))
        XCTAssertFalse(CirclemsCopyStore.asksForSignIn(CominaviServiceError.notLoggedIn))
    }

    func testStatusAndChoiceAreKeptPerAccount() throws {
        let suite = "circlems-copy-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CirclemsCopyStore(userID: "a", defaults: defaults, service: LiveProfileAccountService())
        XCTAssertEqual(store.status(isLinked: false), .notLinked)
        XCTAssertEqual(store.status(isLinked: true), .off)
        store.setEnabled(true)
        XCTAssertEqual(store.status(isLinked: true), .on)

        let relaunched = CirclemsCopyStore(userID: "a", defaults: defaults, service: LiveProfileAccountService())
        XCTAssertTrue(relaunched.isEnabled)
        let otherAccount = CirclemsCopyStore(userID: "b", defaults: defaults, service: LiveProfileAccountService())
        XCTAssertFalse(otherAccount.isEnabled)
    }
}
