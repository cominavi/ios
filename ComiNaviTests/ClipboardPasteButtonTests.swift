@testable import ComiNavi
import UIKit
import XCTest

@MainActor
final class ClipboardPasteButtonTests: XCTestCase {
    /// "Paste" on the row accessory's capsule reads at 4.5:1 or more in
    /// every appearance; white on the light lime accent did not.
    func testRowAccessoryLabelReadsOnItsCapsuleInEveryAppearance() throws {
        XCTAssertNotNil(UIColor(named: "AccentColor"), "The test must check the app's accent")
        let appearances: [(String, UITraitCollection)] = [
            ("light", UITraitCollection(userInterfaceStyle: .light)),
            ("dark", UITraitCollection(userInterfaceStyle: .dark)),
            ("light, increased contrast", UITraitCollection {
                $0.userInterfaceStyle = .light
                $0.accessibilityContrast = .high
            }),
            ("dark, increased contrast", UITraitCollection {
                $0.userInterfaceStyle = .dark
                $0.accessibilityContrast = .high
            }),
        ]
        for (name, traits) in appearances {
            let foreground = ClipboardPasteButton.rowAccessoryForeground.resolvedColor(with: traits)
            let background = ClipboardPasteButton.rowAccessoryBackground.resolvedColor(with: traits)
            let ratio = try contrastRatio(foreground, background)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name): \(ratio)")
        }
    }

    /// The row accessory's capsule is measured at the text size it is
    /// given, not at the host's own, which can still hold the previous
    /// size: after the text got smaller, the capsule kept its large size
    /// and squeezed the row's title into a column (cominavi/cominavi#110
    /// PA14).
    func testRowAccessoryCapsuleFollowsTheGivenTextSize() {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .labelOnly
        configuration.cornerStyle = .capsule
        let host = ClipboardPasteButton.PasteControlHost(
            control: ClipboardPasteButton.HitAreaPasteControl(configuration: configuration),
            fillsHeight: false,
            measuresLabel: true
        )
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let regular = host.naturalSize(traits: UITraitCollection(preferredContentSizeCategory: .large))
        let large = host.naturalSize(traits: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        XCTAssertLessThan(regular.width, large.width)
        XCTAssertLessThan(regular.height, large.height)
    }

    private func contrastRatio(_ first: UIColor, _ second: UIColor) throws -> Double {
        let lighter = max(try luminance(first), try luminance(second))
        let darker = min(try luminance(first), try luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// WCAG relative luminance of an opaque sRGB colour.
    private func luminance(_ color: UIColor) throws -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(alpha, 1, accuracy: 0.001, "The capsule must be opaque")
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(channel)
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
