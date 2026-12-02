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
    @State private var catalogLibrary = AppData.catalogLibrary
    @State private var sharedLocationInbox = AppData.sharedLocationInbox
    @State private var invitationInbox = AppData.sharedPlanInvitationInbox
    @State private var profileStore = AppData.profileStore
    @State private var userState = AppData.userState
    @State private var showsInvitationConfirmation = false
    /// The app's tab. It lives here, not in ContentView, so the invitation
    /// sheet can open Profile for sign-in.
    @SceneStorage("ContentView.selectedTab") private var selectedTab: AppTab = .map
    @State private var googleSpecialEntryActive = false
    @State private var accountDeletionPending = AppData.isAccountDeletionPending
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

    var body: some View {
        appContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear(perform: applyUITestingInitialTab)
            .onOpenURL { url in
                if GoogleSignInIDTokenProvider.handle(url) {
                    return
                } else if receiveAppleSpecialEntry(url) {
                    return
                } else if receiveGoogleSpecialEntry(url) {
                    return
                } else if AppData.receiveCirclemsAuthorizationCallback(url) {
                    return
                } else if invitationInbox.receive(url: url) {
                    showsInvitationConfirmation = true
                } else {
                    sharedLocationInbox.receive(url: url)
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
                await profileStore.load()
                if !shouldShowSignIn, catalogLibrary.phase == .idle {
                    catalogLibrary.start()
                }
                if profileStore.isIdentityVerified,
                   let userID = profileStore.profile?.id
                {
                    await AppData.sharedPlanStore(for: userID).load()
                }
                showsInvitationConfirmation = invitationInbox.pending != nil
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
                    try? await profileStore.drainPendingMutation()
                    guard profileStore.isIdentityVerified,
                          let userID = profileStore.profile?.id else { continue }
                    await AppData.sharedPlanStore(for: userID).networkBecameReachable()
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active else { return }
                importSharedLocationFromClipboardIfEnabled()
                Task {
                    let deletionPending = await retryPendingAccountDeletionIfNeeded()
                    guard !deletionPending else { return }
                    let logoutPending = await retryPendingLogoutIfNeeded()
                    guard !logoutPending else { return }
                    await recoverCompletedCirclemsFlowIfPossible()
                    await recoverCompletedGoogleFlowIfPossible()
                    await recoverCompletedAppleFlowIfPossible()
                    try? await profileStore.drainPendingMutation()
                    guard profileStore.isIdentityVerified,
                          let userID = profileStore.profile?.id else { return }
                    await AppData.sharedPlanStore(for: userID).drainRESTOutbox()
                }
            }
            .onChange(of: automaticallyReadsSharedLocations) { _, enabled in
                guard enabled else { return }
                importSharedLocationFromClipboardIfEnabled()
            }
            .onChange(of: verifiedProfileID, initial: true) { _, userID in
                guard let userID else { return }
                googleSpecialEntryActive = false
                // The provider that signed in has cleared its own flow. Drop
                // the unused one too, or it reopens the special entry later.
                try? AppData.retireUnsubmittedAuthenticationFlows()
                if catalogLibrary.phase == .idle {
                    catalogLibrary.start()
                }
                if invitationInbox.pending != nil {
                    showsInvitationConfirmation = true
                }
                Task {
                    await AppData.sharedPlanStore(for: userID).refresh()
                    let settings = await UNUserNotificationCenter.current()
                        .notificationSettings()
                    if [.authorized, .provisional, .ephemeral].contains(
                        settings.authorizationStatus
                    ) {
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                }
            }
            // The Shared Plans join sheet stores a pasted link in the inbox and
            // asks the root to show the same confirmation as an opened link.
            .onChange(of: invitationInbox.presentationRequestCount) {
                showsInvitationConfirmation = invitationInbox.pending != nil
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
                if let pending = invitationInbox.pending {
                    SharedPlanInvitationSheet(
                        pending: pending,
                        profileStore: profileStore,
                        invitationInbox: invitationInbox,
                        onDismiss: { showsInvitationConfirmation = false },
                        // The invitation stays pending, so the sheet opens
                        // again after sign-in completes.
                        onSignIn: {
                            showsInvitationConfirmation = false
                            selectedTab = .profile
                        }
                    )
                }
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
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-show-explore-onboarding"
            ) {
                ExploreOnboardingUITestSurface()
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-catalog-loading"
            ) {
                CatalogStatusSurface(
                    symbolName: "map",
                    eyebrow: "C108",
                    title: String(localized: "Opening catalog…"),
                    subtitle: String(localized: "The map and the circle list open when the catalog is ready.")
                ) {
                    CatalogActivityIndicator(
                        accessibilityLabel: String(localized: "Opening catalog…")
                    )
                }
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-catalog-download"
            ) {
                CatalogStatusSurface(
                    symbolName: "map",
                    eyebrow: "C108",
                    title: String(localized: "Downloading catalog…"),
                    subtitle: String(localized: "This can take a few minutes. You can use Shared Plans and Profile in the meantime.")
                ) {
                    DownloadProgressView(progresses: [
                        .init(
                            type: .main,
                            totalBytes: 4_880_130,
                            completedBytes: 2_600_000,
                            bytesPerSecond: 840_000
                        ),
                        .init(
                            type: .image,
                            totalBytes: 341_840_565,
                            completedBytes: 94_000_000,
                            bytesPerSecond: 7_650_000
                        ),
                    ])
                }
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-catalog-error"
            ) {
                CatalogErrorSurface(
                    symbolName: "exclamationmark.triangle.fill",
                    title: String(localized: "Catalog unavailable"),
                    message: String(
                        localized: "Failed to load the Comiket catalog information."
                    ),
                    advice: String(localized: "Please try again.")
                ) {
                    FocusedActionButton {
                        // This debug action is intentionally inert; it exists only
                        // for screenshot and accessibility review.
                    } label: {
                        LucideLabel("Try Again", icon: "arrow.clockwise")
                    }

                    FocusedActionButton(
                        role: .destructive,
                        emphasis: .secondary,
                        tint: .red,
                        action: {}
                    ) {
                        LucideLabel(
                            "Log Out & Reset",
                            icon: "person.crop.circle.badge.minus"
                        )
                    }
                }
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-explore-multi-post-longpress"
            ) {
                ExploreLongPressUITestHost()
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shinagaki-lightbox-cancel-save"
            ) {
                ShinagakiCancellationTestHost(
                    pages: Self.shinagakiTestPages,
                    photoSaver: Self.shinagakiDelayedTestPhotoSaver
                )
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shinagaki-media-gallery"
            ) {
                ShinagakiMediaGalleryTestHost(
                    postID: "ui-test-post",
                    media: Self.shinagakiGalleryTestMedia,
                    accessibilityLabel: "UI test Shinagaki",
                    imageLoader: { url in
                        switch url.lastPathComponent {
                        case "first.jpg": Self.shinagakiTestImage
                        case "second.jpg": Self.shinagakiWideTestImage
                        default: nil
                        }
                    }
                )
                .padding()
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shinagaki-lightbox"
            ) {
                ShinagakiLightbox(
                    pages: Self.shinagakiTestPages,
                    selectedPageID: "test-page-1",
                    photoSaver: Self.shinagakiTestPhotoSaver
                )
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-no-catalog-shell"
            ) {
                ContentView(
                    catalogLibrary: Self.noCatalogTestLibrary,
                    sharedLocationInbox: sharedLocationInbox
                )
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shared-plan-purchases"
            ) {
                SharedPlanPurchaseUITestSurface()
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shared-plan-list"
            ) {
                SharedPlanListUITestSurface()
            } else if ProcessInfo.processInfo.arguments.contains(
                "-cominavi-ui-testing-shared-plan-empty"
            ) {
                SharedPlanEmptyUITestSurface()
            } else {
                regularAppContent
            }
        #else
            regularAppContent
        #endif
    }

    @ViewBuilder
    private var regularAppContent: some View {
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

    #if DEBUG
        /// The no-catalog shell must not depend on what an earlier launch
        /// saved: the shared library restores the last catalog mode, and the
        /// demo catalog always loads.
        private static let noCatalogTestLibrary = CatalogLibrary(
            sources: [.cominavi: UnavailableCatalogTestSource()],
            defaults: UserDefaults(suiteName: "ComiNavi.UITests.NoCatalogShell") ?? .standard,
            initialMode: .cominavi
        )

        private static let shinagakiTestImage = UIGraphicsImageRenderer(
            size: CGSize(width: 840, height: 1_188)
        ).image { context in
            UIColor.systemBackground.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 840, height: 1_188))

            UIColor.systemGreen.setStroke()
            context.cgContext.setLineWidth(12)
            context.cgContext.stroke(
                CGRect(x: 80, y: 80, width: 680, height: 1_028)
            )

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.label,
            ]
            NSString(string: "SHINAGAKI")
                .draw(at: CGPoint(x: 150, y: 500), withAttributes: attributes)
        }

        private static let shinagakiWideTestImage = UIGraphicsImageRenderer(
            size: CGSize(width: 1_188, height: 600)
        ).image { context in
            UIColor.systemBackground.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 1_188, height: 600))

            UIColor.systemRed.setStroke()
            context.cgContext.setLineWidth(12)
            context.cgContext.stroke(
                CGRect(x: 80, y: 80, width: 1_028, height: 440)
            )

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.label,
            ]
            NSString(string: "PAGE 2")
                .draw(at: CGPoint(x: 450, y: 250), withAttributes: attributes)
        }

        private static var shinagakiTestPages: [ShinagakiLightboxPage] {
            [
                ShinagakiLightboxPage(
                    id: "test-page-1",
                    image: shinagakiTestImage,
                    accessibilityLabel: "Test Shinagaki page 1"
                ),
                ShinagakiLightboxPage(
                    id: "test-page-2",
                    image: shinagakiWideTestImage,
                    accessibilityLabel: "Test Shinagaki page 2"
                ),
            ]
        }

        private static let shinagakiGalleryTestMedia = [
            CatalogShinagakiMedia(
                kind: .photo,
                url: URL(string: "https://ui-test.invalid/first.jpg")!,
                previewURL: nil
            ),
            CatalogShinagakiMedia(
                kind: .photo,
                url: URL(string: "https://ui-test.invalid/second.jpg")!,
                previewURL: nil
            ),
        ]

        private static var shinagakiTestPhotoSaver: ShinagakiPhotoSaver {
            let expectedImageData = shinagakiWideTestImage.pngData()
            return ShinagakiPhotoSaver(
                requestAuthorization: { .authorized },
                performChanges: { imageData in
                    guard imageData == expectedImageData else {
                        throw ShinagakiUITestSaveError.unexpectedImage
                    }
                }
            )
        }

        private static var shinagakiDelayedTestPhotoSaver: ShinagakiPhotoSaver {
            ShinagakiPhotoSaver(
                requestAuthorization: {
                    UserDefaults.standard.set(
                        true,
                        forKey: ShinagakiCancellationTestHost.authorizationStartedKey
                    )
                    try? await Task.sleep(for: .seconds(1))
                    UserDefaults.standard.set(
                        true,
                        forKey: ShinagakiCancellationTestHost.authorizationResumedKey
                    )
                    return .authorized
                },
                performChanges: { _ in
                    UserDefaults.standard.set(
                        true,
                        forKey: ShinagakiCancellationTestHost.photoSavePerformedKey
                    )
                }
            )
        }

        private struct ShinagakiCancellationTestHost: View {
            nonisolated static let authorizationStartedKey =
                "cominavi-ui-testing-shinagaki-authorization-started"
            nonisolated static let authorizationResumedKey =
                "cominavi-ui-testing-shinagaki-authorization-resumed"
            nonisolated static let photoSavePerformedKey =
                "cominavi-ui-testing-shinagaki-photo-save-performed"

            let pages: [ShinagakiLightboxPage]
            let photoSaver: ShinagakiPhotoSaver

            @State private var isPresented = true
            @State private var didResetTestState = false
            @AppStorage(Self.authorizationStartedKey)
            private var authorizationStarted = false
            @AppStorage(Self.authorizationResumedKey)
            private var authorizationResumed = false
            @AppStorage(Self.photoSavePerformedKey)
            private var photoSavePerformed = false

            var body: some View {
                VStack {
                    Text("Lightbox dismissed")
                        .accessibilityIdentifier(
                            "shinagaki-test-lightbox-dismissed"
                        )
                    if authorizationStarted {
                        Text("Authorization started")
                            .accessibilityIdentifier(
                                "shinagaki-test-authorization-started"
                            )
                    }
                    if authorizationResumed {
                        Text("Authorization resumed")
                            .accessibilityIdentifier(
                                "shinagaki-test-authorization-resumed"
                            )
                    }
                    if photoSavePerformed {
                        Text("Photo save performed")
                            .accessibilityIdentifier(
                                "shinagaki-test-photo-save-performed"
                            )
                    }
                }
                .onAppear {
                    guard !didResetTestState else { return }
                    didResetTestState = true
                    authorizationStarted = false
                    authorizationResumed = false
                    photoSavePerformed = false
                }
                .sheet(isPresented: $isPresented) {
                    ShinagakiLightbox(
                        pages: pages,
                        selectedPageID: pages[0].id,
                        photoSaver: photoSaver
                    )
                }
            }
        }

        private enum ShinagakiUITestSaveError: Error {
            case unexpectedImage
        }
    #endif

    /// `-cominavi-ui-testing-initial-tab map|explore|plans|profile` opens
    /// the app on that tab, so screenshot scripts reach a tab without a
    /// tap. Taps from simulator tools do not reach the app on every device.
    ///
    /// Any other test launch (demo data or a `-cominavi-ui-testing-…`
    /// fixture) opens on Map. The tab is scene storage, so without this a
    /// test starts on the tab where an earlier test left the simulator.
    private func applyUITestingInitialTab() {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-cominavi-ui-testing-initial-tab"),
               arguments.indices.contains(index + 1),
               let tab = AppTab(rawValue: arguments[index + 1])
            {
                selectedTab = tab
            } else if arguments.contains(where: {
                $0 == "-cominavi-demo-data" || $0.hasPrefix("-cominavi-ui-testing")
            }) {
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
        AppData.sharedLocationClipboardImporter.importIfChanged(into: sharedLocationInbox)
    }

    private var sharedLocationIssueTitle: String {
        switch sharedLocationInbox.issue {
        case .invalidLink:
            String(localized: "Invalid shared location")
        case .clipboardDoesNotContainLocation:
            String(localized: "No shared location found")
        case .unsupportedEvent:
            String(localized: "Catalog unavailable")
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
                clearLocalUserData: {
                    await AppData.clearSharedPlanUserData()
                    profileStore.clear()
                }
            )
            do {
                try await coordinator.perform()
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

#if DEBUG
private struct ExploreOnboardingUITestSurface: View {
    @State private var catalogLibrary = CatalogLibrary(initialMode: .demo)
    @State private var selectedDay = 1

    var body: some View {
        Group {
            if let dataSource = catalogLibrary.dataSource,
               dataSource.readiness == .ready
            {
                ExploreView(dataSource: dataSource, selectedDay: $selectedDay) {
                    EmptyView()
                }
            } else {
                ProgressView("Preparing Explore…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            if catalogLibrary.phase == .idle {
                catalogLibrary.start()
            }
        }
    }
}
#endif

private struct AccountDeletionPendingView: View {
    let issue: String?
    let retry: () -> Void

    var body: some View {
        FocusedActionSurface(
            symbolName: "person.crop.circle.badge.xmark",
            tint: issue == nil ? .accentColor : .orange
        ) {
            // The same title style as the catalog status and error surfaces.
            Text("Deleting your account")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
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

#if DEBUG
    /// A catalog source with no events, for the no-catalog UI-test shell.
    private struct UnavailableCatalogTestSource: CatalogSource {
        let mode = CatalogDataMode.cominavi

        func availableEvents() async throws -> [CatalogEvent] { [] }

        func configuration(
            for event: CatalogEvent,
            progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
        ) async throws -> CatalogDataSourceConfiguration {
            throw CatalogLibraryError.noAvailableCatalogs
        }

        func recoveryConfiguration(
            for event: CatalogEvent,
            progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
        ) async throws -> CatalogDataSourceConfiguration {
            throw CatalogLibraryError.noAvailableCatalogs
        }
    }
#endif
