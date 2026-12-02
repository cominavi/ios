//
//  ComiNaviApp.swift
//  ComiNavi
//
//  Created by Galvin Gao on 9/12/24.
//

#if DEBUG
import DebugSwift
#endif
import PostHog
import Sentry
import SwiftUI
import UserNotifications

private var isCominaviE2ESessionBridgeActive: Bool {
    #if DEBUG
        ProcessInfo.processInfo.environment["COMINAVI_E2E_SESSION_BRIDGE_ACTIVE"] == "1"
    #else
        false
    #endif
}

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    #if DEBUG
        /// `-cominavi-demo-data` launches (UI tests and simulator scripts)
        /// start from the first-run day and map layers. Both persist, so
        /// otherwise each launch starts where the previous one left them.
        private static func forgetDemoUIChoices() {
            let defaults = UserDefaults.standard
            for key in defaults.dictionaryRepresentation().keys
                where key.hasPrefix("CatalogLibrary.selectedDay.") || key == "map.visibleLayers"
            {
                defaults.removeObject(forKey: key)
            }
        }
    #endif

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    {
        RemoteImagePipeline.configureCaches()

        SentrySDK.start { options in
            options.dsn = "https://36a7d7a2a5e4f350eef0142c1ec297e0@o4508052459225088.ingest.us.sentry.io/4508052462305280"
            options.tracesSampleRate = 0.5 // Sample 50% of transactions
            options.maxBreadcrumbs = 100
            options.enableAutoBreadcrumbTracking = true
            options.enableNetworkBreadcrumbs = true
            options.sendDefaultPii = false
            // Screenshot-triggered feedback stays disabled. The report screen uses an explicit Photos picker.
            #if DEBUG
            options.enabled = false
            #else
            options.enabled = true
            #endif
        }

        #if !DEBUG
        let posthogConfig = PostHogConfig(
            projectToken: "phc_RFEZavxHTrPF8x3frBKZvO6rLNId8DEwq3y6YykY9uc",
            host: "https://us.i.posthog.com")
        PostHogSDK.shared.setup(posthogConfig)
        #endif

        #if DEBUG
        // DebugSwift's console reads stdout on the main run loop, and its
        // crash manager reads stderr on a background queue and prints each
        // line to stdout. A burst of stderr from the main thread (Xcode
        // mirrors os_log to stderr) fills the stdout pipe, blocks the stderr
        // reader, and then blocks the main thread: the app freezes for good.
        // XCUITest queries log enough to cause it. Without the console
        // capture, print goes straight to stdout; NSLog and os_log still
        // reach the in-app console through the stderr capture.
        DebugSwift.setup(disable: [.console])
        DebugSwift.Debugger.feedbackEnable = false
        if !ProcessInfo.processInfo.arguments.contains("-cominavi-ui-testing-hide-debugger") {
            DebugSwift.show()
        }
        if ProcessInfo.processInfo.arguments.contains("-cominavi-demo-data") {
            Self.forgetDemoUIChoices()
        }
        if ProcessInfo.processInfo.arguments.contains(
            "-cominavi-ui-testing-show-gps-location-warning"
        ) {
            FeatureOnboardingStore().reset(.gpsLocationModeWarning)
        }
        #endif

        if !isCominaviE2ESessionBridgeActive {
            AppTrack.user(AppData.userState.user)
            UNUserNotificationCenter.current().delegate = self
            Task { @MainActor in
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                if [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) {
                    application.registerForRemoteNotifications()
                }
            }
        }

        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task {
            do {
                try await CominaviServiceClient.shared.registerPushToken(deviceToken)
            } catch CominaviServiceError.notLoggedIn {
                // Registration is retried after a later authorized app launch.
            } catch {
                #if DEBUG
                print("ComiNavi push registration failed: \(error)")
                #endif
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        #if DEBUG
        print("APNs registration failed: \(error)")
        #endif
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let isLocalReminder = notification.request.identifier.hasPrefix(
            SystemComiketNotificationScheduler.requestPrefix
        )
        let isRealtimeCircleUpdate = notification.request.content.userInfo["cominavi"] != nil
        guard isLocalReminder || isRealtimeCircleUpdate else { return [] }

        return [.banner, .list, .sound]
    }
}

@main
struct ComiNaviApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var hapticFeedback = AppHapticFeedback()
    @State private var powerPolicy = AppPowerPolicy()

    var body: some Scene {
        WindowGroup {
            Group {
                if isCominaviE2ESessionBridgeActive {
                    Color.clear
                } else {
                    EntryView()
                }
            }
            .environment(\.appHapticFeedback, hapticFeedback)
            .environment(powerPolicy)
            .sensoryFeedback(trigger: hapticFeedback.event) { _, event in
                event.cue?.sensoryFeedback
            }
        }
    }
}
