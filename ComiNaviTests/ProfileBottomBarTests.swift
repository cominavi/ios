@testable import ComiNavi
import UIKit
import XCTest

final class ProfileBottomBarTests: XCTestCase {
    /// A disabled primary capsule's label ("Select circles to add") reads at
    /// 4.5:1 or more. The fills are the greys a disabled `.glassProminent`
    /// capsule takes, sampled from iOS 27 simulator screenshots: over the
    /// page's background and over list rows, which lighten the glass in
    /// dark mode. The old near-black label measured about 2.1:1 in dark.
    func testDisabledCapsuleLabelReadsOnTheDisabledFill() throws {
        let fills: [(String, UIUserInterfaceStyle, UIColor)] = [
            ("light", .light, UIColor(red: 0xDF / 255, green: 0xDF / 255, blue: 0xE1 / 255, alpha: 1)),
            ("light over rows", .light, UIColor(red: 0xE3 / 255, green: 0xE3 / 255, blue: 0xE3 / 255, alpha: 1)),
            ("dark", .dark, UIColor(red: 0x4F / 255, green: 0x4F / 255, blue: 0x4F / 255, alpha: 1)),
            ("dark over rows", .dark, UIColor(red: 0x63 / 255, green: 0x63 / 255, blue: 0x65 / 255, alpha: 1)),
        ]
        for (name, style, fill) in fills {
            let label = ProfileBottomBarButton.disabledLabel
                .resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            let ratio = try contrastRatio(composite(label, over: fill), fill)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name): \(ratio)")
        }
    }

    private func composite(_ top: UIColor, over bottom: UIColor) throws -> UIColor {
        let (tr, tg, tb, ta) = try components(top)
        let (br, bg, bb, _) = try components(bottom)
        return UIColor(
            red: tr * ta + br * (1 - ta),
            green: tg * ta + bg * (1 - ta),
            blue: tb * ta + bb * (1 - ta),
            alpha: 1
        )
    }

    private func components(_ color: UIColor) throws -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        return (red, green, blue, alpha)
    }

    private func contrastRatio(_ first: UIColor, _ second: UIColor) throws -> Double {
        let lighter = max(try luminance(first), try luminance(second))
        let darker = min(try luminance(first), try luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// WCAG relative luminance of an opaque sRGB colour.
    private func luminance(_ color: UIColor) throws -> Double {
        let (red, green, blue, _) = try components(color)
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(channel)
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
