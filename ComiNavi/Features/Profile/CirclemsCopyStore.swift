import Foundation
import Observation

/// Copying ComiNavi favorites to Circle.ms through the service: the
/// person's choice to copy automatically, and the last result, kept per
/// account so the Profile row and the Circle.ms page say the same thing.
@MainActor
@Observable
final class CirclemsCopyStore {
    struct Outcome: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            case copied
            case failed
            case needsSignIn
        }

        let kind: Kind
        let date: Date
        let eventNumber: Int
        var addedCount = 0
        var updatedCount = 0
        var message: String?
        /// A copy carries every favorite change sent to ComiNavi before it
        /// asked the service, including the ones its own sync sent.
        var includesChangesUntil: Date?
        /// Why a failed copy didn't finish.
        var reason: FailureReason?

        /// Signing in to Circle.ms again is the fix, or may be: Circle.ms
        /// asked for it, or it refused the connection ComiNavi keeps.
        var offersSignIn: Bool {
            kind == .needsSignIn || reason == .circlemsConnection
        }
    }

    enum Status: Equatable {
        case notLinked
        case needsSignIn
        case on
        case off
    }

    /// Opening the app copies again when the last attempt is this old.
    static let automaticInterval: TimeInterval = 10 * 60
    /// A favorite change waits this long for the next one, so a burst of
    /// edits is one copy.
    static let quietPeriod: TimeInterval = 20
    /// Copies after favorite changes start at least this far apart.
    static let changeSpacing: TimeInterval = 2 * 60

    private(set) var isEnabled: Bool
    private(set) var lastOutcome: Outcome?
    private(set) var isCopying = false

    @ObservationIgnored private let userID: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let service: any ProfileAccountServicing
    @ObservationIgnored private let retryDelay: Duration

    init(
        userID: String,
        defaults: UserDefaults = .standard,
        service: any ProfileAccountServicing = AppData.profileAccountService,
        retryDelay: Duration = .seconds(1)
    ) {
        self.userID = userID
        self.defaults = defaults
        self.service = service
        self.retryDelay = retryDelay
        isEnabled = defaults.bool(forKey: Self.enabledKey(userID))
        lastOutcome = defaults.data(forKey: Self.outcomeKey(userID))
            .flatMap { try? JSONDecoder().decode(Outcome.self, from: $0) }
    }

    func status(isLinked: Bool) -> Status {
        guard isLinked else { return .notLinked }
        if lastOutcome?.kind == .needsSignIn { return .needsSignIn }
        return isEnabled ? .on : .off
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey(userID))
    }

    /// Copies now. Local favorite changes are sent to ComiNavi first, so
    /// Circle.ms receives this device's latest edits. When
    /// `importingMissingFromCirclems` is true, missing Circle.ms favorites are
    /// imported during that sync without resurrecting locally removed circles.
    func copy(
        dataSource: CirclemsDataSource,
        importingMissingFromCirclems: Bool = false
    ) async {
        guard let eventNumber = dataSource.loadedComiketNumber else { return }
        await copy(eventNumber: eventNumber) {
            try await dataSource.bookmarkSyncCoordinator?.sync(
                importingMissingCirclemsFavorites: importingMissingFromCirclems
            )
        }
    }

    func copy(
        eventNumber: Int,
        prepareLocalFavorites: () async throws -> Void = {}
    ) async {
        guard !isCopying else { return }
        isCopying = true
        defer { isCopying = false }
        do {
            try await prepareLocalFavorites()
            let changesSent = Date()
            let result = try await syncFavoritesWithRetry(eventNumber: eventNumber)
            guard result.eventNumber == eventNumber else {
                throw CominaviServiceError.invalidResponse
            }
            record(Outcome(
                kind: .copied,
                date: Date(),
                eventNumber: eventNumber,
                addedCount: result.addedCount,
                updatedCount: result.updatedCount,
                includesChangesUntil: changesSent
            ))
        } catch is CancellationError {
            return
        } catch {
            let asksForSignIn = Self.asksForSignIn(error)
            // The page already says when Circle.ms needs signing in.
            let reason = asksForSignIn ? nil : Self.failureReason(error)
            record(Outcome(
                kind: asksForSignIn ? .needsSignIn : .failed,
                date: Date(),
                eventNumber: eventNumber,
                message: reason?.text,
                reason: reason
            ))
        }
    }

    private func syncFavoritesWithRetry(eventNumber: Int) async throws -> CirclemsFavoriteSyncResult {
        do {
            return try await service.syncCirclemsFavorites(
                eventNumber: eventNumber,
                accountID: userID
            )
        } catch {
            guard Self.isTransientSyncFailure(error), !Task.isCancelled else {
                throw error
            }
            try await Task.sleep(for: retryDelay)
            return try await service.syncCirclemsFavorites(
                eventNumber: eventNumber,
                accountID: userID
            )
        }
    }

    static func isTransientSyncFailure(_ error: Error) -> Bool {
        if case CominaviServiceError.server(_, _, let status) = error {
            return (500...504).contains(status) && status != 501
        }
        return (error as? URLError)?.code == .networkConnectionLost
    }

    /// Copies when automatic copying is on and the last attempt is old enough.
    func copyIfDue(dataSource: CirclemsDataSource, now: Date = Date()) async {
        guard Self.isDue(isEnabled: isEnabled, lastOutcome: lastOutcome, now: now) else { return }
        await copy(dataSource: dataSource)
    }

    /// Signing in to Circle.ms again clears the request to do so, and a
    /// refused connection that it replaces.
    func clearSignInRequest() {
        guard lastOutcome?.offersSignIn == true else { return }
        lastOutcome = nil
        defaults.removeObject(forKey: Self.outcomeKey(userID))
    }

    static func isDue(isEnabled: Bool, lastOutcome: Outcome?, now: Date) -> Bool {
        guard isEnabled else { return false }
        if lastOutcome?.kind == .needsSignIn { return false }
        guard let lastOutcome else { return true }
        return now.timeIntervalSince(lastOutcome.date) >= automaticInterval
    }

    /// When a favorite change made at `changedAt` is copied: after the
    /// quiet period, and no sooner than `changeSpacing` after the last
    /// attempt. Never while Circle.ms asks for sign-in.
    static func copyDate(afterChangeAt changedAt: Date, lastOutcome: Outcome?) -> Date? {
        if lastOutcome?.kind == .needsSignIn { return nil }
        let quiet = changedAt.addingTimeInterval(quietPeriod)
        guard let lastOutcome else { return quiet }
        return max(quiet, lastOutcome.date.addingTimeInterval(changeSpacing))
    }

    /// Whether the last copy already carried a favorite change of
    /// `eventNumber` sent at `changedAt`. A copy's own sync announces the
    /// changes it sends, and copying them again would be a second copy of
    /// the same favorites.
    static func hasCopied(changeAt changedAt: Date, eventNumber: Int, lastOutcome: Outcome?) -> Bool {
        guard let lastOutcome, lastOutcome.kind == .copied, lastOutcome.eventNumber == eventNumber,
              let until = lastOutcome.includesChangesUntil
        else { return false }
        return changedAt <= until
    }

    /// Why a copy didn't finish, in words a person can act on. Server
    /// messages are for engineers and never shown.
    enum FailureReason: String, Codable, Equatable, Sendable, CaseIterable {
        case offline
        case signedOut
        /// The service could not use the Circle.ms connection it keeps:
        /// Circle.ms refused to renew it, or could not be reached to. The
        /// service does not say which yet (profile-v2 §7), so the page
        /// offers Sign In Again without claiming it is needed.
        case circlemsConnection
        case unavailable

        var text: String {
            switch self {
            case .offline:
                String(localized: "Check your connection, then try Copy Now.", table: "Profile")
            case .signedOut:
                String(localized: "Sign in to ComiNavi again to copy.", table: "Profile")
            case .circlemsConnection:
                String(localized: "Try Copy Now later. If this keeps happening, sign in again.", table: "Profile")
            case .unavailable:
                String(localized: "The copy didn't go through. Try again later.", table: "Profile")
            }
        }
    }

    static func failureReason(_ error: Error) -> FailureReason {
        if error is URLError { return .offline }
        switch error {
        case CominaviServiceError.notLoggedIn, CominaviServiceError.authenticationStorageUnavailable:
            return .signedOut
        case CominaviServiceError.server(_, _, let status) where status == 401:
            return .signedOut
        case CominaviServiceError.server(let code, _, _) where code == "provider_credential_unavailable":
            return .circlemsConnection
        default:
            return .unavailable
        }
    }

    /// The service answers 401 or 403 when Circle.ms no longer accepts the
    /// stored connection. A ComiNavi session problem is a different error.
    static func asksForSignIn(_ error: Error) -> Bool {
        if case CominaviServiceError.server(let code, _, let status) = error {
            return code.hasPrefix("circlems") && (status == 401 || status == 403)
        }
        return false
    }

    private func record(_ outcome: Outcome) {
        lastOutcome = outcome
        if let data = try? JSONEncoder().encode(outcome) {
            defaults.set(data, forKey: Self.outcomeKey(userID))
        }
    }

    private static func enabledKey(_ userID: String) -> String {
        AccountDefaults.key("circlems-copy.enabled", publicUserID: userID)
    }

    private static func outcomeKey(_ userID: String) -> String {
        AccountDefaults.key("circlems-copy.outcome", publicUserID: userID)
    }
}

extension CirclemsCopyStore {
    private static var stores: [String: CirclemsCopyStore] = [:]

    /// The store of the signed-in account.
    static func shared(for userID: String) -> CirclemsCopyStore {
        if let store = stores[userID] { return store }
        let store = CirclemsCopyStore(userID: userID)
        stores[userID] = store
        return store
    }

    /// Account deletion: the stored choice and result are removed with the
    /// account's other values, so the store that read them goes too.
    static func forget(userID: String) {
        stores[userID] = nil
    }
}
