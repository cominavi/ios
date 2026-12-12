import Foundation

/// Whether the Map screen is drawn by the UIKit `MapViewController`
/// instead of the SwiftUI screen (cominavi/cominavi#102). While the rewrite
/// is in progress the controller hosts the map and the chrome not yet ported
/// as SwiftUI, so the switch tests how the screen is hosted.
///
/// Debug builds only, and off by default. Turn it on for one launch with the
/// launch argument `-cominavi-uikit-map YES` (UserDefaults reads
/// launch arguments), which is how the screenshot baseline shoots the UIKit
/// screen (`--extra-args`, docs/uikit-baseline.md). Staging and Release builds
/// compile the check to `false`, so the UIKit screen cannot be reached there.
///
/// Unlike `VectorBaseMapSwitch` it has no Profile setting: it is a tool for
/// comparing the two screens, not a choice for testers, and Profile has no
/// Debug-only section. Fixed for a launch: the screen reads it when it is built.
enum MapUIKitSwitch {
    static let defaultsKey = "cominavi-uikit-map"

    static let isEnabled: Bool = {
        #if DEBUG
        isEnabled(defaults: .standard)
        #else
        false
        #endif
    }()

    /// `bool(forKey:)`, not `as? Bool`: a launch argument arrives as the
    /// string "YES" or "NO". A missing key is off.
    static func isEnabled(defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }
}
