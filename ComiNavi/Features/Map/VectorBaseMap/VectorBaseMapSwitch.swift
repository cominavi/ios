import Foundation

/// Whether the interactive map draws the venue from our vector base map
/// (cominavi/cominavi#79) instead of the official raster artwork.
///
/// Off by default, so `main` keeps shipping the current map until acceptance
/// round 1 (#85) passes (#70 decision 12). Debug and Staging builds can turn
/// it on, and so can a TestFlight build that has the test build tools
/// (`TestBuildTools`) and that TestFlight installed. The same binary installed
/// from the App Store cannot, and a build without the tools never can: there
/// the switch is always off and Settings does not show it.
///
/// Turn it on with "Vector Map (Preview)" in Profile; it takes effect the
/// next time the app opens (`applyRequest`). In Debug and Staging builds,
/// turn it on for one launch with the launch argument
/// `-cominavi.map.vectorBaseMap YES` (UserDefaults reads launch arguments), or
/// for every launch of a simulator with
/// `xcrun simctl spawn booted defaults write <bundle id> cominavi.map.vectorBaseMap -bool YES`.
/// The map reads the switch when it is created.
enum VectorBaseMapSwitch {
    static let defaultsKey = "cominavi.map.vectorBaseMap"
    /// What the Settings toggle stores. `applyRequest` copies it to
    /// `defaultsKey` at launch, so the map, the event layer and the catalog
    /// never disagree about the switch within one launch.
    static let requestKey = "cominavi.map.vectorBaseMap.requested"
    static let defaultValue = false

    /// Fixed for a launch: the channel is the one remembered at launch, and
    /// `defaultsKey` changes only at launch (`applyRequest`).
    static var isEnabled: Bool {
        isEnabled(build: AppEnvironment.current.build, distribution: AppDistribution.atLaunch, defaults: .standard)
    }

    /// Whether the map draws the vector venue for this Comiket's catalog:
    /// the switch is on and the app bundles a registration for that
    /// Comiket. A catalog without one keeps the raster map, as if the switch
    /// were off, instead of a map that cannot place any venue
    /// (cominavi/cominavi#91). Fixed for a launch, like `isEnabled`.
    static func isEnabled(forComiket comiketNo: Int) -> Bool {
        isEnabled(forComiket: comiketNo, switchIsOn: isEnabled) { TableRegistration.bundled(comiketNo: $0) != nil }
    }

    static func isEnabled(forComiket comiketNo: Int, switchIsOn: Bool, hasRegistration: (Int) -> Bool) -> Bool {
        switchIsOn && hasRegistration(comiketNo)
    }

    /// Whether this installation may turn the switch on, and so whether
    /// Settings shows it. Unlike `isEnabled`, this follows the channel as
    /// soon as StoreKit reports it.
    static var isChangeable: Bool {
        isChangeable(in: AppEnvironment.current.build, distribution: AppDistribution.current)
    }

    static func isEnabled(
        build: AppBuildEnvironment,
        distribution: AppDistributionChannel?,
        defaults: UserDefaults,
        testBuildTools: Bool = TestBuildTools.isCompiledIn
    ) -> Bool {
        guard isChangeable(in: build, distribution: distribution, testBuildTools: testBuildTools),
              defaults.object(forKey: defaultsKey) != nil
        else {
            return defaultValue
        }
        // `bool(forKey:)`, not `as? Bool`: a launch argument arrives as the
        // string "YES" or "NO".
        return defaults.bool(forKey: defaultsKey)
    }

    /// Debug and Staging builds can always change the switch. A TestFlight
    /// build can only when it has the test build tools and StoreKit says
    /// TestFlight (or Xcode) installed it; an App Store install, one whose
    /// channel is not known yet, and any build without the tools cannot.
    static func isChangeable(
        in build: AppBuildEnvironment,
        distribution: AppDistributionChannel?,
        testBuildTools: Bool = TestBuildTools.isCompiledIn
    ) -> Bool {
        switch build {
        case .debug, .staging:
            true
        case .testFlight:
            testBuildTools && (distribution == .testFlight || distribution == .xcode)
        }
    }

    /// Copies the Settings choices (this switch and the event layer preview)
    /// to the keys the app reads. Runs once at launch, before any view reads
    /// them. An App Store install, and a build without the test build tools,
    /// forget them all, so a choice made under TestFlight never reaches them.
    static func applyRequest(
        build: AppBuildEnvironment,
        distribution: AppDistributionChannel?,
        defaults: UserDefaults,
        testBuildTools: Bool = TestBuildTools.isCompiledIn
    ) {
        if build == .testFlight, distribution == .appStore || !testBuildTools {
            for key in [
                requestKey, defaultsKey,
                EventLayerComiket.previewRequestKey, EventLayerComiket.defaultsKey, EventLayerComiket.dayDefaultsKey,
            ] {
                defaults.removeObject(forKey: key)
            }
            return
        }
        EventLayerComiket.applyPreviewRequest(defaults: defaults)
        guard defaults.object(forKey: requestKey) != nil else { return }
        defaults.set(defaults.bool(forKey: requestKey), forKey: defaultsKey)
    }

    static func applyRequest() {
        // Fixes the launch's channel before StoreKit can report a new one.
        _ = AppDistribution.atLaunch
        applyRequest(build: AppEnvironment.current.build, distribution: AppDistribution.current, defaults: .standard)
    }
}
