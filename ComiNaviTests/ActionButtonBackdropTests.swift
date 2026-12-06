import SwiftUI
import UIKit
import XCTest
@testable import ComiNavi

/// A secondary action shows its fill on the background it sits on, in
/// light and in dark mode alike. On the plain white background of a focused
/// state, the grouped fill was white too, so the button showed only its
/// hairline in light mode.
final class ActionButtonBackdropTests: XCTestCase {
    func testSecondaryFillShowsOnItsBackdropInBothModes() {
        let cases: [(ActionButtonBackdrop, UIColor)] = [
            (.grouped, .systemGroupedBackground),
            (.plain, .systemBackground),
        ]
        for (backdrop, background) in cases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                let fill = ActionButtonStyle.secondaryFill(on: backdrop).resolvedColor(with: traits)
                let base = background.resolvedColor(with: traits)
                let lighter = max(Self.luminance(of: fill, over: base), Self.luminance(of: base, over: base))
                let darker = min(Self.luminance(of: fill, over: base), Self.luminance(of: base, over: base))
                // The WCAG contrast ratio. A dark grouped card (#1C1C1E on
                // black) is about 1.23; a fill matching its background is 1.
                let contrast = (lighter + 0.05) / (darker + 0.05)
                XCTAssertGreaterThan(
                    contrast, 1.1,
                    "The secondary fill on a \(backdrop) backdrop does not show in \(style == .dark ? "dark" : "light") mode."
                )
            }
        }
    }

    /// The relative luminance of `color` composited over `base`.
    private static func luminance(of color: UIColor, over base: UIColor) -> CGFloat {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        base.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        func channel(_ top: CGFloat, _ bottom: CGFloat) -> CGFloat {
            let value = top * a + bottom * (1 - a)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r, br) + 0.7152 * channel(g, bg) + 0.0722 * channel(b, bb)
    }
}
