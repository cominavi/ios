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

    func testCopyRetriesOnceAfterTransient502() async throws {
        let suite = "circlems-copy-retry-502-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let expected = CirclemsFavoriteSyncResult(
            eventNumber: 109,
            revision: 1,
            favoriteCount: 3,
            addedCount: 2,
            updatedCount: 1,
            unchangedCount: 0,
            skippedMemoOnlyCount: 0
        )
        let service = StubProfileAccountService(results: [
            .failure(CominaviServiceError.server(code: "circlems_favorite_sync_failed", message: "upstream 502", status: 502)),
            .success(expected),
        ])
        let store = CirclemsCopyStore(userID: "a", defaults: defaults, service: service, retryDelay: .zero)
        var prepareCallCount = 0

        await store.copy(eventNumber: 109) {
            prepareCallCount += 1
        }

        XCTAssertEqual(store.lastOutcome?.kind, .copied)
        XCTAssertEqual(store.lastOutcome?.addedCount, 2)
        XCTAssertEqual(store.lastOutcome?.updatedCount, 1)
        XCTAssertEqual(service.syncCallCount, 2)
        XCTAssertEqual(prepareCallCount, 1)
    }

    func testCopyStopsAfterSecondTransient503Failure() async throws {
        let suite = "circlems-copy-retry-503-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let error = CominaviServiceError.server(code: "service_unavailable", message: "", status: 503)
        let service = StubProfileAccountService(results: [.failure(error), .failure(error)])
        let store = CirclemsCopyStore(userID: "a", defaults: defaults, service: service, retryDelay: .zero)

        await store.copy(eventNumber: 109)

        XCTAssertEqual(store.lastOutcome?.kind, .failed)
        XCTAssertEqual(store.lastOutcome?.reason, .unavailable)
        XCTAssertEqual(service.syncCallCount, 2)
    }

    func testCopyDoesNotRetryNonTransientErrors() async throws {
        let suite = "circlems-copy-no-retry-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let reauth = CominaviServiceError.server(code: "circlems_reauthorization_required", message: "", status: 401)
        let reauthService = StubProfileAccountService(results: [.failure(reauth)])
        let reauthStore = CirclemsCopyStore(userID: "a", defaults: defaults, service: reauthService, retryDelay: .zero)
        await reauthStore.copy(eventNumber: 109)
        XCTAssertEqual(reauthStore.lastOutcome?.kind, .needsSignIn)
        XCTAssertEqual(reauthService.syncCallCount, 1)

        let missingCred = CominaviServiceError.server(code: "provider_credential_unavailable", message: "", status: 404)
        let missingService = StubProfileAccountService(results: [.failure(missingCred)])
        let missingStore = CirclemsCopyStore(userID: "b", defaults: defaults, service: missingService, retryDelay: .zero)
        await missingStore.copy(eventNumber: 109)
        XCTAssertEqual(missingStore.lastOutcome?.kind, .failed)
        XCTAssertEqual(missingStore.lastOutcome?.reason, .circlemsConnection)
        XCTAssertEqual(missingService.syncCallCount, 1)

        let offlineService = StubProfileAccountService(results: [.failure(URLError(.notConnectedToInternet))])
        let offlineStore = CirclemsCopyStore(userID: "c", defaults: defaults, service: offlineService, retryDelay: .zero)
        await offlineStore.copy(eventNumber: 109)
        XCTAssertEqual(offlineStore.lastOutcome?.kind, .failed)
        XCTAssertEqual(offlineStore.lastOutcome?.reason, .offline)
        XCTAssertEqual(offlineService.syncCallCount, 1)
    }

    func testCopyRetriesOnceOnHTTP500AndNetworkConnectionLost() async throws {
        let suite = "circlems-copy-retry-500-lost-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let expected = CirclemsFavoriteSyncResult(
            eventNumber: 109,
            revision: 1,
            favoriteCount: 1,
            addedCount: 1,
            updatedCount: 0,
            unchangedCount: 0,
            skippedMemoOnlyCount: 0
        )
        let service500 = StubProfileAccountService(results: [
            .failure(CominaviServiceError.server(code: "internal_error", message: "boom", status: 500)),
            .success(expected),
        ])
        let store500 = CirclemsCopyStore(userID: "a", defaults: defaults, service: service500, retryDelay: .zero)
        await store500.copy(eventNumber: 109)
        XCTAssertEqual(store500.lastOutcome?.kind, .copied)
        XCTAssertEqual(service500.syncCallCount, 2)

        let serviceLost = StubProfileAccountService(results: [
            .failure(URLError(.networkConnectionLost)),
            .success(expected),
        ])
        let storeLost = CirclemsCopyStore(userID: "b", defaults: defaults, service: serviceLost, retryDelay: .zero)
        await storeLost.copy(eventNumber: 109)
        XCTAssertEqual(storeLost.lastOutcome?.kind, .copied)
        XCTAssertEqual(serviceLost.syncCallCount, 2)

        let service504 = StubProfileAccountService(results: [
            .failure(CominaviServiceError.server(code: "gateway_timeout", message: "timeout", status: 504)),
            .success(expected),
        ])
        let store504 = CirclemsCopyStore(userID: "c", defaults: defaults, service: service504, retryDelay: .zero)
        await store504.copy(eventNumber: 109)
        XCTAssertEqual(store504.lastOutcome?.kind, .copied)
        XCTAssertEqual(service504.syncCallCount, 2)

        let service501 = StubProfileAccountService(results: [
            .failure(CominaviServiceError.server(code: "not_implemented", message: "no", status: 501)),
        ])
        let store501 = CirclemsCopyStore(userID: "d", defaults: defaults, service: service501, retryDelay: .zero)
        await store501.copy(eventNumber: 109)
        XCTAssertEqual(store501.lastOutcome?.kind, .failed)
        XCTAssertEqual(service501.syncCallCount, 1)
    }
}

private final class StubProfileAccountService: @unchecked Sendable, ProfileAccountServicing {
    private var results: [Result<CirclemsFavoriteSyncResult, Error>]
    private(set) var syncCallCount = 0

    init(results: [Result<CirclemsFavoriteSyncResult, Error>]) {
        self.results = results
    }

    func revokeSession() async throws {}
    func deleteAccount() async throws {}
    func disablePushDevice() async throws {}

    func syncCirclemsFavorites(
        eventNumber: Int,
        accountID: String
    ) async throws -> CirclemsFavoriteSyncResult {
        syncCallCount += 1
        let index = min(syncCallCount - 1, results.count - 1)
        return try results[index].get()
    }
}
