import Foundation

/// Whether the interactive map draws the venue from our vector base map
/// (cominavi/cominavi#79) instead of the official raster artwork.
///
/// A user setting in every build, App Store included: "New Map (Beta)" in
/// Profile (`VectorMapSettingSection`). One TestFlight binary serves internal
/// and external testers and App Review, so the setting is not a test tool
/// (`TestBuildTools`). On by default since acceptance round 2
/// (cominavi/cominavi#86, #87); a user who turns it off keeps the raster
/// map.
///
/// The setting stores a request (`requestKey`) that takes effect the next
/// time the app opens (`applyRequest`). A catalog whose Comiket has no
/// bundled registration keeps the raster map whatever the setting
/// (`isEnabled(forComiket:)`, #91), and the Printable Map always uses the
/// raster (#70 decision 13).
///
/// In Debug and Staging builds, draw the raster map for one launch with the
/// launch argument `-cominavi.map.vectorBaseMap NO` (UserDefaults reads
/// launch arguments). The map reads the switch when it is created.
enum VectorBaseMapSwitch {
    static let defaultsKey = "cominavi.map.vectorBaseMap"
    /// What the Profile setting stores. `applyRequest` copies it to
    /// `defaultsKey` at launch, so the map, the event layer and the catalog
    /// never disagree about the switch within one launch.
    static let requestKey = "cominavi.map.vectorBaseMap.requested"
    static let defaultValue = true

    /// Fixed for a launch: `defaultsKey` changes only at launch
    /// (`applyRequest`).
    static var isEnabled: Bool {
        isEnabled(defaults: .standard)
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

    /// The switch in every build and from every channel.
    static func isEnabled(defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: defaultsKey) != nil else { return defaultValue }
        // `bool(forKey:)`, not `as? Bool`: a launch argument arrives as the
        // string "YES" or "NO".
        return defaults.bool(forKey: defaultsKey)
    }

    /// Copies the Profile setting to the switch. Runs once at launch, before
    /// any view reads the switch.
    static func applyRequest(defaults: UserDefaults) {
        guard defaults.object(forKey: requestKey) != nil else { return }
        defaults.set(defaults.bool(forKey: requestKey), forKey: defaultsKey)
    }

    static func applyRequest() {
        applyRequest(defaults: .standard)
    }
}
