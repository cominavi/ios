#if DEBUG
import Foundation

/// `-cominavi-ui-testing-blank-basemap` replaces the street basemap under the
/// raster venue map with one flat background in the map's own colour, so a
/// screenshot does not depend on which network tiles have loaded. The venue
/// artwork, drawn by the SpriteKit scene, is unchanged. The New Map keeps its
/// style, because its venue is part of that style.
///
/// Used by the screenshot baseline of cominavi/cominavi#102
/// (`docs/uikit-baseline.md`).
enum BlankBasemapForUITesting {
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("-cominavi-ui-testing-blank-basemap")

    /// A style file with a single background layer, or nil when the switch
    /// is off.
    static func styleURL(for appearance: UnifiedMapAppearance) -> URL? {
        guard isEnabled else { return nil }
        // The palette's `mapBackground`: white 0.94 in light,
        // (0.055, 0.063, 0.071) in dark.
        let color = appearance == .dark ? "#0E1012" : "#F0F0F0"
        let json = """
        {"version":8,"sources":{},"layers":[{"id":"background","type":"background","paint":{"background-color":"\(color)"}}]}
        """
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cominavi-blank-basemap-\(appearance == .dark ? "dark" : "light").json")
        do {
            try Data(json.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
#endif
