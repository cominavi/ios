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

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    #if DEBUG
        /// `-cominavi-demo-data` launches (UI tests and simulator scripts)
        /// start from the first-run day. The day persists, so otherwise each
        /// launch starts where the previous one left it. The record that
        /// today's day was shown goes with it, so a launch on an event date
        /// (`-cominavi-scenario-date`, from 05:00) shows that day every time.
        private static func forgetDemoUIChoices() {
            let defaults = UserDefaults.standard
            for key in defaults.dictionaryRepresentation().keys
                where key.hasPrefix("CatalogLibrary.selectedDay.")
                || key.hasPrefix("CatalogLibrary.todaysDayTaken.")
            {
                defaults.removeObject(forKey: key)
            }
        }
    #endif

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    {
        #if DEBUG
        EventClock.observeSteps()
        #endif
        RemoteImagePipeline.configureCaches()
        // The map's layer filter, removed in 2026-12, stored its choice here.
        UserDefaults.standard.removeObject(forKey: "map.visibleLayers")
        // The New Map (Beta) setting, removed in 2026-12 with the raster
        // venue map, stored its choice here.
        UserDefaults.standard.removeObject(forKey: "cominavi.map.vectorBaseMap")
        UserDefaults.standard.removeObject(forKey: "cominavi.map.vectorBaseMap.requested")
        // The Test Build section's event layer takes effect here, before any
        // view reads it, where the build has the test tools.
        TestBuildTools.applyRequests()
        if AppEnvironment.current.build == .testFlight {
            Task { @MainActor in
                // Remembers whether TestFlight or the App Store installed
                // this binary, for Profile and for the next launch.
                let channel = await AppDistribution.resolve()
                if let channel {
                    SentrySDK.configureScope { $0.setTag(value: channel.rawValue, key: "build_channel") }
                }
                if channel == .appStore {
                    TestBuildTools.applyRequests()
                }
            }
        }

        Telemetry.shared.configure()
        SentrySDK.start { options in
            options.dsn = "https://36a7d7a2a5e4f350eef0142c1ec297e0@o4508052459225088.ingest.us.sentry.io/4508052462305280"
            options.tracesSampleRate = 0.5
            // Keep launch and HTTP propagation. Reduce automatic actions
            // where UIKit only supplies an anonymous container name.
            options.tracesSampler = { context in
                let trace = context.transactionContext
                if trace.operation.hasPrefix("ui.action"),
                   trace.name.contains("HostingController") || trace.name.hasPrefix("_Tt") {
                    return 0.1
                }
                return nil
            }
            options.enableMetricKit = !UserDefaults.standard.bool(forKey: "cominavi.telemetry.disableMetricKit")
            options.enableMetricKitRawPayload = false
            options.maxBreadcrumbs = 100
            options.enableAutoBreadcrumbTracking = true
            options.enableNetworkBreadcrumbs = true
            options.sendDefaultPii = false
            options.beforeSend = { DiagnosticURLs.redact(SharedPlanSyncDiagnostics.scrub($0)) }
            #if COMINAVI_STAGING
            options.environment = "staging"
            #else
            options.environment = "production"
            #endif
            options.tracePropagationTargets = [try! NSRegularExpression(pattern: FirstPartyRedirect.pattern)]
            options.enableUserInteractionTracing = true
            options.beforeBreadcrumb = { crumb in
                guard crumb.category != "touch" else { return nil }
                if crumb.category == "ui.lifecycle" { return nil }
                return DiagnosticURLs.redact(crumb)
            }
            options.beforeSendSpan = { APIObservation.filter($0) }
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
        // The app shows no PostHog surveys. With surveys on, PostHog swizzles
        // `layoutSublayers(of:)` of every view and queues a callback on each
        // layout pass, on the map's and the circle page's frames too.
        posthogConfig.surveys = false
        posthogConfig.captureScreenViews = false
        posthogConfig.captureElementInteractions = false
        posthogConfig.setBeforeSend({ event in Telemetry.shared.annotate(event) })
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
        if !ScenarioLaunch.hidesDebugger {
            DebugSwift.show()
        }
        if ScenarioLaunch.usesDemoData {
            Self.forgetDemoUIChoices()
        }
        // `-cominavi-scenario <name>`: fake service, seeded friends and plans.
        AppScenario.current?.install()
        LayoutProbeForUITesting.installIfRequested()
        #endif
        #if DEBUG || COMINAVI_STAGING
        // `-cominavi.seed.favorites <n>`: n favourites per day on the demo map.
        FavoriteSeed.installIfRequested()
        #endif

        AppTrack.syncIdentity(
            publicUserID: AppData.profileStore.profile?.id,
            restoring: AppData.restoringAnalyticsIdentity
        )
        #if !DEBUG
        SentrySDK.configureScope { scope in
            #if COMINAVI_STAGING
            scope.setTag(value: "staging", key: "build_channel")
            #else
            scope.setTag(value: AppDistribution.atLaunch?.rawValue ?? "unknown", key: "build_channel")
            #endif
        }
        #endif
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories([SharedPlanPushEvent.category])
        // Entry reminders follow the event layer, so a corrected official
        // time moves a reminder that is already set.
        ComiketReminderRefresher.shared.start()
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus),
               PushDevicePreference.isEnabled
            {
                application.registerForRemoteNotifications()
            }
        }

        return true
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        Telemetry.shared.record(.memory, .received)
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task {
            do {
                try await CominaviServiceClient.shared.registerPushToken(deviceToken)
                Telemetry.shared.record(.push, .registered)
                await MainActor.run { PushTokenRegistration.isConfirmed = true }
            } catch CominaviServiceError.notLoggedIn {
                Telemetry.shared.record(.push, .pending)
                // The app asks again when it next comes to the foreground.
            } catch {
                Telemetry.shared.record(.push, .failure(error))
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
        Telemetry.shared.record(.push, .failed)
        #if DEBUG
        print("APNs registration failed: \(error)")
        #endif
    }

    /// A tapped Shared Plan notification opens what it was about (design
    /// §4.2, §9 item 6).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let event = SharedPlanPushEvent.parse(response.notification.request.content.userInfo)
        else { return }
        Telemetry.shared.record(.push, .opened, source: .push)
        await MainActor.run {
            AppData.sharedPlanRouter.open(.event(planID: event.planID, eventID: event.eventID, source: .push))
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let isLocalReminder = notification.request.identifier.hasPrefix(
            SystemComiketNotificationScheduler.requestPrefix
        )
        let isRealtimeCircleUpdate = notification.request.content.userInfo["cominavi"] != nil
        if notification.request.trigger is UNPushNotificationTrigger {
            Telemetry.shared.record(.push, .received, source: .push)
        }
        guard isLocalReminder || isRealtimeCircleUpdate else { return [] }
        // A routine change to a plan is silent; it must not cover the screen
        // of someone who is using the app.
        if notification.request.content.interruptionLevel == .passive { return [.list] }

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
            EntryView()
                .environment(\.appHapticFeedback, hapticFeedback)
                .environment(powerPolicy)
                .sensoryFeedback(trigger: hapticFeedback.event) { _, event in
                    event.cue?.sensoryFeedback
                }
        }
    }
}
