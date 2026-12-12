import Foundation

/// Whether circle details is drawn by the UIKit `CircleDetailViewController`
/// instead of the SwiftUI page (cominavi/cominavi#102). While the rewrite is
/// in progress the controller hosts the existing SwiftUI sections, so the
/// switch tests how the page is hosted, not its content.
///
/// Debug builds only, and off by default. Turn it on for one launch with the
/// launch argument `-cominavi-uikit-circle-detail YES` (UserDefaults reads
/// launch arguments), which is how the screenshot baseline shoots the UIKit
/// page (`--extra-args`, docs/uikit-baseline.md). Staging and Release builds
/// compile the check to `false`, so the UIKit page cannot be reached there.
///
/// Unlike `VectorBaseMapSwitch` it has no Profile setting: it is a tool for
/// comparing the two pages, not a choice for testers, and Profile has no
/// Debug-only section. Fixed for a launch: the page reads it when it is built.
enum CircleDetailUIKitSwitch {
    static let defaultsKey = "cominavi-uikit-circle-detail"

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
