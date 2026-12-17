#if DEBUG
import Foundation

/// `-cominavi-ui-testing-blank-basemap` removes the network street map from
/// under the venue: the composed style keeps only the streets' background
/// layer, so a screenshot does not depend on which tiles have loaded. The
/// venue, which the app bundles, is unchanged.
///
/// Used by the screenshot baseline of cominavi/cominavi#102
/// (`docs/uikit-baseline.md`).
enum BlankBasemapForUITesting {
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("-cominavi-ui-testing-blank-basemap")

    /// The street style with only its background layers and no sources, or
    /// the style unchanged when the switch is off.
    static func streets(_ style: [String: Any]) -> [String: Any] {
        guard isEnabled else { return style }
        var blank = style
        blank["sources"] = [String: Any]()
        blank["layers"] = (style["layers"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "background" }
        return blank
    }
}
#endif
