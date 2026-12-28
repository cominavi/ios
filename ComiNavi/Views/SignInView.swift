//
//  SignInView.swift
//  ComiNavi
//
//  Created by Galvin Gao on 9/12/24.
//

import AuthenticationServices
import GoogleSignIn
import SpriteKit
import SwiftUI
import UIKit

enum DemoState {
    case anonymous
    case authenticating
}

/// The part of a sign-in attempt that is running, shown under the button so a
/// slow attempt is not a silent spinner.
enum SignInStep: Equatable {
    case openingBrowser
    case verifying
    case loadingProfile

    var title: LocalizedStringResource {
        switch self {
        case .openingBrowser: "Opening Circle.ms…"
        case .verifying: "Verifying your account…"
        case .loadingProfile: "Loading your profile…"
        }
    }
}

struct ConventionFloorBlockCoordinate: Hashable {
    let column: Int
    let row: Int

    func distance(to other: Self) -> Int {
        abs(column - other.column) + abs(row - other.row)
    }
}

enum ConventionFloorRoutePlanning {
    static let targetBlockDistance = 2

    static func distance(
        fromIntersectionColumn column: Int,
        row: Int,
        to block: ConventionFloorBlockCoordinate
    ) -> Int {
        let adjacentBlocks = [
            ConventionFloorBlockCoordinate(column: column, row: row),
            ConventionFloorBlockCoordinate(column: column + 1, row: row),
            ConventionFloorBlockCoordinate(column: column, row: row + 1),
            ConventionFloorBlockCoordinate(column: column + 1, row: row + 1),
        ]
        return 1 + (adjacentBlocks.map { $0.distance(to: block) }.min() ?? 0)
    }

    static func preferredCandidateIndices(
        for distances: [Int],
        targetDistance: Int = targetBlockDistance
    ) -> [Int] {
        let exactMatches = distances.indices.filter { distances[$0] == targetDistance }
        if !exactMatches.isEmpty {
            return exactMatches
        }

        let fartherDistances = distances.filter { $0 > targetDistance }
        if let nearestFallback = fartherDistances.min() {
            return distances.indices.filter { distances[$0] == nearestFallback }
        }

        return Array(distances.indices)
    }
}

private enum SignInError: LocalizedError {
    case environmentChanged

    var errorDescription: String? {
        switch self {
        case .environmentChanged:
            String(
                localized: "The sign-in response couldn't be verified. Please try again."
            )
        }
    }
}

/// Controls whether the next Circle.ms `ASWebAuthenticationSession` uses an
/// ephemeral (incognito) browser session.
///
/// Ordinary first-time sign-in reuses Safari's session so attendees who are
/// already signed in to Circle.ms, or who just registered in Safari, do not
/// have to re-enter credentials. After an explicit sign-out, the next sign-in
/// uses an ephemeral session so they can switch accounts cleanly.
struct CirclemsBrowserSessionPreference {
    static let storageKey = "cominavi.auth.preferEphemeralNextCirclemsSession"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var prefersEphemeralSession: Bool {
        defaults.bool(forKey: Self.storageKey)
    }

    func markSignedOut() {
        defaults.set(true, forKey: Self.storageKey)
    }

    func markAuthorizationFailed() {
        defaults.set(true, forKey: Self.storageKey)
    }

    func recordCompletedAuthentication() {
        defaults.set(false, forKey: Self.storageKey)
    }
}

@MainActor
final class SignInViewModel: NSObject, ObservableObject,
    ASWebAuthenticationPresentationContextProviding
{
    @Published var state: DemoState = .anonymous
    @Published var step: SignInStep?
    @Published var authenticationError: String?
    private var authenticationSession: ASWebAuthenticationSession?
    private var authenticationSessionID: UUID?
    private var authenticationTask: Task<Void, Never>?
    /// Identifies the running attempt so a cancelled attempt that finishes late
    /// cannot reset the state of a newer one.
    private var authenticationAttemptID: UUID?
    private var observation: Workflow?
    private let appleProvider = AppleSignInAuthorizationProvider()

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? ASPresentationAnchor()
    }

    func signIn() {
        guard state == .anonymous else { return }
        AppTrack.userIntent(
            .authenticationStarted,
            data: ["provider": "circlems", "trigger": "manual"]
        )
        authenticateWithCirclems(opensBrowser: true)
    }

    private func authenticateWithCirclems(opensBrowser: Bool) {
        let flow = try? AppData.pendingCirclemsAuthorizationFlow()
        let wasSubmitted = flow?.purpose == .authenticate && flow?.submissionAttemptedAt != nil
        startAuthentication(provider: .circlems, resumed: !opensBrowser, initialStep: .openingBrowser, isCancellation: isCancellation) {
            try await Self.attemptCirclemsSignIn(
                continuingSubmittedFlow: wasSubmitted,
                opensBrowser: opensBrowser
            ) {
                self.step = .openingBrowser
                _ = try await self.perform(
                    purpose: .authenticate,
                    expectedPublicUserID: nil
                )
            }
        }
    }

    /// Runs `attempt`. When it only learned that the flow of an earlier
    /// attempt is dead, that flow is gone now: a tap goes on to a new sign-in
    /// in the browser at once, and a launch, which nobody asked to sign in,
    /// ends without an error.
    static func attemptCirclemsSignIn(
        continuingSubmittedFlow: Bool,
        opensBrowser: Bool,
        attempt: @MainActor () async throws -> Void
    ) async throws {
        do {
            try await attempt()
        } catch where continuingSubmittedFlow && CirclemsAuthorizationFlow.isUnavailable(error) {
            guard opensBrowser else { throw CancellationError() }
            try Task.checkCancellation()
            try await attempt()
        }
    }

    /// Stops the running sign-in attempt and returns to the signed-out state.
    /// A durable authorization flow stays stored, so the next attempt resumes
    /// it instead of starting a second provider sign-in.
    func cancelAuthentication() {
        guard state == .authenticating else { return }
        observation?.finish(.cancelled)
        observation = nil
        authenticationAttemptID = nil
        authenticationTask?.cancel()
        authenticationTask = nil
        authenticationSession?.cancel()
        authenticationSession = nil
        authenticationSessionID = nil
        state = .anonymous
        step = nil
    }

    private func startAuthentication(
        provider: LoginProvider, resumed: Bool, invitation: Bool = false,
        initialStep: SignInStep,
        isCancellation: @escaping @MainActor (Error) -> Bool,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        let attemptID = UUID()
        let trace = Workflow(.auth, [.resumed: resumed ? 1 : 0, .invitation: invitation ? 1 : 0], provider: provider)
        observation = trace
        authenticationAttemptID = attemptID
        state = .authenticating
        step = initialStep
        authenticationError = nil
        authenticationTask = Task {
            do {
                try await Workflow.$current.withValue(trace) { try await operation() }
                guard authenticationAttemptID == attemptID else { return }
                trace.phase("auth.profile")
                step = .loadingProfile
                await Workflow.$current.withValue(trace) {
                    await AppData.profileStore.openStoredSession()
                    await AppData.profileStore.load()
                }
                let profile = AppData.profileStore
                let userID = profile.profile?.id
                let epoch = Telemetry.shared.accountEpoch
                let confirmed = await CominaviServiceClient.shared.confirmsSignIn(trace, userID: userID)
                guard authenticationAttemptID == attemptID, !Task.isCancelled else { return }
                if !profile.isIdentityVerified {
                    trace.finish(.profilePending)
                } else if confirmed, profile.profile?.id == userID, epoch == Telemetry.shared.accountEpoch {
                    trace.finish(.verified)
                } else {
                    trace.finish(.interrupted)
                }
                finishAuthentication(attemptID)
            } catch {
                guard authenticationAttemptID == attemptID else { return }
                trace.finish(isCancellation(error) ? .cancelled : .failure(error))
                finishAuthentication(attemptID)
                if isCancellation(error) || error is CancellationError { return }
                authenticationError = Self.message(for: error)
            }
        }
    }

    /// The line under "Couldn't sign in". A network error said "The
    /// operation couldn't be completed. (NSURLErrorDomain error -1009.)",
    /// which tells the person nothing (cominavi/cominavi#110 PA26).
    nonisolated static func message(for error: Error) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
             .internationalRoamingOff, .callIsActive:
            return String(localized: "You're offline. Connect to the internet and try again.")
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .resourceUnavailable, .badServerResponse:
            return String(localized: "ComiNavi couldn't reach its server. Try again in a moment.")
        default:
            return error.localizedDescription
        }
    }

    private func finishAuthentication(_ attemptID: UUID) {
        guard authenticationAttemptID == attemptID else { return }
        observation = nil
        authenticationAttemptID = nil
        authenticationTask = nil
        state = .anonymous
        step = nil
    }

    func resumePendingSignInIfNeeded() {
        guard state == .anonymous,
              let flow = try? AppData.pendingCirclemsAuthorizationFlow(),
              flow.purpose == .authenticate,
              flow.isReadyToComplete
        else { return }
        AppTrack.userIntent(
            .authenticationStarted,
            data: ["provider": "circlems", "trigger": "resume"]
        )
        authenticateWithCirclems(opensBrowser: false)
    }

    func signInWithGoogle(
        resumed: Bool = false,
        entryContext: GoogleAuthenticationFlow.EntryContext,
        invitationToken: String? = nil
    ) {
        guard state == .anonymous else { return }
        if entryContext == .invitation {
            guard let invitationToken,
                  SharedPlanInvitationLink.isValid(token: invitationToken)
            else { return }
        }
        AppTrack.userIntent(
            .authenticationStarted,
            data: [
                "provider": "google",
                "entry_context": entryContext.rawValue,
                "trigger": resumed ? "resume" : "manual",
            ]
        )
        startAuthentication(provider: .google, resumed: resumed, invitation: entryContext == .invitation,
                            initialStep: .verifying, isCancellation: isGoogleCancellation) {
            try await self.performGoogleAuthentication(
                entryContext: entryContext,
                invitationToken: invitationToken
            )
        }
    }

    func resumePendingGoogleAuthenticationIfNeeded(
        entryContext: GoogleAuthenticationFlow.EntryContext,
        invitationToken: String? = nil
    ) {
        guard state == .anonymous,
              let flow = try? AppData.pendingGoogleAuthenticationFlow(),
              flow.entryContext == entryContext,
              flow.isReadyToAuthenticate,
              (flow.submissionAttemptedAt != nil
                  || flow.entryGrantExpiresAt.map({ $0 > Date() }) == true)
        else { return }
        signInWithGoogle(
            resumed: true,
            entryContext: entryContext,
            invitationToken: invitationToken
        )
    }

    func signInWithApple(
        resumed: Bool = false,
        entryContext: AppleAuthenticationFlow.EntryContext,
        invitationToken: String? = nil
    ) {
        guard state == .anonymous else { return }
        if entryContext == .invitation {
            guard let invitationToken,
                  SharedPlanInvitationLink.isValid(token: invitationToken)
            else { return }
        }
        AppTrack.userIntent(
            .authenticationStarted,
            data: [
                "provider": "apple",
                "entry_context": entryContext.rawValue,
                "trigger": resumed ? "resume" : "manual",
            ]
        )
        startAuthentication(provider: .apple, resumed: resumed, invitation: entryContext == .invitation,
                            initialStep: .verifying, isCancellation: isAppleCancellation) {
            try await self.performAppleAuthentication(
                entryContext: entryContext,
                invitationToken: invitationToken
            )
        }
    }

    func resumePendingAppleAuthenticationIfNeeded(
        entryContext: AppleAuthenticationFlow.EntryContext,
        invitationToken: String? = nil
    ) {
        guard state == .anonymous,
              let flow = try? AppData.pendingAppleAuthenticationFlow(),
              flow.entryContext == entryContext,
              flow.isReadyToAuthenticate,
              (flow.submissionAttemptedAt != nil
                  || flow.entryGrantExpiresAt.map({ $0 > Date() }) == true)
        else { return }
        signInWithApple(
            resumed: true,
            entryContext: entryContext,
            invitationToken: invitationToken
        )
    }

    func linkCirclems(publicUserID: String) async throws -> CominaviUserProfile {
        guard state == .anonymous else {
            throw CirclemsAuthorizationFlowError.flowPending
        }
        AppTrack.userIntent(
            .identityLinkStarted,
            data: ["provider": "circlems"]
        )
        state = .authenticating
        defer {
            state = .anonymous
            step = nil
        }
        let trace = Workflow(.link, provider: .circlems)
        observation = trace
        defer { observation = nil }
        do {
            let result = try await Workflow.$current.withValue(trace) {
                try await perform(purpose: .link, expectedPublicUserID: publicUserID)
            }
            trace.finish(.success)
            return result
        } catch {
            trace.finish(isCancellation(error) ? .cancelled : .failure(error))
            throw error
        }
    }

    private func perform(
        purpose: CirclemsAuthorizationFlow.Purpose,
        expectedPublicUserID: String?
    ) async throws -> CominaviUserProfile {
        let environment = AppEnvironment.current
        let trace = observation
        trace?.phase("auth.entry")
        var flow = try AppData.prepareCirclemsAuthorizationFlow(
            purpose: purpose,
            expectedPublicUserID: expectedPublicUserID
        )
        do {
            var publication: CirclemsAuthorizationPublication
            if flow.authorizationURL == nil {
                switch purpose {
                case .authenticate:
                    publication = try await CominaviServiceClient.shared
                        .startCirclemsAuthentication(flow)
                case .link:
                    publication = try await CominaviServiceClient.shared
                        .startCirclemsLink(flow)
                }
                flow = publication.flow
                guard environment.storageNamespace == AppEnvironment.current.storageNamespace else {
                    throw SignInError.environmentChanged
                }
            } else {
                publication = try await CominaviServiceClient.shared
                    .circlemsAuthorizationPublication(for: flow)
            }

            if !flow.isReadyToComplete {
                guard let authorizationURL = flow.authorizationURL else {
                    throw CominaviServiceError.invalidResponse
                }
                trace?.phase("auth.browser")
                let callback = try await openBrowser(
                    authorizationURL,
                    callbackScheme: environment.oauthCallbackScheme,
                    prefersEphemeral: CirclemsBrowserSessionPreference().prefersEphemeralSession
                )
                guard environment.storageNamespace == AppEnvironment.current.storageNamespace else {
                    throw SignInError.environmentChanged
                }
                trace?.phase("auth.callback")
                step = .verifying
                publication = try await CominaviServiceClient.shared
                    .recordCirclemsAuthorizationCallback(
                        callback,
                        callbackScheme: environment.oauthCallbackScheme,
                        publication: publication
                    )
                flow = publication.flow
            }

            step = .verifying
            publication = try await CominaviServiceClient.shared
                .recordCirclemsAuthorizationSubmission(for: publication)
            flow = publication.flow

            trace?.phase("auth.exchange")
            let profile: CominaviUserProfile
            let receipt: CirclemsCredentialReceipt
            switch purpose {
            case .authenticate:
                let completion = try await CominaviServiceClient.shared
                    .completeCirclemsAuthentication(flow)
                guard let completedProfile = completion.session.user else {
                    throw CominaviServiceError.invalidResponse
                }
                profile = completedProfile
                receipt = completion.credentialReceipt
            case .link:
                let completion = try await CominaviServiceClient.shared
                    .completeCirclemsLink(flow)
                profile = completion.profile
                receipt = completion.credentialReceipt
            }
            try AppData.finalizeCirclemsAuthorizationFlow(
                flow,
                receipt: receipt,
                profile: profile
            )
            try await CominaviServiceClient.shared.clearCirclemsAuthorizationCompletion(
                flowRequestID: flow.requestID
            )
            return profile
        } catch {
            if let flowError = error as? CirclemsAuthorizationFlowError,
               flowError == .authorizationFailed
            {
                CirclemsBrowserSessionPreference().markAuthorizationFailed()
            }
            if isCancellation(error) || flow.isEnded(by: error) {
                try? AppData.clearCirclemsAuthorizationFlow(flow)
            }
            throw error
        }
    }

    private func performGoogleAuthentication(
        entryContext: GoogleAuthenticationFlow.EntryContext,
        invitationToken: String?
    ) async throws {
        let trace = observation
        trace?.phase("auth.entry")
        var flow = try AppData.prepareGoogleAuthenticationFlow(
            entryContext: entryContext
        )
        do {
            var publication: GoogleAuthenticationPublication
            if flow.entryGrant == nil {
                switch entryContext {
                case .invitation:
                    guard let invitationToken else {
                        throw GoogleAuthenticationFlowError.unavailable
                    }
                    publication = try await CominaviServiceClient.shared.googleEntryGrant(
                        for: flow,
                        invitationToken: invitationToken
                    )
                    flow = publication.flow
                case .special:
                    guard let authorizationURL = GoogleSpecialEntryLink.authorizationURL(
                        nonce: flow.nonce
                    ) else { throw GoogleAuthenticationFlowError.unavailable }
                    publication = try await CominaviServiceClient.shared
                        .googleAuthenticationPublication(for: flow)
                    trace?.phase("auth.browser")
                    let callback = try await openBrowser(
                        authorizationURL,
                        callbackScheme: AppEnvironment.current.oauthCallbackScheme,
                        prefersEphemeral: true
                    )
                    trace?.phase("auth.callback")
                    publication = try await CominaviServiceClient.shared
                        .recordGoogleEntryGrantCallback(
                            callback,
                            publication: publication
                        )
                    flow = publication.flow
                }
            } else {
                publication = try await CominaviServiceClient.shared
                    .googleAuthenticationPublication(for: flow)
            }
            if flow.idToken == nil {
                trace?.phase("auth.provider")
                let provider = try GoogleSignInIDTokenProvider()
                let idToken = try await provider.idToken(nonce: flow.nonce)
                publication = try await CominaviServiceClient.shared.recordGoogleIDToken(
                    idToken,
                    publication: publication
                )
                flow = publication.flow
            }
            publication = try await CominaviServiceClient.shared
                .recordGoogleAuthenticationSubmission(for: publication)
            flow = publication.flow
            trace?.phase("auth.exchange")
            let authentication = try await CominaviServiceClient.shared
                .authenticateWithGoogle(flow)
            guard authentication.googleAuthenticationCompletion
                == GoogleAuthenticationCompletionMarker(
                    flowRequestID: flow.requestID,
                    publicUserID: authentication.user?.id ?? ""
                )
            else { throw CominaviServiceError.invalidResponse }
            try AppData.clearGoogleAuthenticationFlow()
            try await CominaviServiceClient.shared.clearGoogleAuthenticationCompletion(
                flowRequestID: flow.requestID
            )
        } catch {
            SpecialEntryAuthenticationState.settleFailedSignIn(
                error,
                googleFlow: flow,
                clear: AppData.clearGoogleAuthenticationFlow
            )
            throw error
        }
    }

    private func performAppleAuthentication(
        entryContext: AppleAuthenticationFlow.EntryContext,
        invitationToken: String?
    ) async throws {
        let trace = observation
        trace?.phase("auth.entry")
        var flow = try AppData.prepareAppleAuthenticationFlow(entryContext: entryContext)
        do {
            var publication: AppleAuthenticationPublication
            if flow.entryGrant == nil {
                switch entryContext {
                case .invitation:
                    guard let invitationToken else {
                        throw AppleAuthenticationFlowError.unavailable
                    }
                    publication = try await CominaviServiceClient.shared.appleEntryGrant(
                        for: flow,
                        invitationToken: invitationToken
                    )
                    flow = publication.flow
                case .special:
                    guard let authorizationURL = AppleSpecialEntryLink.authorizationURL(
                        nonce: flow.nonce
                    ) else { throw AppleAuthenticationFlowError.unavailable }
                    publication = try await CominaviServiceClient.shared
                        .appleAuthenticationPublication(for: flow)
                    trace?.phase("auth.browser")
                    let callback = try await openBrowser(
                        authorizationURL,
                        callbackScheme: AppEnvironment.current.oauthCallbackScheme,
                        prefersEphemeral: true
                    )
                    trace?.phase("auth.callback")
                    publication = try await CominaviServiceClient.shared
                        .recordAppleEntryGrantCallback(callback, publication: publication)
                    flow = publication.flow
                }
            } else {
                publication = try await CominaviServiceClient.shared
                    .appleAuthenticationPublication(for: flow)
            }
            if flow.identityToken == nil || flow.authorizationCode == nil {
                trace?.phase("auth.provider")
                let credential = try await appleProvider.credential(nonce: flow.nonce)
                publication = try await CominaviServiceClient.shared.recordAppleCredential(
                    credential,
                    publication: publication
                )
                flow = publication.flow
            }
            publication = try await CominaviServiceClient.shared
                .recordAppleAuthenticationSubmission(for: publication)
            flow = publication.flow
            trace?.phase("auth.exchange")
            let authentication = try await CominaviServiceClient.shared
                .authenticateWithApple(flow)
            guard authentication.appleAuthenticationCompletion
                == AppleAuthenticationCompletionMarker(
                    flowRequestID: flow.requestID,
                    publicUserID: authentication.user?.id ?? ""
                )
            else { throw CominaviServiceError.invalidResponse }
            try AppData.clearAppleAuthenticationFlow()
            try await CominaviServiceClient.shared.clearAppleAuthenticationCompletion(
                flowRequestID: flow.requestID
            )
        } catch {
            SpecialEntryAuthenticationState.settleFailedSignIn(
                error,
                appleFlow: flow,
                clear: AppData.clearAppleAuthenticationFlow
            )
            throw error
        }
    }

    private func openBrowser(
        _ url: URL,
        callbackScheme: String,
        prefersEphemeral: Bool
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let gate = SingleShotBrowserContinuation(continuation)
            let sessionID = UUID()
            let session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(callbackScheme)
            ) { [weak self] responseURL, error in
                Task { @MainActor in
                    if self?.authenticationSessionID == sessionID {
                        self?.authenticationSession = nil
                        self?.authenticationSessionID = nil
                    }
                    gate.resume(responseURL: responseURL, error: error)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = prefersEphemeral
            authenticationSession = session
            authenticationSessionID = sessionID
            if !session.start() {
                if authenticationSessionID == sessionID {
                    authenticationSession = nil
                    authenticationSessionID = nil
                }
                gate.resume(responseURL: nil, error: CominaviServiceError.invalidResponse)
            }
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == ASWebAuthenticationSessionError.errorDomain
            && value.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
    }

    private func isGoogleCancellation(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == kGIDSignInErrorDomain
            && value.code == GIDSignInError.canceled.rawValue
    }

    private func isAppleCancellation(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == ASAuthorizationError.errorDomain
            && value.code == ASAuthorizationError.canceled.rawValue
    }
}

/// Ensures `SignInViewModel.openBrowser` resumes its continuation at most once
/// even if `ASWebAuthenticationSession` invokes its completion handler multiple
/// times or `start()` fails synchronously (Sentry COMINAVI-1K).
final class SingleShotBrowserContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?

    init(_ continuation: CheckedContinuation<URL, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(responseURL: URL?, error: Error?) -> Bool {
        let pending: CheckedContinuation<URL, Error>? = lock.withLock {
            let current = continuation
            continuation = nil
            return current
        }
        guard let pending else { return false }
        if let error {
            pending.resume(throwing: error)
        } else if let responseURL {
            pending.resume(returning: responseURL)
        } else {
            pending.resume(throwing: CominaviServiceError.invalidResponse)
        }
        return true
    }
}

/// Why the sign-in screen is showing. A person whose session expired sees a
/// short notice and their previous name instead of the first-launch welcome.
enum SignInReason: Equatable {
    case firstLaunch
    case sessionExpired(message: String?, displayName: String?)

    /// Each sign-in attempt sets `requiresReauthentication` before the browser
    /// opens, so after a cancel it is set for a person who never signed in
    /// too. Only an account on this device or a message about the session
    /// shows that there was a session to renew.
    @MainActor
    init(profileStore: CominaviProfileStore) {
        let displayName = profileStore.profile?.displayName
        let message = profileStore.issueMessage
        guard profileStore.requiresReauthentication,
              profileStore.profile != nil || message != nil
        else {
            self = .firstLaunch
            return
        }
        self = .sessionExpired(message: message, displayName: displayName)
    }
}

struct SignInView: View {
    private static let demoUnlockTapCount = 10
    /// A sign-in attempt that runs longer than this offers a Cancel button.
    private static let cancelDelay: Duration = .seconds(15)

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title) private var scaledLogoSize = 60.0
    /// Half the cap height of `.body`. It moves a row icon up from the text
    /// baseline to the middle of the first line.
    @ScaledMetric(relativeTo: .body) private var bodyCapHalfHeight = 6.0
    @ScaledMetric(relativeTo: .headline) private var googleGlyphSize = IconSize.inline
    /// Matches the 50 pt minimum of a large `ActionButtonStyle`, so Sign in
    /// with Apple keeps the same size as Sign in with Google.
    @ScaledMetric(relativeTo: .headline) private var appleButtonHeight = 50.0
    @StateObject private var vm = SignInViewModel()
    @State private var logoTapCount = 0
    @State private var isDemoDataUnlocked = false
    @State private var canCancelAuthentication = false
    private let reason: SignInReason?
    private let onUseDemoData: (() -> Void)?
    private let googleInvitation: SharedPlanInvitationInbox.Pending?
    private let googleSpecialEntry: Bool

    /// - Parameter reason: Pass a value to override the reason that the shared
    ///   profile store reports, for example in previews.
    init(
        reason: SignInReason? = nil,
        onUseDemoData: (() -> Void)? = nil,
        googleInvitation: SharedPlanInvitationInbox.Pending? = nil,
        googleSpecialEntry: Bool = false
    ) {
        self.reason = reason
        self.onUseDemoData = onUseDemoData
        self.googleInvitation = googleInvitation
        self.googleSpecialEntry = googleSpecialEntry
    }

    private var resolvedReason: SignInReason {
        reason ?? SignInReason(profileStore: AppData.profileStore)
    }

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    private var topSpacing: CGFloat {
        if isRegularWidth || dynamicTypeSize.isAccessibilitySize {
            return Spacing.xxLarge
        }
        return Spacing.xxxLarge
    }

    /// The logo grows with Dynamic Type up to 72 pt. Beyond that it only
    /// pushes the sign-in button below the fold, so it stops growing.
    private var logoSize: CGFloat {
        min(scaledLogoSize, 72)
    }

    var body: some View {
        let reason = resolvedReason
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    // iPhone keeps the actions in thumb reach at the bottom.
                    // iPad centers one readable column instead of stretching it.
                    // At accessibility sizes the content is already taller than
                    // the screen, so a short top gap keeps the button closer.
                    Spacer(minLength: topSpacing)

                    content(reason: reason)
                        .frame(maxWidth: ReadableWidth.form, alignment: .leading)
                        .background { contentScrim }
                        .frame(maxWidth: .infinity)

                    if isRegularWidth {
                        Spacer(minLength: Spacing.xxLarge)
                    }
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: max(0, proxy.size.height - Spacing.xxLarge * 2)
                )
                .padding(.horizontal, Spacing.screenGutter)
                .padding(.vertical, Spacing.xxLarge)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background {
                Color(uiColor: .systemBackground)
                    .ignoresSafeArea()

                ConventionFloorBackdrop()
            }
        }
        .task {
            vm.resumePendingSignInIfNeeded()
            if let googleInvitation {
                vm.resumePendingAppleAuthenticationIfNeeded(
                    entryContext: .invitation,
                    invitationToken: googleInvitation.token
                )
                vm.resumePendingGoogleAuthenticationIfNeeded(
                    entryContext: .invitation,
                    invitationToken: googleInvitation.token
                )
            } else if googleSpecialEntry {
                vm.resumePendingAppleAuthenticationIfNeeded(entryContext: .special)
                vm.resumePendingGoogleAuthenticationIfNeeded(entryContext: .special)
            }
        }
        .task(id: vm.state) {
            canCancelAuthentication = false
            guard vm.state == .authenticating else { return }
            try? await Task.sleep(for: Self.cancelDelay)
            guard !Task.isCancelled, vm.state == .authenticating else { return }
            canCancelAuthentication = true
        }
    }

    private func content(reason: SignInReason) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sectionGap) {
            VStack(alignment: .leading, spacing: Spacing.large) {
                brandMark
                hero(reason: reason)
            }

            switch reason {
            case .firstLaunch:
                valueRows
            case .sessionExpired(let message, _):
                sessionExpiredNotice(
                    message: message
                        ?? CominaviServiceError.notLoggedIn.localizedDescription
                )
            }

            actions

            finePrint
        }
    }

    /// The sign-in button and everything that belongs to one attempt: its
    /// progress, the optional demo, Apple and Google entries, and the last error.
    private var actions: some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            loginButton

            authenticationProgress

            if isDemoDataUnlocked, let onUseDemoData {
                Button(action: onUseDemoData) {
                    LucideLabel("Continue with demo data", icon: "externaldrive")
                }
                .buttonStyle(ActionButtonStyle(role: .secondary, size: .large))
                .disabled(vm.state == .authenticating)
                .accessibilityIdentifier("sign-in-demo-data")
            }

            // App Review Guideline 4.8: wherever Google is reachable, Sign in
            // with Apple sits beside it as an equivalent option. Both stay
            // behind the invitation or special-entry gate.
            if let googleInvitation {
                appleLoginButton(invitation: googleInvitation)
                if GoogleSignInConfiguration.load() != nil {
                    googleLoginButton(invitation: googleInvitation)
                }
            } else if googleSpecialEntry {
                appleLoginButton(invitation: nil)
                if GoogleSignInConfiguration.load() != nil {
                    googleLoginButton(invitation: nil)
                }
            }

            if let authenticationError = vm.authenticationError {
                authenticationErrorBanner(authenticationError)
            }
        }
    }

    private var finePrint: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            circlemsExplanation

            Text("ComiNavi is an unofficial app. It is not affiliated with Comic Market or Circle.ms.")
                .font(.meta)
                .foregroundStyle(.secondary)
                .wrapsFully()
        }
    }

    /// A soft background fill behind the text, so the moving booth highlights
    /// of the backdrop never cross the headline or the explanation.
    private var contentScrim: some View {
        RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
            .fill(Color(uiColor: .systemBackground).opacity(0.9))
            .padding(-Spacing.xLarge)
            .blur(radius: Spacing.large)
            .accessibilityHidden(true)
    }

    private var brandMark: some View {
        LogoShape()
            .fill(.primary)
            .frame(width: logoSize, height: logoSize)
            // The gaps between the thin bars are part of the tap target too.
            .contentShape(.rect)
            .onTapGesture(perform: recordLogoTap)
            .accessibilityLabel("ComiNavi")
            .accessibilityIdentifier("sign-in-logo")
    }

    private func recordLogoTap() {
        guard onUseDemoData != nil, !isDemoDataUnlocked else { return }
        logoTapCount += 1
        if logoTapCount >= Self.demoUnlockTapCount {
            isDemoDataUnlocked = true
        }
    }

    private func hero(reason: SignInReason) -> some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            switch reason {
            case .firstLaunch:
                heroTitle("Welcome to ComiNavi!")

                Text("Find circles. Know where they are.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            case .sessionExpired(_, let displayName):
                heroTitle("Sign in again")

                if let displayName, !displayName.isEmpty {
                    Text("You were signed in as \(displayName).")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .wrapsFully()
    }

    /// The hero title is short, so a break inside it reads as a mistake
    /// ("Welcome to / ComiNavi!" on a 330 pt iPhone Duo column). It stays on
    /// one line at the hero size, then on one line at the next smaller text
    /// style, and wraps only when neither fits. No `minimumScaleFactor`: both
    /// sizes are Dynamic Type styles.
    private func heroTitle(_ title: LocalizedStringKey) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(title)
                .font(Self.heroTitleFont)
                .lineLimit(1)
            Text(title)
                .font(Self.compactHeroTitleFont)
                .lineLimit(1)
            Text(title)
                .font(Self.heroTitleFont)
                .wrapsFully()
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
    }

    /// The welcome screen is the one place with a hero title. It keeps the
    /// rounded large title of the brand instead of `Font.sectionTitle`.
    private static let heroTitleFont = Font.system(.largeTitle, design: .rounded, weight: .bold)
    /// The hero title one text style smaller, for a narrow column.
    private static let compactHeroTitleFont = Font.system(.title, design: .rounded, weight: .bold)

    private var valueRows: some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            valueRow("Find any space on the venue map", icon: "map")
            valueRow("Search the circle catalog", icon: "search")
            valueRow("Share purchase plans with friends", icon: "users")
        }
    }

    private func valueRow(_ title: LocalizedStringKey, icon: String) -> some View {
        // The icon starts on the column edge and stays on the first line when
        // the label wraps at large sizes. The scaled metric is read once,
        // because alignment guide closures are Sendable.
        let lift = bodyCapHalfHeight
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.iconToText) {
            LucideIcon(icon, size: IconSize.row)
                .foregroundStyle(Color.accentColor)
                .alignmentGuide(.firstTextBaseline) { dimensions in
                    dimensions[VerticalAlignment.center] + lift
                }

            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
                .wrapsFully()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // One VoiceOver element that reads the label once.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }

    private func sessionExpiredNotice(message: String) -> some View {
        InlineBanner(Text(message), icon: "info.circle", tone: .info)
            .accessibilityIdentifier("sign-in-session-expired")
    }

    private func authenticationErrorBanner(_ message: String) -> some View {
        var text = AttributedString(localized: "Couldn't sign in")
        text.inlinePresentationIntent = .stronglyEmphasized
        text.foregroundColor = Color.primary
        text.append(AttributedString("\n" + message))
        return InlineBanner(Text(text), icon: "exclamationmark.circle", tone: .warning)
            .accessibilityIdentifier("sign-in-authentication-error")
    }

    private var circlemsExplanation: some View {
        Text(
            "Sign in with a Circle.ms account that has Comike Web Catalog Gold access. Circle.ms requires a Gold account for catalog API sign-in. It opens in a secure browser sheet, and ComiNavi never sees your password."
        )
        .font(.meta)
        .foregroundStyle(.secondary)
        .wrapsFully()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The running step of a sign-in attempt, and a Cancel button once the
    /// attempt has run for a while.
    @ViewBuilder
    private var authenticationProgress: some View {
        if vm.state == .authenticating {
            HStack(spacing: Spacing.medium) {
                if let step = vm.step {
                    Text(step.title)
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .wrapsFully()
                        .layoutPriority(1)
                        .accessibilityIdentifier("sign-in-step")
                }

                Spacer(minLength: 0)

                if canCancelAuthentication {
                    Button("Cancel", action: vm.cancelAuthentication)
                        .buttonStyle(.tertiaryAction)
                        .accessibilityIdentifier("sign-in-cancel")
                }
            }
        }
    }

    private var loginButton: some View {
        Button(action: vm.signIn) {
            // Both states share one center, so the label does not jump when
            // the attempt starts.
            HStack(spacing: Spacing.small) {
                if vm.state == .authenticating {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.onAccentFill)

                    Text("Signing in…")
                } else {
                    Text("Sign in with Circle.ms")

                    LucideIcon("arrow.up.right", size: IconSize.inline)
                }
            }
            .contentTransition(.opacity)
        }
        .buttonStyle(ActionButtonStyle(role: .primary, size: .large))
        .disabled(vm.state == .authenticating)
        .accessibilityHint("Opens Circle.ms in a secure browser sheet.")
        .accessibilityIdentifier("sign-in-circlems")
        .animation(.easeInOut(duration: 0.2), value: vm.state == .authenticating)
    }

    private func appleLoginButton(
        invitation: SharedPlanInvitationInbox.Pending?
    ) -> some View {
        let identifier = invitation == nil
            ? "sign-in-apple-special-entry"
            : "sign-in-apple-invitation"
        return AppleSignInControl(
            style: colorScheme == .dark ? .white : .black,
            cornerRadius: Radius.control,
            accessibilityIdentifier: identifier
        ) {
            vm.signInWithApple(
                entryContext: invitation == nil ? .special : .invitation,
                invitationToken: invitation?.token
            )
        }
        // UIKit fixes the button style at creation.
        .id(colorScheme)
        .frame(maxWidth: .infinity, minHeight: appleButtonHeight, maxHeight: appleButtonHeight)
        .allowsHitTesting(vm.state != .authenticating)
        .opacity(vm.state == .authenticating ? 0.45 : 1)
        .accessibilityHint(
            invitation == nil
                ? "Sign in with Apple from the special entry"
                : "Use the invitation to sign in with Apple"
        )
        .accessibilityIdentifier(identifier)
    }

    private func googleLoginButton(
        invitation: SharedPlanInvitationInbox.Pending?
    ) -> some View {
        Button {
            vm.signInWithGoogle(
                entryContext: invitation == nil ? .special : .invitation,
                invitationToken: invitation?.token
            )
        } label: {
            HStack(spacing: Spacing.small) {
                Image(decorative: "simple-icons-google")
                    .resizable()
                    .scaledToFit()
                    .frame(width: googleGlyphSize, height: googleGlyphSize)

                Text("Sign in with Google")
            }
        }
        .buttonStyle(ActionButtonStyle(role: .secondary, size: .large))
        .disabled(vm.state == .authenticating)
        .accessibilityHint(
            invitation == nil
                ? "Sign in with Google from the special entry"
                : "Use the invitation to sign in with Google"
        )
        .accessibilityIdentifier(
            invitation == nil ? "sign-in-google-special-entry" : "sign-in-google-invitation"
        )
    }

}

private struct ConventionFloorBackdrop: View {
    /// The live crowd simulation stops after this long so an unattended sign-in
    /// screen does not keep the GPU busy.
    private static let idleTimeout: Duration = .seconds(20)

    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var accessibilityVoiceOverEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppPowerPolicy.self) private var powerPolicy
    @State private var scene = ConventionFloorScene()
    @State private var isIdle = false

    /// UI tests read the accessibility tree and capture screenshots, so they
    /// always receive the deterministic static floor.
    private static let isUITesting = ProcessInfo.processInfo.arguments.contains {
        $0.hasPrefix("-cominavi-ui-testing")
    }

    /// Low Power Mode also gets the still floor, and the live floor returns
    /// as soon as Low Power Mode turns off.
    private var usesStaticFloor: Bool {
        accessibilityReduceMotion || accessibilityVoiceOverEnabled || Self.isUITesting
            || powerPolicy.pausesNonessentialBackdrop
    }

    private var isSimulationPaused: Bool {
        isIdle || scenePhase != .active
    }

    var body: some View {
        Group {
            if usesStaticFloor {
                StaticConventionFloor()
            } else {
                liveFloor
            }
        }
        .allowsHitTesting(false)
        // SpriteKit publishes every node to the accessibility tree. Collapse the
        // backdrop into one ignored element before hiding it.
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }

    private var liveFloor: some View {
        GeometryReader { proxy in
            SpriteView(
                scene: scene,
                preferredFramesPerSecond: 20,
                options: [
                    .allowsTransparency,
                    .ignoresSiblingOrder,
                    .shouldCullNonVisibleNodes,
                ],
                shouldRender: { _ in
                    !isIdle && UIApplication.shared.applicationState == .active
                }
            )
            .task(
                id: IdleTimerKey(
                    isActive: scenePhase == .active,
                    colorScheme: colorScheme,
                    width: proxy.size.width,
                    height: proxy.size.height
                )
            ) {
                // Any change that needs a fresh frame restarts the idle timer.
                isIdle = false
                guard scenePhase == .active else { return }
                try? await Task.sleep(for: Self.idleTimeout)
                guard !Task.isCancelled else { return }
                isIdle = true
            }
        }
        .onAppear {
            scene.setSimulationPaused(isSimulationPaused)
        }
        .onDisappear {
            scene.setSimulationPaused(true)
        }
        .onChange(of: isSimulationPaused) { _, isPaused in
            scene.setSimulationPaused(isPaused)
        }
        .onChange(of: colorScheme, initial: true) { _, newColorScheme in
            scene.setVeilColor(for: newColorScheme)
        }
    }

    private struct IdleTimerKey: Hashable {
        let isActive: Bool
        let colorScheme: ColorScheme
        let width: CGFloat
        let height: CGFloat
    }
}

/// A still drawing of the booth grid for VoiceOver, Reduce Motion and UI tests.
/// It uses the same proportions as `ConventionFloorScene` without SpriteKit.
private struct StaticConventionFloor: View {
    var body: some View {
        Canvas { context, size in
            let tableShortSide = min(max(size.width / 72, 4.6), 6.4)
            let tableLongSide = tableShortSide * 2.65
            let tableSpacing = tableShortSide * 0.32
            let tablesPerBank = 10
            let blockWidth = tableLongSide * 2 + tableShortSide * 2
            let bankLength =
                CGFloat(tablesPerBank) * tableLongSide
                + CGFloat(tablesPerBank - 1) * tableSpacing
            let blockHeight = bankLength + tableShortSide * 2
            let horizontalStride = blockWidth + tableLongSide * 1.2
            let verticalStride = blockHeight + tableLongSide * 3.25

            let diagonal = (size.width * size.width + size.height * size.height).squareRoot()
            var path = Path()
            var blockY = -diagonal / 2 - verticalStride
            while blockY < diagonal / 2 + verticalStride {
                var blockX = -diagonal / 2 - horizontalStride
                while blockX < diagonal / 2 + horizontalStride {
                    let rightBankX = blockX + blockWidth - tableShortSide
                    for table in 0..<tablesPerBank {
                        let tableY =
                            blockY + tableShortSide
                            + CGFloat(table) * (tableLongSide + tableSpacing)
                        for x in [blockX, rightBankX] {
                            path.addRect(
                                CGRect(
                                    x: x,
                                    y: tableY,
                                    width: tableShortSide,
                                    height: tableLongSide
                                )
                            )
                        }
                    }
                    let endCapX = blockX + tableShortSide
                    for endY in [blockY, blockY + blockHeight - tableShortSide] {
                        path.addRect(
                            CGRect(
                                x: endCapX,
                                y: endY,
                                width: tableLongSide * 2,
                                height: tableShortSide
                            )
                        )
                    }
                    blockX += horizontalStride
                }
                blockY += verticalStride
            }

            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .radians(.pi / 12))
            context.stroke(
                path,
                with: .color(Color(uiColor: .secondaryLabel).opacity(0.22)),
                lineWidth: 1.45
            )
        }
    }
}

@MainActor
private final class ConventionFloorScene: SKScene {
    private let smallAisleCrowdSpacing: CGFloat = 5.5
    private let bigAisleCrowdSpacing: CGFloat = 2.6
    private let deskLineWidth: CGFloat = 1.45
    private let visitorDiameterRange: ClosedRange<CGFloat> = 2.2...3.2
    private let maximumVisitorRadius: CGFloat = 1.6
    private let tableStopOffset: CGFloat = 3.6
    private let trackedUserDiameter: CGFloat = 6.2
    private let trackedUserSpeed: CGFloat = 5.4
    private let leftTrafficProbability: CGFloat = 0.84
    private let veilOpacity: CGFloat = 0.78

    private struct Metrics {
        let tableShortSide: CGFloat
        let tableLongSide: CGFloat
        let tableSpacing: CGFloat
        let tablesPerBank: Int
        let deskColumnsPerBlock: Int
        let bankLength: CGFloat
        let endCapGap: CGFloat
        let narrowAisle: CGFloat
        let bigAisle: CGFloat
        let blockWidth: CGFloat
        let blockHeight: CGFloat
        let horizontalStride: CGFloat
        let verticalStride: CGFloat

        init(canvasWidth: CGFloat) {
            tableShortSide = min(max(canvasWidth / 72, 4.6), 6.4)
            tableLongSide = tableShortSide * 2.65
            tableSpacing = tableShortSide * 0.32
            tablesPerBank = 10
            deskColumnsPerBlock = 2

            endCapGap = tableShortSide * 2
            narrowAisle = tableLongSide * 1.2
            bigAisle = tableLongSide * 3.25
            blockWidth = tableLongSide * 2 + endCapGap

            bankLength =
                CGFloat(tablesPerBank) * tableLongSide
                + CGFloat(tablesPerBank - 1) * tableSpacing
            blockHeight = bankLength + tableShortSide * 2
            horizontalStride = blockWidth + narrowAisle
            verticalStride = blockHeight + bigAisle
        }
    }

    private enum WalkDirection: CaseIterable {
        case north
        case east
        case south
        case west

        var columnOffset: Int {
            switch self {
            case .east: 1
            case .west: -1
            case .north, .south: 0
            }
        }

        var rowOffset: Int {
            switch self {
            case .north: 1
            case .south: -1
            case .east, .west: 0
            }
        }

        var vector: CGVector {
            CGVector(dx: CGFloat(columnOffset), dy: CGFloat(rowOffset))
        }

        var opposite: WalkDirection {
            switch self {
            case .north: .south
            case .east: .west
            case .south: .north
            case .west: .east
            }
        }
    }

    private enum UserSegmentCompletion {
        case arrived(column: Int, row: Int, incoming: WalkDirection)
        case exited(column: Int, row: Int, outgoing: WalkDirection)
        case enteredDestinationCorridor(DeskRoute)
        case reachedDestinationLane(DeskRoute)
        case reachedDestination(DeskRoute)
        case returnedToAisle(DeskRoute)
        case returnedToIntersection(column: Int, row: Int, incoming: WalkDirection)
    }

    private struct UserSegment {
        let start: CGPoint
        let control: CGPoint?
        let end: CGPoint
        let length: CGFloat
        let completion: UserSegmentCompletion
    }

    private struct DeskStop {
        let id: Int
        let block: ConventionFloorBlockCoordinate
        let aisleCenterX: CGFloat
        let y: CGFloat
        let stopPoint: CGPoint
        let tableRect: CGRect
    }

    private struct DeskRoute {
        let destination: DeskStop
        let aisleColumn: Int
        let approachRow: Int
        let approachDirection: WalkDirection
        let outboundLanePoint: CGPoint
        let returnLanePoint: CGPoint
    }

    private struct CrowdContinuation {
        let destinationColumn: Int
        let destinationRow: Int
        let incoming: WalkDirection
        let destinationPoint: CGPoint
    }

    private struct DeskVisit {
        let lanePoint: CGPoint
        let stopPoint: CGPoint
        let continuation: CrowdContinuation
        let dwellDuration: TimeInterval
    }

    private enum CrowdSegmentCompletion {
        case arrived(column: Int, row: Int, incoming: WalkDirection)
        case exited(column: Int, row: Int, outgoing: WalkDirection, laneSeed: Int)
        case reachedDeskLane(DeskVisit)
        case reachedDesk(DeskVisit)
        case returnedFromDesk(DeskVisit)
    }

    private struct CrowdSegment {
        let start: CGPoint
        let control: CGPoint?
        let end: CGPoint
        let length: CGFloat
        let completion: CrowdSegmentCompletion
    }

    private enum CrowdState {
        case moving(segment: CrowdSegment, distance: CGFloat)
        case dwelling(visit: DeskVisit, remaining: TimeInterval, elapsed: TimeInterval)
    }

    private struct CrowdAgent {
        let node: SKSpriteNode
        var state: CrowdState
        let speed: CGFloat
        let seed: Int
        var decisions: Int
        var deskVisitCooldown: Int
    }

    private var floorRoot = SKNode()
    private var agents: [CrowdAgent] = []
    private var deskStops: [DeskStop] = []
    private var previousUpdateTime: TimeInterval?
    private var activeMetrics: Metrics?

    private var cameraNode = SKCameraNode()
    private var veilNode = SKSpriteNode()
    private var trackedUserNode = SKSpriteNode()
    private var trackedUserSegment: UserSegment?
    private var trackedUserSegmentDistance: CGFloat = 0
    private var trackedUserTangent = CGVector(dx: 1, dy: 0)
    private var trackedUserDwellRemaining: TimeInterval = 0
    private var currentDeskRoute: DeskRoute?
    private var plannedDirections: [WalkDirection] = []
    private var plannedDeskStops: [DeskStop] = []
    private var routeCandidateStops: [DeskStop] = []
    private var visitedDeskIDs: Set<Int> = []
    private var plannedDeskHighlights: [SKShapeNode] = []
    private var intersectionXs: [CGFloat] = []
    private var intersectionYs: [CGFloat] = []
    private var allowedUserColumns: ClosedRange<Int> = 0...0
    private var allowedUserRows: ClosedRange<Int> = 0...0
    private var turnRadius: CGFloat = 5
    private var cameraHasSettled = false

    private lazy var visitorTexture: SKTexture = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .linear
        return texture
    }()

    override init(size: CGSize) {
        super.init(size: size)
        configureScene()
    }

    override convenience init() {
        self.init(size: CGSize(width: 1, height: 1))
    }

    @available(*, unavailable)
    required init?(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMove(to view: SKView) {
        view.isOpaque = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.accessibilityElements = []
        rebuildFloor()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 1, size.height > 1 else { return }
        rebuildFloor()
    }

    override func update(_ currentTime: TimeInterval) {
        if previousUpdateTime == nil { previousUpdateTime = currentTime }
        let deltaTime = min(max(currentTime - (previousUpdateTime ?? currentTime), 0), 1.0 / 15.0)
        previousUpdateTime = currentTime
        updateAgents(deltaTime: deltaTime)
        updateTrackedUser(deltaTime: deltaTime)
        updateCamera(deltaTime: deltaTime)
    }

    func setSimulationPaused(_ isPaused: Bool) {
        guard self.isPaused != isPaused else { return }
        self.isPaused = isPaused
        previousUpdateTime = nil
    }

    private func configureScene() {
        // The backdrop is decorative. Keep the scene and its thousands of
        // nodes out of the accessibility tree.
        isAccessibilityElement = false
        accessibilityElements = []
        backgroundColor = .clear
        scaleMode = .resizeFill
        anchorPoint = .zero
    }

    private func rebuildFloor() {
        removeAllChildren()
        agents.removeAll(keepingCapacity: true)
        deskStops.removeAll(keepingCapacity: true)
        previousUpdateTime = nil
        trackedUserSegment = nil
        trackedUserSegmentDistance = 0
        trackedUserDwellRemaining = 0
        currentDeskRoute = nil
        plannedDirections.removeAll(keepingCapacity: true)
        plannedDeskStops.removeAll(keepingCapacity: true)
        routeCandidateStops.removeAll(keepingCapacity: true)
        visitedDeskIDs.removeAll(keepingCapacity: true)
        plannedDeskHighlights.removeAll(keepingCapacity: true)
        cameraHasSettled = false
        floorRoot = SKNode()
        floorRoot.position = CGPoint(x: size.width / 2, y: size.height / 2)
        floorRoot.zRotation = -.pi / 12
        addChild(floorRoot)

        let metrics = Metrics(canvasWidth: size.width)
        activeMetrics = metrics
        assertFloorClearances(metrics: metrics)

        let rotation = abs(floorRoot.zRotation)
        let projectedWidth =
            abs(size.width * cos(rotation))
            + abs(size.height * sin(rotation))
        let projectedHeight =
            abs(size.width * sin(rotation))
            + abs(size.height * cos(rotation))
        let halfWorldWidth = projectedWidth / 2 + metrics.horizontalStride
        let halfWorldHeight = projectedHeight / 2 + metrics.verticalStride
        let crowdBounds = CGRect(
            x: -projectedWidth / 2 - metrics.horizontalStride,
            y: -projectedHeight / 2 - metrics.verticalStride,
            width: projectedWidth + metrics.horizontalStride * 2,
            height: projectedHeight + metrics.verticalStride * 2
        )
        let bounds = CGRect(
            x: -halfWorldWidth,
            y: -halfWorldHeight,
            width: halfWorldWidth * 2,
            height: halfWorldHeight * 2
        )
        let deskPath = CGMutablePath()

        intersectionXs.removeAll(keepingCapacity: true)
        var intersectionBlockX = bounds.minX
        while intersectionBlockX < bounds.maxX {
            intersectionXs.append(
                intersectionBlockX + metrics.blockWidth + metrics.narrowAisle / 2
            )
            intersectionBlockX += metrics.horizontalStride
        }

        intersectionYs.removeAll(keepingCapacity: true)
        var intersectionBandY = bounds.minY
        while intersectionBandY < bounds.maxY {
            intersectionYs.append(
                intersectionBandY + metrics.blockHeight + metrics.bigAisle / 2
            )
            intersectionBandY += metrics.verticalStride
        }

        var blockRow = 0
        var bandY = bounds.minY
        while bandY < bounds.maxY {
            var blockColumn = 0
            var blockX = bounds.minX

            while blockX < bounds.maxX {
                let origin = CGPoint(x: blockX, y: bandY)
                addBoothBlock(
                    to: deskPath,
                    origin: origin,
                    block: ConventionFloorBlockCoordinate(
                        column: blockColumn,
                        row: blockRow
                    ),
                    metrics: metrics
                )
                blockColumn += 1
                blockX += metrics.horizontalStride
            }

            blockRow += 1
            bandY += metrics.verticalStride
        }

        let desks = SKShapeNode(path: deskPath)
        desks.strokeColor = .secondaryLabel
        desks.lineWidth = deskLineWidth
        desks.fillColor = .clear
        desks.zPosition = 1
        floorRoot.addChild(desks)

        populateCrowd(metrics: metrics, visibleBounds: crowdBounds)
        configureCameraAndTrackedUser(metrics: metrics)
    }

    private func addBoothBlock(
        to path: CGMutablePath,
        origin: CGPoint,
        block: ConventionFloorBlockCoordinate,
        metrics: Metrics
    ) {
        let rightBankX = origin.x + metrics.blockWidth - metrics.tableShortSide
        let bankStartY = origin.y + metrics.tableShortSide

        for table in 0..<metrics.tablesPerBank {
            let tableY =
                bankStartY
                + CGFloat(table) * (metrics.tableLongSide + metrics.tableSpacing)
            let leftTableRect = CGRect(
                x: origin.x,
                y: tableY,
                width: metrics.tableShortSide,
                height: metrics.tableLongSide
            )
            let rightTableRect = CGRect(
                x: rightBankX,
                y: tableY,
                width: metrics.tableShortSide,
                height: metrics.tableLongSide
            )
            path.addRect(leftTableRect)
            path.addRect(rightTableRect)

            let tableCenterY = tableY + metrics.tableLongSide / 2
            deskStops.append(
                DeskStop(
                    id: deskStops.count,
                    block: block,
                    aisleCenterX: origin.x - metrics.narrowAisle / 2,
                    y: tableCenterY,
                    stopPoint: CGPoint(
                        x: origin.x - tableStopOffset,
                        y: tableCenterY
                    ),
                    tableRect: leftTableRect
                )
            )
            deskStops.append(
                DeskStop(
                    id: deskStops.count,
                    block: block,
                    aisleCenterX: origin.x + metrics.blockWidth + metrics.narrowAisle / 2,
                    y: tableCenterY,
                    stopPoint: CGPoint(
                        x: rightBankX + metrics.tableShortSide + tableStopOffset,
                        y: tableCenterY
                    ),
                    tableRect: rightTableRect
                )
            )
        }

        let endCapPairWidth = metrics.tableLongSide * 2
        let endCapPairX = origin.x + (metrics.blockWidth - endCapPairWidth) / 2
        let sideBankMidpointX = (origin.x + metrics.tableShortSide + rightBankX) / 2
        assert(
            abs(endCapPairX + endCapPairWidth / 2 - sideBankMidpointX) < 0.001,
            "The joined end-cap pair must remain centered between the side banks."
        )
        for endY in [origin.y, origin.y + metrics.blockHeight - metrics.tableShortSide] {
            path.addRect(
                CGRect(
                    x: endCapPairX,
                    y: endY,
                    width: metrics.tableLongSide,
                    height: metrics.tableShortSide
                )
            )
            path.addRect(
                CGRect(
                    x: endCapPairX + metrics.tableLongSide,
                    y: endY,
                    width: metrics.tableLongSide,
                    height: metrics.tableShortSide
                )
            )
        }
    }

    private func populateCrowd(metrics: Metrics, visibleBounds: CGRect) {
        guard intersectionXs.count >= 2, intersectionYs.count >= 2 else { return }

        for row in intersectionYs.indices {
            let rowY = intersectionYs[row]
            guard visibleBounds.minY...visibleBounds.maxY ~= rowY else { continue }

            let visitorCount = max(
                180,
                Int((intersectionXs.last! - intersectionXs.first!) / bigAisleCrowdSpacing)
            )
            for visitor in 0..<visitorCount {
                let seed = row * 70_001 + visitor * 509
                let segmentIndex = min(
                    intersectionXs.count - 2,
                    Int(unit(seed + 1) * CGFloat(intersectionXs.count - 1))
                )
                let direction: WalkDirection = seed.isMultiple(of: 2) ? .east : .west
                let sourceColumn = direction == .east ? segmentIndex : segmentIndex + 1
                addMovingAgent(
                    column: sourceColumn,
                    row: row,
                    direction: direction,
                    seed: seed,
                    progress: unit(seed + 2),
                    metrics: metrics
                )
            }
        }

        for column in intersectionXs.indices {
            for lowerRow in 0..<intersectionYs.count - 1 {
                let segmentBounds = CGRect(
                    x: intersectionXs[column] - metrics.narrowAisle / 2,
                    y: intersectionYs[lowerRow],
                    width: metrics.narrowAisle,
                    height: intersectionYs[lowerRow + 1] - intersectionYs[lowerRow]
                )
                guard segmentBounds.intersects(visibleBounds) else { continue }

                let visitorCount = max(
                    12,
                    Int(segmentBounds.height / smallAisleCrowdSpacing)
                )
                for visitor in 0..<visitorCount {
                    let seed = column * 90_001 + lowerRow * 7_001 + visitor * 401
                    let direction: WalkDirection = seed.isMultiple(of: 2) ? .north : .south
                    let sourceRow = direction == .north ? lowerRow : lowerRow + 1
                    addMovingAgent(
                        column: column,
                        row: sourceRow,
                        direction: direction,
                        seed: seed,
                        progress: unit(seed + 2),
                        metrics: metrics
                    )
                }
            }
        }

        let visibleDeskStops = deskStops.filter { stop in
            visibleBounds.insetBy(dx: -metrics.narrowAisle, dy: -metrics.bigAisle)
                .contains(stop.stopPoint)
        }
        for (index, stop) in visibleDeskStops.enumerated() where index.isMultiple(of: 6) {
            addInitiallyDwellingAgent(at: stop, seed: 120_011 + index * 313, metrics: metrics)
        }
    }

    private func addMovingAgent(
        column: Int,
        row: Int,
        direction: WalkDirection,
        seed: Int,
        progress: CGFloat,
        metrics: Metrics
    ) {
        let laneSeed = seed + 31
        guard
            let segment = makeCorridorSegment(
                fromColumn: column,
                row: row,
                direction: direction,
                laneSeed: laneSeed,
                agentSeed: seed,
                decisions: 0,
                allowDeskVisit: false,
                metrics: metrics
            )
        else { return }

        addAgent(
            state: .moving(
                segment: segment,
                distance: segment.length * min(max(progress, 0), 0.999)
            ),
            seed: seed,
            speed: 2.1 + 3.5 * unit(seed + 3)
        )
    }

    private func addInitiallyDwellingAgent(
        at stop: DeskStop,
        seed: Int,
        metrics: Metrics
    ) {
        let column = nearestIndex(to: stop.aisleCenterX, in: intersectionXs)
        guard
            let lowerRow = (0..<intersectionYs.count - 1).first(where: {
                intersectionYs[$0] <= stop.y && stop.y < intersectionYs[$0 + 1]
            })
        else { return }

        let direction: WalkDirection = seed.isMultiple(of: 2) ? .north : .south
        let destinationRow = direction == .north ? lowerRow + 1 : lowerRow
        let laneSeed = seed + 31
        let laneOffset = trafficLaneOffset(
            toward: direction,
            seed: laneSeed,
            metrics: metrics
        )
        let lanePoint = CGPoint(
            x: intersectionXs[column] + laneOffset.dx,
            y: stop.y
        )
        let destination = corridorExitPoint(
            atColumn: column,
            row: destinationRow,
            traveling: direction,
            laneSeed: laneSeed,
            metrics: metrics
        )
        let visit = DeskVisit(
            lanePoint: lanePoint,
            stopPoint: stop.stopPoint,
            continuation: CrowdContinuation(
                destinationColumn: column,
                destinationRow: destinationRow,
                incoming: direction,
                destinationPoint: destination
            ),
            dwellDuration: 8 + 22 * TimeInterval(unit(seed + 4))
        )
        addAgent(
            state: .dwelling(
                visit: visit,
                remaining: 8 + 22 * TimeInterval(unit(seed + 5)),
                elapsed: 20 * TimeInterval(unit(seed + 6))
            ),
            seed: seed,
            speed: 2.1 + 2.4 * unit(seed + 7),
            deskVisitCooldown: 4
        )
    }

    private func addAgent(
        state: CrowdState,
        seed: Int,
        speed: CGFloat,
        deskVisitCooldown: Int = 0
    ) {
        let diameter =
            visitorDiameterRange.lowerBound
            + (visitorDiameterRange.upperBound - visitorDiameterRange.lowerBound) * unit(seed + 11)
        let node = SKSpriteNode(
            texture: visitorTexture,
            color: visitorColor(seed: seed),
            size: CGSize(width: diameter, height: diameter)
        )
        node.colorBlendFactor = 1
        node.zPosition = 2
        floorRoot.addChild(node)
        switch state {
        case .moving(let segment, let distance):
            node.position = point(on: segment, progress: distance / max(segment.length, 0.001))
        case .dwelling(let visit, _, _):
            node.position = visit.stopPoint
        }
        agents.append(
            CrowdAgent(
                node: node,
                state: state,
                speed: speed,
                seed: seed,
                decisions: 0,
                deskVisitCooldown: deskVisitCooldown
            )
        )
    }

    private func updateAgents(deltaTime: TimeInterval) {
        guard deltaTime > 0, let metrics = activeMetrics else { return }

        for index in agents.indices {
            var agent = agents[index]
            advance(agent: &agent, deltaTime: deltaTime, metrics: metrics)
            agents[index] = agent
        }
    }

    private func advance(agent: inout CrowdAgent, deltaTime: TimeInterval, metrics: Metrics) {
        switch agent.state {
        case .dwelling(let visit, let remaining, let elapsed):
            let nextElapsed = elapsed + deltaTime
            agent.node.position = CGPoint(
                x: visit.stopPoint.x,
                y: visit.stopPoint.y + CGFloat(sin(nextElapsed * 0.42)) * 0.28
            )
            if remaining > deltaTime {
                agent.state = .dwelling(
                    visit: visit,
                    remaining: remaining - deltaTime,
                    elapsed: nextElapsed
                )
            } else {
                agent.state = .moving(
                    segment: makeCrowdSegment(
                        from: agent.node.position,
                        to: visit.lanePoint,
                        completion: .returnedFromDesk(visit)
                    ),
                    distance: 0
                )
            }

        case .moving:
            var travelRemaining = agent.speed * CGFloat(deltaTime)
            var transitions = 0

            while travelRemaining > 0, transitions < 5 {
                guard case .moving(let segment, let distanceTravelled) = agent.state else { break }
                let remaining = max(0, segment.length - distanceTravelled)
                if travelRemaining < remaining {
                    let nextDistance = distanceTravelled + travelRemaining
                    agent.node.position = point(
                        on: segment,
                        progress: nextDistance / max(segment.length, 0.001)
                    )
                    agent.state = .moving(segment: segment, distance: nextDistance)
                    break
                }

                travelRemaining -= remaining
                agent.node.position = segment.end
                handle(segment.completion, agent: &agent, metrics: metrics)
                transitions += 1
            }
        }
    }

    private func handle(
        _ completion: CrowdSegmentCompletion,
        agent: inout CrowdAgent,
        metrics: Metrics
    ) {
        switch completion {
        case .arrived(let column, let row, let incoming):
            agent.decisions += 1
            agent.deskVisitCooldown = max(0, agent.deskVisitCooldown - 1)
            startCrowdTurn(
                atColumn: column,
                row: row,
                incoming: incoming,
                agent: &agent,
                metrics: metrics
            )

        case .exited(let column, let row, let outgoing, let laneSeed):
            guard
                let segment = makeCorridorSegment(
                    fromColumn: column,
                    row: row,
                    direction: outgoing,
                    laneSeed: laneSeed,
                    agentSeed: agent.seed,
                    decisions: agent.decisions,
                    allowDeskVisit: agent.deskVisitCooldown == 0,
                    metrics: metrics
                )
            else {
                startCrowdTurn(
                    atColumn: column,
                    row: row,
                    incoming: outgoing.opposite,
                    agent: &agent,
                    metrics: metrics
                )
                return
            }
            if case .reachedDeskLane = segment.completion {
                agent.deskVisitCooldown = 4
            }
            agent.state = .moving(segment: segment, distance: 0)

        case .reachedDeskLane(let visit):
            agent.state = .moving(
                segment: makeCrowdSegment(
                    from: agent.node.position,
                    to: visit.stopPoint,
                    completion: .reachedDesk(visit)
                ),
                distance: 0
            )

        case .reachedDesk(let visit):
            agent.state = .dwelling(
                visit: visit,
                remaining: visit.dwellDuration,
                elapsed: 0
            )

        case .returnedFromDesk(let visit):
            agent.state = .moving(
                segment: makeCrowdSegment(
                    from: agent.node.position,
                    to: visit.continuation.destinationPoint,
                    completion: .arrived(
                        column: visit.continuation.destinationColumn,
                        row: visit.continuation.destinationRow,
                        incoming: visit.continuation.incoming
                    )
                ),
                distance: 0
            )
        }
    }

    private func startCrowdTurn(
        atColumn column: Int,
        row: Int,
        incoming: WalkDirection,
        agent: inout CrowdAgent,
        metrics: Metrics
    ) {
        let outgoing = chooseCrowdDirection(
            fromColumn: column,
            row: row,
            incoming: incoming,
            seed: agent.seed + agent.decisions * 7_919
        )
        let laneSeed = agent.seed + agent.decisions * 3_571 + 43
        let intersection = intersectionPoint(column: column, row: row)
        let destination = corridorEntryPoint(
            atColumn: column,
            row: row,
            traveling: outgoing,
            laneSeed: laneSeed,
            metrics: metrics
        )
        agent.state = .moving(
            segment: makeCrowdSegment(
                from: agent.node.position,
                control: intersection,
                to: destination,
                completion: .exited(
                    column: column,
                    row: row,
                    outgoing: outgoing,
                    laneSeed: laneSeed
                )
            ),
            distance: 0
        )
    }

    private func makeCorridorSegment(
        fromColumn column: Int,
        row: Int,
        direction: WalkDirection,
        laneSeed: Int,
        agentSeed: Int,
        decisions: Int,
        allowDeskVisit: Bool,
        metrics: Metrics
    ) -> CrowdSegment? {
        let nextColumn = column + direction.columnOffset
        let nextRow = row + direction.rowOffset
        guard intersectionXs.indices.contains(nextColumn),
            intersectionYs.indices.contains(nextRow)
        else { return nil }

        let start = corridorEntryPoint(
            atColumn: column,
            row: row,
            traveling: direction,
            laneSeed: laneSeed,
            metrics: metrics
        )
        let destination = corridorExitPoint(
            atColumn: nextColumn,
            row: nextRow,
            traveling: direction,
            laneSeed: laneSeed,
            metrics: metrics
        )
        let arrival: CrowdSegmentCompletion = .arrived(
            column: nextColumn,
            row: nextRow,
            incoming: direction
        )

        guard allowDeskVisit,
            direction == .north || direction == .south,
            unit(agentSeed + decisions * 997 + 17) < 0.22
        else {
            return makeCrowdSegment(from: start, to: destination, completion: arrival)
        }

        let lowerY = min(start.y, destination.y) + turnRadius
        let upperY = max(start.y, destination.y) - turnRadius
        let candidates = deskStops.filter {
            abs($0.aisleCenterX - intersectionXs[column]) < 0.5
                && lowerY < $0.y
                && $0.y < upperY
        }
        guard !candidates.isEmpty else {
            return makeCrowdSegment(from: start, to: destination, completion: arrival)
        }

        let choice = min(
            candidates.count - 1,
            Int(unit(agentSeed + decisions * 1_009 + 23) * CGFloat(candidates.count))
        )
        let stop = candidates[choice]
        let lanePoint = CGPoint(x: start.x, y: stop.y)
        let visit = DeskVisit(
            lanePoint: lanePoint,
            stopPoint: stop.stopPoint,
            continuation: CrowdContinuation(
                destinationColumn: nextColumn,
                destinationRow: nextRow,
                incoming: direction,
                destinationPoint: destination
            ),
            dwellDuration: 8 + 22 * TimeInterval(unit(agentSeed + decisions * 1_021 + 29))
        )
        return makeCrowdSegment(
            from: start,
            to: lanePoint,
            completion: .reachedDeskLane(visit)
        )
    }

    private func makeCrowdSegment(
        from start: CGPoint,
        control: CGPoint? = nil,
        to end: CGPoint,
        completion: CrowdSegmentCompletion
    ) -> CrowdSegment {
        let length =
            control.map {
                quadraticLength(from: start, control: $0, to: end)
            } ?? distance(from: start, to: end)
        return CrowdSegment(
            start: start,
            control: control,
            end: end,
            length: max(length, 0.001),
            completion: completion
        )
    }

    private func chooseCrowdDirection(
        fromColumn column: Int,
        row: Int,
        incoming: WalkDirection,
        seed: Int
    ) -> WalkDirection {
        let candidates = WalkDirection.allCases.filter {
            intersectionXs.indices.contains(column + $0.columnOffset)
                && intersectionYs.indices.contains(row + $0.rowOffset)
        }
        guard !candidates.isEmpty else { return incoming.opposite }

        let weighted = candidates.map { direction in
            var weight: CGFloat = direction == .east || direction == .west ? 2.4 : 1
            if direction == incoming { weight *= 1.7 }
            if direction == incoming.opposite { weight *= 0.08 }
            return (direction, weight)
        }
        let total = weighted.reduce(CGFloat.zero) { $0 + $1.1 }
        var selection = unit(seed) * total
        for (direction, weight) in weighted {
            if selection < weight { return direction }
            selection -= weight
        }
        return weighted.last?.0 ?? incoming
    }

    private func corridorEntryPoint(
        atColumn column: Int,
        row: Int,
        traveling direction: WalkDirection,
        laneSeed: Int,
        metrics: Metrics,
        forceLeft: Bool = false
    ) -> CGPoint {
        let intersection = intersectionPoint(column: column, row: row)
        let lateral = trafficLaneOffset(
            toward: direction,
            seed: laneSeed,
            metrics: metrics,
            forceLeft: forceLeft
        )
        return CGPoint(
            x: intersection.x + direction.vector.dx * turnRadius + lateral.dx,
            y: intersection.y + direction.vector.dy * turnRadius + lateral.dy
        )
    }

    private func corridorExitPoint(
        atColumn column: Int,
        row: Int,
        traveling direction: WalkDirection,
        laneSeed: Int,
        metrics: Metrics,
        forceLeft: Bool = false
    ) -> CGPoint {
        let intersection = intersectionPoint(column: column, row: row)
        let lateral = trafficLaneOffset(
            toward: direction,
            seed: laneSeed,
            metrics: metrics,
            forceLeft: forceLeft
        )
        return CGPoint(
            x: intersection.x - direction.vector.dx * turnRadius + lateral.dx,
            y: intersection.y - direction.vector.dy * turnRadius + lateral.dy
        )
    }

    private func trafficLaneOffset(
        toward direction: WalkDirection,
        seed: Int,
        metrics: Metrics,
        forceLeft: Bool = false
    ) -> CGVector {
        let corridorWidth =
            direction == .east || direction == .west
            ? metrics.bigAisle
            : metrics.narrowAisle
        let followsLeft = forceLeft || unit(seed + 5) < leftTrafficProbability
        let side: CGFloat = followsLeft ? 1 : -1
        let maximumOffset = max(
            1,
            corridorWidth / 2 - maximumVisitorRadius - deskLineWidth
        )
        let magnitude = min(
            maximumOffset,
            corridorWidth * (0.16 + 0.24 * unit(seed + 7))
        )
        let left = CGVector(dx: -direction.vector.dy, dy: direction.vector.dx)
        return CGVector(
            dx: left.dx * magnitude * side,
            dy: left.dy * magnitude * side
        )
    }

    private func point(on segment: CrowdSegment, progress: CGFloat) -> CGPoint {
        let progress = min(max(progress, 0), 1)
        guard let control = segment.control else {
            return interpolate(from: segment.start, to: segment.end, progress: progress)
        }
        let inverse = 1 - progress
        return CGPoint(
            x: inverse * inverse * segment.start.x
                + 2 * inverse * progress * control.x
                + progress * progress * segment.end.x,
            y: inverse * inverse * segment.start.y
                + 2 * inverse * progress * control.y
                + progress * progress * segment.end.y
        )
    }

    func setVeilColor(for colorScheme: ColorScheme) {
        let userInterfaceStyle: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        let traits = UITraitCollection(userInterfaceStyle: userInterfaceStyle)
        veilNode.color = UIColor.systemBackground.resolvedColor(with: traits)
    }

    private func configureCameraAndTrackedUser(metrics: Metrics) {
        guard intersectionXs.count >= 3, intersectionYs.count >= 3 else { return }

        let centerColumn = nearestIndex(to: 0, in: intersectionXs)
        let centerRow = nearestIndex(to: 0, in: intersectionYs)
        allowedUserColumns =
            max(0, centerColumn - 2)...min(intersectionXs.count - 1, centerColumn + 2)
        allowedUserRows = max(0, centerRow - 2)...min(intersectionYs.count - 1, centerRow + 2)
        turnRadius = min(metrics.narrowAisle * 0.34, metrics.bigAisle * 0.14)

        cameraNode = SKCameraNode()
        addChild(cameraNode)
        camera = cameraNode

        veilNode = SKSpriteNode(
            color: .systemBackground,
            size: CGSize(width: size.width + 4, height: size.height + 4)
        )
        veilNode.alpha = veilOpacity
        veilNode.zPosition = 100
        cameraNode.addChild(veilNode)

        trackedUserNode = SKSpriteNode(
            texture: visitorTexture,
            color: UIColor(named: "AccentColor") ?? .systemGreen,
            size: CGSize(width: trackedUserDiameter, height: trackedUserDiameter)
        )
        trackedUserNode.colorBlendFactor = 1
        trackedUserNode.zPosition = 101
        floorRoot.addChild(trackedUserNode)

        let initialIncoming = WalkDirection.east
        trackedUserNode.position = corridorExitPoint(
            atColumn: centerColumn,
            row: centerRow,
            traveling: initialIncoming,
            laneSeed: trackedLaneSeed(for: initialIncoming),
            metrics: metrics,
            forceLeft: true
        )
        trackedUserTangent = initialIncoming.vector

        let userScenePoint = floorRoot.convert(trackedUserNode.position, to: self)
        cameraNode.position = userScenePoint
        cameraHasSettled = false

        configurePlannedDeskStops(fromColumn: centerColumn, row: centerRow)
        beginNextDeskRoute(
            fromColumn: centerColumn,
            row: centerRow,
            incoming: initialIncoming
        )
    }

    private func updateTrackedUser(deltaTime: TimeInterval) {
        guard deltaTime > 0 else { return }

        if trackedUserDwellRemaining > 0 {
            trackedUserDwellRemaining = max(0, trackedUserDwellRemaining - deltaTime)
            if trackedUserDwellRemaining == 0 {
                finishCurrentDeskVisit()
            }
            return
        }

        guard trackedUserSegment != nil else { return }

        var travelRemaining = trackedUserSpeed * CGFloat(deltaTime)
        var transitions = 0

        while travelRemaining > 0, let segment = trackedUserSegment, transitions < 4 {
            let segmentRemaining = max(0, segment.length - trackedUserSegmentDistance)

            if travelRemaining < segmentRemaining {
                trackedUserSegmentDistance += travelRemaining
                let progress = trackedUserSegmentDistance / max(segment.length, 0.001)
                trackedUserNode.position = point(on: segment, progress: progress)
                trackedUserTangent = tangent(on: segment, progress: progress)
                break
            }

            travelRemaining -= segmentRemaining
            trackedUserNode.position = segment.end
            trackedUserTangent = tangent(on: segment, progress: 1)
            trackedUserSegmentDistance = 0
            handle(segment.completion)
            transitions += 1
        }
    }

    private func updateCamera(deltaTime: TimeInterval) {
        guard trackedUserNode.parent != nil else { return }

        let userScenePoint = floorRoot.convert(trackedUserNode.position, to: self)
        let tangentWorldPoint = CGPoint(
            x: trackedUserNode.position.x + trackedUserTangent.dx,
            y: trackedUserNode.position.y + trackedUserTangent.dy
        )
        let tangentScenePoint = floorRoot.convert(tangentWorldPoint, to: self)
        let sceneDirection = normalized(
            CGVector(
                dx: tangentScenePoint.x - userScenePoint.x,
                dy: tangentScenePoint.y - userScenePoint.y
            )
        )
        let lookAhead: CGFloat = 14
        let target = CGPoint(
            x: userScenePoint.x + sceneDirection.dx * lookAhead,
            y: userScenePoint.y + sceneDirection.dy * lookAhead
        )

        guard cameraHasSettled, deltaTime > 0 else {
            cameraNode.position = target
            cameraHasSettled = true
            return
        }

        let followAmount = CGFloat(1 - exp(-1.65 * deltaTime))
        cameraNode.position = interpolate(
            from: cameraNode.position,
            to: target,
            progress: followAmount
        )
    }

    private func handle(_ completion: UserSegmentCompletion) {
        switch completion {
        case .arrived(let column, let row, let incoming):
            continuePlannedRoute(atColumn: column, row: row, incoming: incoming)

        case .exited(let column, let row, let outgoing):
            startCorridor(fromColumn: column, row: row, direction: outgoing)

        case .enteredDestinationCorridor(let route):
            startDestinationCorridor(route)

        case .reachedDestinationLane(let route):
            startDeskApproach(route)

        case .reachedDestination(let route):
            trackedUserSegment = nil
            trackedUserSegmentDistance = 0
            trackedUserDwellRemaining = 5
            currentDeskRoute = route

        case .returnedToAisle(let route):
            startReturnCorridor(route)

        case .returnedToIntersection(let column, let row, let incoming):
            currentDeskRoute = nil
            beginNextDeskRoute(fromColumn: column, row: row, incoming: incoming)
        }
    }

    private func configurePlannedDeskStops(
        fromColumn column: Int,
        row: Int
    ) {
        guard !intersectionXs.isEmpty, !intersectionYs.isEmpty else { return }

        let viewport = CGRect(
            x: cameraNode.position.x - size.width / 2,
            y: cameraNode.position.y - size.height / 2,
            width: size.width,
            height: size.height
        ).insetBy(dx: 18, dy: 32)
        let minimumRouteY = intersectionYs[allowedUserRows.lowerBound]
        let maximumRouteY = intersectionYs[allowedUserRows.upperBound]

        routeCandidateStops = deskStops.filter { stop in
            let aisleColumn = nearestIndex(to: stop.aisleCenterX, in: intersectionXs)
            guard allowedUserColumns.contains(aisleColumn),
                minimumRouteY < stop.y,
                stop.y < maximumRouteY
            else { return false }

            let scenePoint = floorRoot.convert(stop.stopPoint, to: self)
            return viewport.contains(scenePoint)
        }

        if routeCandidateStops.isEmpty {
            routeCandidateStops = deskStops.filter { stop in
                let aisleColumn = nearestIndex(to: stop.aisleCenterX, in: intersectionXs)
                return allowedUserColumns.contains(aisleColumn)
                    && minimumRouteY < stop.y
                    && stop.y < maximumRouteY
            }
        }

        let distances = routeCandidateStops.map { stop in
            ConventionFloorRoutePlanning.distance(
                fromIntersectionColumn: column,
                row: row,
                to: stop.block
            )
        }
        let preferredCandidates =
            ConventionFloorRoutePlanning
            .preferredCandidateIndices(for: distances)
            .map { routeCandidateStops[$0] }

        guard let firstDestination = preferredCandidates.randomElement() else { return }
        plannedDeskStops = [firstDestination]
        ensurePlanLookahead()
        refreshPlannedDeskHighlights()
    }

    private func ensurePlanLookahead() {
        while plannedDeskStops.count < 2 {
            guard let reference = plannedDeskStops.last else { return }
            let excludedIDs = visitedDeskIDs.union(plannedDeskStops.map(\.id))
            var candidates = routeCandidateStops.filter { !excludedIDs.contains($0.id) }

            if candidates.isEmpty {
                visitedDeskIDs.subtract(plannedDeskStops.map(\.id))
                let plannedIDs = Set(plannedDeskStops.map(\.id))
                candidates = routeCandidateStops.filter { !plannedIDs.contains($0.id) }
            }

            let distances = candidates.map { reference.block.distance(to: $0.block) }
            let preferredCandidates =
                ConventionFloorRoutePlanning
                .preferredCandidateIndices(for: distances)
                .map { candidates[$0] }

            guard
                let next = preferredCandidates.min(by: {
                    estimatedWalkingDistance(from: reference, to: $0)
                        < estimatedWalkingDistance(from: reference, to: $1)
                })
            else { return }
            plannedDeskStops.append(next)
        }
    }

    private func estimatedWalkingDistance(from source: DeskStop, to destination: DeskStop)
        -> CGFloat
    {
        guard let metrics = activeMetrics else { return .greatestFiniteMagnitude }
        let sourceColumn = nearestIndex(to: source.aisleCenterX, in: intersectionXs)
        let destinationColumn = nearestIndex(to: destination.aisleCenterX, in: intersectionXs)
        var shortest = CGFloat.greatestFiniteMagnitude

        for sourceRow in approachRows(for: source) {
            for destinationRow in approachRows(for: destination) {
                let gridDistance =
                    CGFloat(abs(sourceColumn - destinationColumn))
                    * metrics.horizontalStride
                    + CGFloat(abs(sourceRow - destinationRow)) * metrics.verticalStride
                let approachDistance =
                    abs(source.y - intersectionYs[sourceRow])
                    + abs(destination.y - intersectionYs[destinationRow])
                shortest = min(shortest, gridDistance + approachDistance)
            }
        }
        return shortest
    }

    private func approachRows(for stop: DeskStop) -> [Int] {
        let rows = allowedUserRows.filter { row in
            if row == allowedUserRows.lowerBound {
                return stop.y > intersectionYs[row]
            }
            if row == allowedUserRows.upperBound {
                return stop.y < intersectionYs[row]
            }
            return true
        }
        return rows.sorted {
            abs(stop.y - intersectionYs[$0]) < abs(stop.y - intersectionYs[$1])
        }
    }

    private func refreshPlannedDeskHighlights() {
        plannedDeskHighlights.forEach { $0.removeFromParent() }
        plannedDeskHighlights.removeAll(keepingCapacity: true)

        let accent = UIColor(named: "AccentColor") ?? .systemGreen
        for (index, stop) in plannedDeskStops.prefix(2).enumerated() {
            let highlight = SKShapeNode(
                rect: stop.tableRect,
                cornerRadius: min(stop.tableRect.width, stop.tableRect.height) * 0.18
            )
            highlight.fillColor = accent.withAlphaComponent(index == 0 ? 0.24 : 0.09)
            highlight.strokeColor = accent.withAlphaComponent(index == 0 ? 0.95 : 0.58)
            highlight.lineWidth = index == 0 ? 2.1 : 1.35
            highlight.zPosition = 100.5
            floorRoot.addChild(highlight)
            plannedDeskHighlights.append(highlight)
        }
    }

    private func beginNextDeskRoute(
        fromColumn column: Int,
        row: Int,
        incoming: WalkDirection
    ) {
        ensurePlanLookahead()
        refreshPlannedDeskHighlights()

        guard let destination = plannedDeskStops.first,
            let route = makeDeskRoute(
                to: destination,
                fromColumn: column,
                row: row
            )
        else {
            currentDeskRoute = nil
            plannedDirections.removeAll(keepingCapacity: true)
            startTurn(atColumn: column, row: row, incoming: incoming)
            return
        }

        currentDeskRoute = route
        plannedDirections = gridDirections(
            fromColumn: column,
            row: row,
            toColumn: route.aisleColumn,
            row: route.approachRow,
            incoming: incoming
        )
        continuePlannedRoute(atColumn: column, row: row, incoming: incoming)
    }

    private func makeDeskRoute(
        to destination: DeskStop,
        fromColumn column: Int,
        row: Int
    ) -> DeskRoute? {
        guard let metrics = activeMetrics else { return nil }
        let aisleColumn = nearestIndex(to: destination.aisleCenterX, in: intersectionXs)
        guard allowedUserColumns.contains(aisleColumn),
            let approachRow = approachRows(for: destination).min(by: { lhs, rhs in
                let lhsDistance =
                    CGFloat(abs(column - aisleColumn)) * metrics.horizontalStride
                    + CGFloat(abs(row - lhs)) * metrics.verticalStride
                    + abs(destination.y - intersectionYs[lhs])
                let rhsDistance =
                    CGFloat(abs(column - aisleColumn)) * metrics.horizontalStride
                    + CGFloat(abs(row - rhs)) * metrics.verticalStride
                    + abs(destination.y - intersectionYs[rhs])
                return lhsDistance < rhsDistance
            })
        else { return nil }

        let approachDirection: WalkDirection =
            destination.y > intersectionYs[approachRow]
            ? .north
            : .south
        let outboundOffset = trafficLaneOffset(
            toward: approachDirection,
            seed: trackedLaneSeed(for: approachDirection),
            metrics: metrics,
            forceLeft: true
        )
        let returnDirection = approachDirection.opposite
        let returnOffset = trafficLaneOffset(
            toward: returnDirection,
            seed: trackedLaneSeed(for: returnDirection),
            metrics: metrics,
            forceLeft: true
        )

        return DeskRoute(
            destination: destination,
            aisleColumn: aisleColumn,
            approachRow: approachRow,
            approachDirection: approachDirection,
            outboundLanePoint: CGPoint(
                x: intersectionXs[aisleColumn] + outboundOffset.dx,
                y: destination.y
            ),
            returnLanePoint: CGPoint(
                x: intersectionXs[aisleColumn] + returnOffset.dx,
                y: destination.y
            )
        )
    }

    private func gridDirections(
        fromColumn column: Int,
        row: Int,
        toColumn destinationColumn: Int,
        row destinationRow: Int,
        incoming: WalkDirection
    ) -> [WalkDirection] {
        let horizontalDirection: WalkDirection = destinationColumn >= column ? .east : .west
        let verticalDirection: WalkDirection = destinationRow >= row ? .north : .south
        let horizontal = Array(
            repeating: horizontalDirection,
            count: abs(destinationColumn - column)
        )
        let vertical = Array(
            repeating: verticalDirection,
            count: abs(destinationRow - row)
        )
        let candidates = [horizontal + vertical, vertical + horizontal]
        return candidates.min {
            turnCost(for: $0, incoming: incoming) < turnCost(for: $1, incoming: incoming)
        } ?? []
    }

    private func turnCost(
        for directions: [WalkDirection],
        incoming: WalkDirection
    ) -> Int {
        var previous = incoming
        return directions.reduce(into: 0) { cost, direction in
            if direction == previous.opposite {
                cost += 2
            } else if direction != previous {
                cost += 1
            }
            previous = direction
        }
    }

    private func continuePlannedRoute(
        atColumn column: Int,
        row: Int,
        incoming: WalkDirection
    ) {
        if let route = currentDeskRoute,
            plannedDirections.isEmpty,
            column == route.aisleColumn,
            row == route.approachRow
        {
            startDestinationTurn(route, incoming: incoming)
        } else {
            startTurn(atColumn: column, row: row, incoming: incoming)
        }
    }

    private func startDestinationTurn(
        _ route: DeskRoute,
        incoming _: WalkDirection
    ) {
        guard let metrics = activeMetrics else { return }
        let intersection = intersectionPoint(
            column: route.aisleColumn,
            row: route.approachRow
        )
        let destination = corridorEntryPoint(
            atColumn: route.aisleColumn,
            row: route.approachRow,
            traveling: route.approachDirection,
            laneSeed: trackedLaneSeed(for: route.approachDirection),
            metrics: metrics,
            forceLeft: true
        )
        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: intersection,
            end: destination,
            length: quadraticLength(from: start, control: intersection, to: destination),
            completion: .enteredDestinationCorridor(route)
        )
        trackedUserSegmentDistance = 0
    }

    private func startDestinationCorridor(_ route: DeskRoute) {
        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: nil,
            end: route.outboundLanePoint,
            length: distance(from: start, to: route.outboundLanePoint),
            completion: .reachedDestinationLane(route)
        )
        trackedUserSegmentDistance = 0
    }

    private func startDeskApproach(_ route: DeskRoute) {
        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: nil,
            end: route.destination.stopPoint,
            length: distance(from: start, to: route.destination.stopPoint),
            completion: .reachedDestination(route)
        )
        trackedUserSegmentDistance = 0
    }

    private func finishCurrentDeskVisit() {
        guard let route = currentDeskRoute else { return }
        visitedDeskIDs.insert(route.destination.id)
        plannedDeskStops.removeAll { $0.id == route.destination.id }
        ensurePlanLookahead()
        refreshPlannedDeskHighlights()

        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: nil,
            end: route.returnLanePoint,
            length: distance(from: start, to: route.returnLanePoint),
            completion: .returnedToAisle(route)
        )
        trackedUserSegmentDistance = 0
    }

    private func startReturnCorridor(_ route: DeskRoute) {
        guard let metrics = activeMetrics else { return }
        let returnDirection = route.approachDirection.opposite
        let destination = corridorExitPoint(
            atColumn: route.aisleColumn,
            row: route.approachRow,
            traveling: returnDirection,
            laneSeed: trackedLaneSeed(for: returnDirection),
            metrics: metrics,
            forceLeft: true
        )
        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: nil,
            end: destination,
            length: distance(from: start, to: destination),
            completion: .returnedToIntersection(
                column: route.aisleColumn,
                row: route.approachRow,
                incoming: returnDirection
            )
        )
        trackedUserSegmentDistance = 0
    }

    private func startCorridor(
        fromColumn column: Int,
        row: Int,
        direction: WalkDirection
    ) {
        guard let metrics = activeMetrics else { return }
        let nextColumn = column + direction.columnOffset
        let nextRow = row + direction.rowOffset
        guard allowedUserColumns.contains(nextColumn), allowedUserRows.contains(nextRow) else {
            startTurn(atColumn: column, row: row, incoming: direction.opposite)
            return
        }

        let destination = corridorExitPoint(
            atColumn: nextColumn,
            row: nextRow,
            traveling: direction,
            laneSeed: trackedLaneSeed(for: direction),
            metrics: metrics,
            forceLeft: true
        )
        trackedUserSegment = UserSegment(
            start: trackedUserNode.position,
            control: nil,
            end: destination,
            length: distance(from: trackedUserNode.position, to: destination),
            completion: .arrived(
                column: nextColumn,
                row: nextRow,
                incoming: direction
            )
        )
        trackedUserSegmentDistance = 0
    }

    private func startTurn(
        atColumn column: Int,
        row: Int,
        incoming: WalkDirection
    ) {
        guard let metrics = activeMetrics else { return }
        let outgoing =
            plannedDirections.isEmpty
            ? chooseDirection(fromColumn: column, row: row, incoming: incoming)
            : plannedDirections.removeFirst()
        let intersection = intersectionPoint(column: column, row: row)
        let destination = corridorEntryPoint(
            atColumn: column,
            row: row,
            traveling: outgoing,
            laneSeed: trackedLaneSeed(for: outgoing),
            metrics: metrics,
            forceLeft: true
        )
        let start = trackedUserNode.position
        trackedUserSegment = UserSegment(
            start: start,
            control: intersection,
            end: destination,
            length: quadraticLength(from: start, control: intersection, to: destination),
            completion: .exited(column: column, row: row, outgoing: outgoing)
        )
        trackedUserSegmentDistance = 0
    }

    private func trackedLaneSeed(for direction: WalkDirection) -> Int {
        switch direction {
        case .north: 201
        case .east: 202
        case .south: 203
        case .west: 204
        }
    }

    private func chooseDirection(
        fromColumn column: Int,
        row: Int,
        incoming: WalkDirection
    ) -> WalkDirection {
        let candidates = WalkDirection.allCases.filter {
            canTravel(fromColumn: column, row: row, toward: $0)
        }
        guard !candidates.isEmpty else { return incoming.opposite }

        let weightedCandidates = candidates.map { direction in
            let weight: Double
            if direction == incoming {
                weight = 0.56
            } else if direction == incoming.opposite {
                weight = 0.06
            } else {
                weight = 0.19
            }
            return (direction, weight)
        }
        let totalWeight = weightedCandidates.reduce(0) { $0 + $1.1 }
        var selection = Double.random(in: 0..<totalWeight)

        for (direction, weight) in weightedCandidates {
            if selection < weight {
                return direction
            }
            selection -= weight
        }
        return weightedCandidates.last?.0 ?? incoming
    }

    private func canTravel(
        fromColumn column: Int,
        row: Int,
        toward direction: WalkDirection
    ) -> Bool {
        allowedUserColumns.contains(column + direction.columnOffset)
            && allowedUserRows.contains(row + direction.rowOffset)
    }

    private func intersectionPoint(column: Int, row: Int) -> CGPoint {
        CGPoint(x: intersectionXs[column], y: intersectionYs[row])
    }

    private func nearestIndex(to value: CGFloat, in values: [CGFloat]) -> Int {
        values.indices.min {
            abs(values[$0] - value) < abs(values[$1] - value)
        } ?? values.startIndex
    }

    private func point(on segment: UserSegment, progress: CGFloat) -> CGPoint {
        let progress = min(max(progress, 0), 1)
        guard let control = segment.control else {
            return interpolate(from: segment.start, to: segment.end, progress: progress)
        }

        let inverse = 1 - progress
        return CGPoint(
            x: inverse * inverse * segment.start.x
                + 2 * inverse * progress * control.x
                + progress * progress * segment.end.x,
            y: inverse * inverse * segment.start.y
                + 2 * inverse * progress * control.y
                + progress * progress * segment.end.y
        )
    }

    private func tangent(on segment: UserSegment, progress: CGFloat) -> CGVector {
        guard let control = segment.control else {
            return normalized(
                CGVector(
                    dx: segment.end.x - segment.start.x,
                    dy: segment.end.y - segment.start.y
                )
            )
        }

        let progress = min(max(progress, 0), 1)
        let inverse = 1 - progress
        return normalized(
            CGVector(
                dx: 2 * inverse * (control.x - segment.start.x)
                    + 2 * progress * (segment.end.x - control.x),
                dy: 2 * inverse * (control.y - segment.start.y)
                    + 2 * progress * (segment.end.y - control.y)
            )
        )
    }

    private func quadraticLength(
        from start: CGPoint,
        control: CGPoint,
        to end: CGPoint
    ) -> CGFloat {
        let sampleSegment = UserSegment(
            start: start,
            control: control,
            end: end,
            length: 0,
            completion: .exited(column: 0, row: 0, outgoing: .east)
        )
        var length: CGFloat = 0
        var previousPoint = start

        for step in 1...12 {
            let nextPoint = point(on: sampleSegment, progress: CGFloat(step) / 12)
            length += distance(from: previousPoint, to: nextPoint)
            previousPoint = nextPoint
        }
        return max(length, 0.001)
    }

    private func distance(from start: CGPoint, to end: CGPoint) -> CGFloat {
        hypot(end.x - start.x, end.y - start.y)
    }

    private func normalized(_ vector: CGVector) -> CGVector {
        let length = hypot(vector.dx, vector.dy)
        guard length > 0.0001 else { return .zero }
        return CGVector(dx: vector.dx / length, dy: vector.dy / length)
    }

    private func assertFloorClearances(metrics: Metrics) {
        let deskInset = deskLineWidth / 2
        assert(
            metrics.deskColumnsPerBlock == 2,
            "Each booth block must remain exactly two desk columns wide."
        )
        assert(
            abs(metrics.endCapGap - metrics.tableShortSide * 2) < 0.001,
            "The attached end-cap pair must retain a two-table-wide opening beside it."
        )
        assert(
            abs(metrics.blockWidth - metrics.tableLongSide * 2 - metrics.endCapGap) < 0.001,
            "The two end-cap tables must remain attached as one pair."
        )
        assert(
            abs(metrics.blockHeight - metrics.bankLength - metrics.tableShortSide * 2) < 0.001,
            "End-cap tables must sit flush against both ends of each straight run."
        )
        assert(
            tableStopOffset - maximumVisitorRadius > deskInset,
            "Table-stop visitors must remain outside desk strokes."
        )

        for aisleWidth in [metrics.narrowAisle, metrics.bigAisle] {
            let maximumLaneOffset = aisleWidth / 2 - maximumVisitorRadius - deskLineWidth
            assert(
                maximumLaneOffset + maximumVisitorRadius + deskInset < aisleWidth / 2,
                "Visitor lanes must remain clear of desk strokes."
            )
        }
    }

    private func visitorColor(seed _: Int) -> UIColor {
        .secondaryLabel
    }

    private func interpolate(
        from start: CGPoint,
        to end: CGPoint,
        progress: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: start.x + (end.x - start.x) * progress,
            y: start.y + (end.y - start.y) * progress
        )
    }

    private func unit(_ seed: Int) -> CGFloat {
        let value = sin(Double(seed) * 12.9898) * 43_758.5453
        return CGFloat(value - floor(value))
    }
}

#Preview("First launch") {
    SignInView(reason: .firstLaunch)
        .environment(\.locale, .init(identifier: "ja"))
        .environment(AppPowerPolicy())
}

#Preview("Session expired") {
    SignInView(
        reason: .sessionExpired(
            message: "Please sign in to ComiNavi again.",
            displayName: "Comike Fan"
        )
    )
    .environment(AppPowerPolicy())
}
