//
//  EntryView.swift
//  ComiNavi
//
//  Created by Galvin Gao on 10/2/24.
//

import SwiftUI
import UIKit
import UserNotifications

enum EntryContentRoute: Equatable {
    case accountDeletion
    case signIn
    case app

    static func resolve(
        accountDeletionPending: Bool,
        shouldShowSignIn: Bool
    ) -> Self {
        if accountDeletionPending { return .accountDeletion }
        if shouldShowSignIn { return .signIn }
        // ContentView owns every catalog state, so an authenticated launch
        // enters the app at once and is never held behind network work.
        return .app
    }
}

struct EntryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SharedLocationClipboardImporter.enabledDefaultsKey)
    private var automaticallyReadsSharedLocations = false
    @State private var pages = PageTracker()
    @State private var catalogLibrary = AppData.catalogLibrary
    @State private var sharedLocationInbox = AppData.sharedLocationInbox
    @State private var invitationInbox = AppData.sharedPlanInvitationInbox
    @State private var profileStore = AppData.profileStore
    @State private var userState = AppData.userState
    @State private var showsInvitationConfirmation = false
    @State private var invitationPresentation: Task<Void, Never>?
    @State private var sharedPlanRouter = AppData.sharedPlanRouter
    /// The app's tab. It lives here, not in ContentView, so the invitation
    /// sheet can open Profile for sign-in.
    @SceneStorage("ContentView.selectedTab") private var selectedTab: AppTab = .map
    @State private var googleSpecialEntryActive = false
    @State private var accountDeletionPending = AppData.isAccountDeletionPending
    /// When the scene went to the background, until it is active again.
    @State private var enteredBackgroundAt: Date?
    @State private var accountDeletionIssue: String?
    @State private var showsCatalogResetConfirmation = false
    @State private var isResettingAfterCatalogError = false
    @State private var catalogResetIssue: String?
    #if DEBUG
        @State private var isForcingSignInForTesting = ProcessInfo.processInfo.arguments.contains(
            "-cominavi-ui-testing-show-sign-in"
        )
    #endif

    private var verifiedProfileID: String? {
        guard profileStore.isIdentityVerified else { return nil }
        return profileStore.profile?.id
    }

    private var shouldShowSignIn: Bool {
        #if DEBUG
            if isForcingSignInForTesting {
                return true
            }
        #endif
        if catalogLibrary.mode == .demo {
            return false
        }
        if googleSpecialEntryActive {
            return true
        }
        if profileStore.requiresReauthentication {
            return true
        }
        return verifiedProfileID == nil
    }

    private var rootPage: PageContext {
        if accountDeletionPending { return .init(screen: .deletion, tab: nil) }
        if shouldShowSignIn { return .init(screen: .signIn, tab: nil) }
        let screen: ProductScreen
        switch selectedTab {
        case .map, .explore:
            if catalogLibrary.dataSource?.readiness == .ready {
                screen = selectedTab == .map ? .map : .explore
            } else if case .failed = catalogLibrary.phase {
                screen = .recovery
            } else { screen = .setup }
        case .plans: screen = .plans
        case .profile: screen = .profile
        }
        return .init(screen: screen, tab: selectedTab)
    }

    var body: some View {
        trackedContent
            .environment(\.pageTracker, pages)
            .onChange(of: rootPage, initial: true) { _, page in
                pages.select(page.screen, tab: page.tab)
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .background { ImageObservations.shared.flush() }
                pages.activate(phase == .active)
                if phase == .active { AppTrack.resume() }
            }
            .onDisappear { pages.activate(false) }
    }

    private var trackedContent: some View {
        appContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear(perform: applyUITestingInitialTab)
            .onOpenURL { url in
                Telemetry.shared.record(.deepLink, .received)
                if GoogleSignInIDTokenProvider.handle(url) {
                    return
                } else if receiveAppleSpecialEntry(url) {
                    return
                } else if receiveGoogleSpecialEntry(url) {
                    return
                } else if AppData.receiveCirclemsAuthorizationCallback(url) {
                    return
                } else if invitationInbox.receive(url: url) {
                    Telemetry.shared.record(.deepLink, .routed, [.invitation: 1])
                    presentInvitationWhenClear()
                } else {
                    sharedLocationInbox.receive(url: url)
                    Telemetry.shared.record(.deepLink, sharedLocationInbox.pending == nil ? .invalid : .routed, [.location: 1])
                }
            }
            .task {
                let deletionPending = await retryPendingAccountDeletionIfNeeded()
                guard !deletionPending else { return }
                let logoutPending = await retryPendingLogoutIfNeeded()
                guard !logoutPending else { return }
                #if DEBUG
                    // `-cominavi-test-session <label>`: staging/local only.
                    await CominaviTestSession.installIfRequested()
                #endif
                await recoverCompletedCirclemsFlowIfPossible()
                await recoverCompletedGoogleFlowIfPossible()
                await recoverCompletedAppleFlowIfPossible()
                await profileStore.openStoredSession()
                await profileStore.load()
                if !shouldShowSignIn, catalogLibrary.phase == .idle {
                    catalogLibrary.start()
                }
                if profileStore.isIdentityVerified,
                   let userID = profileStore.profile?.id
                {
                    await AppData.sharedPlanStore(for: userID).load()
                }
                presentInvitationWhenClear()
                if SpecialEntryAuthenticationState.shouldRestore(
                    hasVerifiedProfile: verifiedProfileID != nil,
                    googleFlow: try? AppData.pendingGoogleAuthenticationFlow(),
                    appleFlow: try? AppData.pendingAppleAuthenticationFlow()
                ) {
                    googleSpecialEntryActive = true
                }
            }
            .task {
                var wasReachable = false
                for await isReachable in SharedPlanNetworkReachability.updates() {
                    defer { wasReachable = isReachable }
                    guard isReachable, !wasReachable else { continue }
                    let deletionPending = await retryPendingAccountDeletionIfNeeded()
                    guard !deletionPending else { continue }
                    let logoutPending = await retryPendingLogoutIfNeeded()
                    guard !logoutPending else { continue }
                    await recoverCompletedCirclemsFlowIfPossible()
                    await recoverCompletedGoogleFlowIfPossible()
                    await recoverCompletedAppleFlowIfPossible()
                    await openStoredSessionIfNeeded()
                    await profileStore.drainPendingChanges()
                    guard profileStore.isIdentityVerified,
                          let userID = profileStore.profile?.id else { continue }
                    await AppData.sharedPlanStore(for: userID).networkBecameReachable()
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .background, enteredBackgroundAt == nil {
                    enteredBackgroundAt = Date()
                    if profileStore.isIdentityVerified, let userID = profileStore.profile?.id {
                        AppData.sharedPlanStore(for: userID).sceneEnteredBackground()
                    }
                }
                guard phase == .active else { return }
                let secondsInBackground = enteredBackgroundAt.map {
                    Date().timeIntervalSince($0)
                }
                enteredBackgroundAt = nil
                if secondsInBackground != nil,
                   profileStore.isIdentityVerified, let userID = profileStore.profile?.id
                {
                    AppData.sharedPlanStore(for: userID).sceneLeftBackground()
                }
                importSharedLocationFromClipboardIfEnabled()
                // Launch and sign-in register by themselves.
                if secondsInBackground != nil {
                    Task { await retryPushRegistrationIfNeeded() }
                }
                // Its own task: the REST work below can take a long time on
                // a bad network, and the sync sessions must not wait for it.
                Task {
                    guard await !CominaviServiceClient.shared.hasPendingAccountDeletion(),
                          await !CominaviServiceClient.shared.hasPendingLogout(),
                          profileStore.isIdentityVerified,
                          let userID = profileStore.profile?.id else { return }
                    await AppData.sharedPlanStore(for: userID)
                        .sceneBecameActive(secondsInBackground: secondsInBackground)
                }
                Task {
                    let deletionPending = await retryPendingAccountDeletionIfNeeded()
                    guard !deletionPending else { return }
                    let logoutPending = await retryPendingLogoutIfNeeded()
                    guard !logoutPending else { return }
                    await recoverCompletedCirclemsFlowIfPossible()
                    await recoverCompletedGoogleFlowIfPossible()
                    await recoverCompletedAppleFlowIfPossible()
                    await openStoredSessionIfNeeded()
                    await profileStore.drainPendingChanges()
                    guard profileStore.isIdentityVerified,
                          let userID = profileStore.profile?.id else { return }
                    await AppData.sharedPlanStore(for: userID).drainRESTOutbox()
                }
            }
            .onChange(of: automaticallyReadsSharedLocations) { _, enabled in
                guard enabled else {
                    AppData.sharedLocationClipboardImporter.cancelPendingImport()
                    return
                }
                importSharedLocationFromClipboardIfEnabled()
            }
            .onChange(of: verifiedProfileID, initial: true) { _, userID in
                guard let userID else { return }
                // The server has no token for this account yet.
                PushTokenRegistration.isConfirmed = false
                googleSpecialEntryActive = false
                // The provider that signed in has cleared its own flow. Drop
                // the unused one too, or it reopens the special entry later.
                try? AppData.retireUnsubmittedAuthenticationFlows()
                if catalogLibrary.open(forAccount: userID) {
                    // As on sign-out: what the app still shows of the other
                    // account.
                    XCircleSearch.resetAll()
                    Task { await ProfileAttention.shared.refresh(dataSource: nil) }
                }
                presentInvitationWhenClear()
                Task {
                    let sharedPlanStore = AppData.sharedPlanStore(for: userID)
                    await sharedPlanStore.refresh()
                    let settings = await UNUserNotificationCenter.current()
                        .notificationSettings()
                    if [.authorized, .provisional, .ephemeral].contains(
                        settings.authorizationStatus
                    ), PushDevicePreference.isEnabled {
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                    await sharedPlanStore.drainNotificationReadOutbox()
                }
            }
            // Joining a plan, or Open in Plan on a circle, lands in the
            // Shared Plans tab (design §4.2).
            .onChange(of: sharedPlanRouter.generation) {
                selectedTab = .plans
            }
            .onChange(of: profileStore.requiresReauthentication) { _, required in
                guard required, AppData.isAccountDeletionPending else { return }
                accountDeletionPending = true
            }
            .alert(
                sharedLocationIssueTitle,
                isPresented: Binding(
                    get: { sharedLocationInbox.issue != nil },
                    set: { if !$0 { sharedLocationInbox.issue = nil } }
                )
            ) {
                Button("OK") {
                    sharedLocationInbox.issue = nil
                }
            } message: {
                Text(sharedLocationIssueMessage)
            }
            .sheet(isPresented: $showsInvitationConfirmation) {
                // The invitation stays in the inbox while you sign in, so
                // the sheet opens again once you have.
                SharedPlanJoinSheet(source: .link) {
                    selectedTab = .profile
                }
                .trackPage(.join, .sheet)
            }
            .confirmationDialog(
                "Log out and reset ComiNavi?",
                isPresented: $showsCatalogResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Log Out & Reset", role: .destructive) {
                    logOutAndResetAfterCatalogError()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes this account's Shared Plans, unsent changes, and downloaded catalog data.")
            }
    }

    /// Shows the Join Plan sheet for the link in the inbox once nothing
    /// else is presented (design §5.15): a sheet cannot open over another
    /// that is still on screen or dismissing.
    private func presentInvitationWhenClear() {
        guard invitationInbox.pending != nil, !showsInvitationConfirmation else { return }
        invitationPresentation?.cancel()
        invitationPresentation = Task {
            await SharedPlanPresentationGate.waitUntilClear()
            guard !Task.isCancelled, invitationInbox.pending != nil else { return }
            showsInvitationConfirmation = true
        }
    }

    /// A sign-in that was cancelled or interrupted after the service had
    /// answered left a valid session behind the sign-in screen.
    @MainActor
    private func openStoredSessionIfNeeded() async {
        guard await profileStore.openStoredSession() else { return }
        await profileStore.load()
    }

    /// Asks APNs for the device token again while the server has not
    /// confirmed one in this launch. A registration that failed on a bad
    /// network is otherwise not tried again before the next launch.
    @MainActor
    private func retryPushRegistrationIfNeeded() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard PushTokenRegistration.needsRetry(
            isConfirmed: PushTokenRegistration.isConfirmed,
            authorizationStatus: settings.authorizationStatus,
            deviceEnabled: PushDevicePreference.isEnabled
        ) else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    @MainActor
    private func retryPendingLogoutIfNeeded() async -> Bool {
        try? await CominaviServiceClient.shared.resumePendingLogout()
        return await CominaviServiceClient.shared.hasPendingLogout()
    }

    @MainActor
    private func retryPendingAccountDeletionIfNeeded() async -> Bool {
        let wasPending = await CominaviServiceClient.shared.hasPendingAccountDeletion()
        guard wasPending else {
            accountDeletionPending = false
            return false
        }
        accountDeletionPending = true
        do {
            _ = try await CominaviServiceClient.shared.resumePendingAccountDeletion()
            _ = try await AppData.finishAccountDeletionLocalCleanupIfNeeded()
            let remainsPending = await CominaviServiceClient.shared
                .hasPendingAccountDeletion()
            accountDeletionPending = remainsPending
            if !remainsPending { accountDeletionIssue = nil }
            return remainsPending
        } catch {
            accountDeletionIssue = error.localizedDescription
        }
        return true
    }

    @MainActor
    private func recoverCompletedCirclemsFlowIfPossible() async {
        guard let persisted = await CominaviServiceClient.shared
            .storedCirclemsAuthorizationCompletion()
        else { return }
        do {
            if try AppData.recoverCompletedCirclemsAuthorizationFlow(persisted) {
                try await CominaviServiceClient.shared.clearCirclemsAuthorizationCompletion(
                    flowRequestID: persisted.marker.flowRequestID
                )
            } else if try AppData.pendingCirclemsAuthorizationFlow() == nil {
                // The flow was already scrubbed and only the final marker-clear
                // write was interrupted.
                try await CominaviServiceClient.shared.clearCirclemsAuthorizationCompletion(
                    flowRequestID: persisted.marker.flowRequestID
                )
            }
        } catch {
            // Leave both protected records intact for the next lifecycle or
            // reachability retry. No legacy credential rotation is re-enabled.
        }
    }

    @MainActor
    private func recoverCompletedGoogleFlowIfPossible() async {
        guard let marker = await CominaviServiceClient.shared
            .storedGoogleAuthenticationCompletion()
        else { return }
        do {
            if let flow = try AppData.pendingGoogleAuthenticationFlow() {
                guard flow.requestID == marker.flowRequestID else {
                    throw CominaviServiceError.invalidResponse
                }
                try AppData.clearGoogleAuthenticationFlow()
            }
            try await CominaviServiceClient.shared.clearGoogleAuthenticationCompletion(
                flowRequestID: marker.flowRequestID
            )
        } catch {
            // Retain both protected records. A later lifecycle/reachability
            // pass finishes local cleanup without submitting the ID token again.
        }
    }

    @MainActor
    private func recoverCompletedAppleFlowIfPossible() async {
        guard let marker = await CominaviServiceClient.shared
            .storedAppleAuthenticationCompletion()
        else { return }
        do {
            if let flow = try AppData.pendingAppleAuthenticationFlow() {
                guard flow.requestID == marker.flowRequestID else {
                    throw CominaviServiceError.invalidResponse
                }
                try AppData.clearAppleAuthenticationFlow()
            }
            try await CominaviServiceClient.shared.clearAppleAuthenticationCompletion(
                flowRequestID: marker.flowRequestID
            )
        } catch {
            // Retain the protected code/token and completion marker until local
            // cleanup can finish without repeating Apple authorization.
        }
    }

    @ViewBuilder
    private var appContent: some View {
        switch EntryContentRoute.resolve(
            accountDeletionPending: accountDeletionPending,
            shouldShowSignIn: shouldShowSignIn
        ) {
        case .accountDeletion:
            AccountDeletionPendingView(
                issue: accountDeletionIssue,
                retry: {
                    Task { _ = await retryPendingAccountDeletionIfNeeded() }
                }
            )
        case .signIn:
            SignInView(
                onUseDemoData: {
                    leaveForcedSignIn()
                    catalogLibrary.selectMode(.demo)
                },
                googleInvitation: invitationInbox.isGoogleEntryEligible
                    ? invitationInbox.pending
                    : nil,
                googleSpecialEntry: googleSpecialEntryActive
            )
        case .app:
            ContentView(
                catalogLibrary: catalogLibrary,
                sharedLocationInbox: sharedLocationInbox,
                selection: $selectedTab,
                catalogResetAction: catalogResetAction
            )
        }
    }

    /// A broken catalog install must always have a way out. Demo data has
    /// no account to log out of, so it only offers the retry.
    private var catalogResetAction: CatalogResetAction? {
        guard catalogLibrary.mode != .demo else { return nil }
        return CatalogResetAction(
            isInProgress: isResettingAfterCatalogError,
            issue: catalogResetIssue,
            request: { showsCatalogResetConfirmation = true }
        )
    }

    /// `-cominavi-ui-testing-initial-tab map|explore|plans|profile` opens
    /// the app on that tab, so screenshot scripts reach a tab without a
    /// tap. Taps from simulator tools do not reach the app on every device.
    ///
    /// `-cominavi-ui-testing-open-circle` implies Explore. Any other test
    /// launch (demo data or another `-cominavi-ui-testing-…` argument) opens
    /// on Map. The tab is scene storage, so without this a
    /// test starts on the tab where an earlier test left the simulator.
    private func applyUITestingInitialTab() {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-cominavi-ui-testing-initial-tab"),
               arguments.indices.contains(index + 1),
               let tab = AppTab(rawValue: arguments[index + 1])
            {
                selectedTab = tab
            } else if !CircleUITestingHooks.openCircleIDs.isEmpty {
                // The circle opens from Explore.
                selectedTab = .explore
            } else if ScenarioLaunch.usesDemoData
                || arguments.contains(where: { $0.hasPrefix("-cominavi-ui-testing") })
            {
                selectedTab = .map
            }
        #endif
    }

    private func leaveForcedSignIn() {
        #if DEBUG
            isForcingSignInForTesting = false
        #endif
    }

    @MainActor
    private func receiveGoogleSpecialEntry(_ url: URL) -> Bool {
        if GoogleSpecialEntryLink.isTrigger(url) {
            do {
                _ = try AppData.prepareGoogleAuthenticationFlow(entryContext: .special)
                googleSpecialEntryActive = true
            } catch {
                googleSpecialEntryActive = true
            }
            return true
        }
        guard GoogleEntryGrantCallbackParser.isCallbackURL(url) else { return false }
        googleSpecialEntryActive = true
        Task {
            // Publication stays inside the service actor. A logout ordered
            // before this task clears the stored flow and rejects the callback.
            try? await CominaviServiceClient.shared
                .recordPendingGoogleEntryGrantCallback(url)
        }
        return true
    }

    @MainActor
    private func receiveAppleSpecialEntry(_ url: URL) -> Bool {
        if AppleSpecialEntryLink.isTrigger(url) {
            do {
                _ = try AppData.prepareAppleAuthenticationFlow(entryContext: .special)
                googleSpecialEntryActive = true
            } catch {
                googleSpecialEntryActive = true
            }
            return true
        }
        guard AppleEntryGrantCallbackParser.isCallbackURL(url) else { return false }
        googleSpecialEntryActive = true
        Task {
            try? await CominaviServiceClient.shared
                .recordPendingAppleEntryGrantCallback(url)
        }
        return true
    }

    private func importSharedLocationFromClipboardIfEnabled() {
        guard automaticallyReadsSharedLocations else { return }
        AppData.sharedLocationClipboardImporter.scheduleImportIfChanged(into: sharedLocationInbox)
    }

    private var sharedLocationIssueTitle: String {
        switch sharedLocationInbox.issue {
        case .invalidLink:
            String(localized: "Invalid shared location")
        case .clipboardDoesNotContainLocation:
            String(localized: "No shared location found")
        case .unsupportedEvent:
            String(localized: "Catalog unavailable").withoutPhraseMarks
        case .eventListUnavailable:
            String(localized: "Could not refresh the Comiket list")
        case .locationUnavailable:
            String(localized: "Location unavailable")
        case nil:
            ""
        }
    }

    private var sharedLocationIssueMessage: String {
        switch sharedLocationInbox.issue {
        case .invalidLink:
            String(localized: "This ComiNavi location link is invalid or unsupported.")
        case .clipboardDoesNotContainLocation:
            String(localized: "The clipboard does not contain a ComiNavi location link.")
        case .unsupportedEvent(let eventNumber):
            String.localizedStringWithFormat(
                String(localized: "The C%d catalog is not available."),
                eventNumber
            )
        case .eventListUnavailable(let eventNumber):
            String.localizedStringWithFormat(
                String(localized: "The C%d link could not open. Check your connection, then open the link again."),
                eventNumber
            )
        case .locationUnavailable:
            String(localized: "This location could not be found in the official catalog.")
        case nil:
            ""
        }
    }

    private func logOutAndResetAfterCatalogError() {
        guard !isResettingAfterCatalogError else { return }
        AppTrack.userIntent(
            .signOutStarted,
            data: ["reason": "catalog_error_reset"]
        )
        isResettingAfterCatalogError = true
        catalogResetIssue = nil
        let dataSource = AppData.circlems

        Task {
            let coordinator = ProfileLogoutCoordinator(
                revokeSession: {
                    try await CominaviServiceClient.shared.revokeSession()
                },
                isSignedInAgain: { await AppData.hasStoredSession() },
                clearLocalUserData: {
                    await AppData.clearSharedPlanUserData()
                    CirclemsBrowserSessionPreference().markSignedOut()
                    profileStore.clear()
                }
            )
            do {
                guard try await coordinator.perform() else {
                    isResettingAfterCatalogError = false
                    return
                }
            } catch {
                catalogResetIssue = error.localizedDescription
                isResettingAfterCatalogError = false
                return
            }

            userState.user = nil
            catalogLibrary.reset()
            await dataSource?.cleanAllCaches()
            do {
                try await CominaviCatalogInstaller.removeAllDownloadedData()
            } catch {
                catalogResetIssue = error.localizedDescription
            }
            isResettingAfterCatalogError = false
        }
    }
}

private struct AccountDeletionPendingView: View {
    let issue: String?
    let retry: () -> Void

    var body: some View {
        FocusedActionSurface(
            symbolName: "person.crop.circle.badge.xmark",
            tint: issue == nil ? .accentColor : .orange
        ) {
            // The same title style as the catalog status and error surfaces.
            PhraseText(String(localized: "Deleting your account"))
                .focusedSurfaceTitleStyle()
                .wrapsFully()

            if let issue {
                Text(issue)
                    .foregroundStyle(.orange)
                    .wrapsFully()
                    .padding(.top, Spacing.large)
            }

            FocusedActionButton(action: retry) {
                LucideLabel("Try Again", icon: "arrow.clockwise")
            }
            .padding(.top, Spacing.xxLarge)
            .accessibilityIdentifier("account-deletion-retry")
        }
    }
}

#Preview {
    EntryView()
        .environment(AppPowerPolicy())
}
