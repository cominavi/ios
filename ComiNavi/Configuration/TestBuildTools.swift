import Foundation

/// Whether this binary contains the Profile "Test Build" section and what it
/// turns on: the event layer preview (`EventLayerComiket`).
///
/// StoreKit cannot keep these tools from App Review: App Review installs the
/// build in the sandbox, which StoreKit reports as TestFlight. So the tools
/// are compiled in only where the build asks for them, with the Swift
/// condition `COMINAVI_TEST_BUILD_TOOLS`. The internal TestFlight lane
/// (`fastlane ios beta`) sets it; every build that may go to App Review
/// leaves it out (`docs/testflight.md`). Debug and Staging builds have the
/// tools whatever the condition.
enum TestBuildTools {
    #if COMINAVI_TEST_BUILD_TOOLS
    static let isCompiledIn = true
    #else
    static let isCompiledIn = false
    #endif

    /// Whether this installation has the tools, and so whether Profile shows
    /// the section. It follows the channel as soon as StoreKit reports it.
    static var isAvailable: Bool {
        isAvailable(in: AppEnvironment.current.build, distribution: AppDistribution.current)
    }

    /// Debug and Staging builds always have the tools. A TestFlight build
    /// has them only when they are compiled in and StoreKit says TestFlight
    /// (or Xcode) installed it; an App Store install, one whose channel is
    /// not known yet, and any build without them do not.
    static func isAvailable(
        in build: AppBuildEnvironment,
        distribution: AppDistributionChannel?,
        testBuildTools: Bool = isCompiledIn
    ) -> Bool {
        switch build {
        case .debug, .staging:
            true
        case .testFlight:
            testBuildTools && (distribution == .testFlight || distribution == .xcode)
        }
    }

    /// Copies the Test Build section's choice (the event layer preview) to
    /// the keys the app reads. Runs once at launch, before any view reads
    /// them. An App Store install, and a build without the tools, forget it,
    /// so a choice made under TestFlight never reaches them. The vector map
    /// switch is a user setting, not a tool: `VectorBaseMapSwitch.applyRequest`.
    static func applyRequests(
        build: AppBuildEnvironment,
        distribution: AppDistributionChannel?,
        defaults: UserDefaults,
        testBuildTools: Bool = isCompiledIn
    ) {
        if build == .testFlight, distribution == .appStore || !testBuildTools {
            for key in [EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey] {
                defaults.removeObject(forKey: key)
            }
            return
        }
        EventLayerComiket.applyPreviewRequest(defaults: defaults)
    }

    static func applyRequests() {
        // Fixes the launch's channel before StoreKit can report a new one.
        _ = AppDistribution.atLaunch
        applyRequests(build: AppEnvironment.current.build, distribution: AppDistribution.current, defaults: .standard)
    }
}
