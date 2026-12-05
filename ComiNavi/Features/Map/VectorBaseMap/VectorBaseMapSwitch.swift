import Foundation

/// Whether the interactive map draws the venue from our vector base map
/// (cominavi/cominavi#79) instead of the official raster artwork.
///
/// Off by default, so `main` keeps shipping the current map until acceptance
/// round 1 (#85) passes (#70 decision 12). Debug and Staging builds can turn
/// it on; TestFlight and App Store builds cannot.
///
/// Turn it on for one launch with the launch argument
/// `-cominavi.map.vectorBaseMap YES` (UserDefaults reads launch arguments), or
/// for every launch of a simulator with
/// `xcrun simctl spawn booted defaults write <bundle id> cominavi.map.vectorBaseMap -bool YES`.
/// The map reads the switch when it is created.
enum VectorBaseMapSwitch {
    static let defaultsKey = "cominavi.map.vectorBaseMap"
    static let defaultValue = false

    static var isEnabled: Bool {
        isEnabled(build: AppEnvironment.current.build, defaults: .standard)
    }

    static func isEnabled(build: AppBuildEnvironment, defaults: UserDefaults) -> Bool {
        guard isChangeable(in: build), defaults.object(forKey: defaultsKey) != nil else {
            return defaultValue
        }
        // `bool(forKey:)`, not `as? Bool`: a launch argument arrives as the
        // string "YES" or "NO".
        return defaults.bool(forKey: defaultsKey)
    }

    static func isChangeable(in build: AppBuildEnvironment) -> Bool {
        #if COMINAVI_TESTFLIGHT
        return false
        #else
        return build != .testFlight
        #endif
    }
}
