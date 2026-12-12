import UIKit

extension UIFont {
    /// A Dynamic Type text style with a weight, as SwiftUI's
    /// `.subheadline.weight(.semibold)` makes it.
    ///
    /// `UIFontMetrics.scaledFont(for:)` on a fixed point size grows less
    /// than the text style at accessibility sizes, so a UIKit label built
    /// that way came out smaller than the SwiftUI text it replaces.
    static func textStyle(
        _ style: UIFont.TextStyle,
        weight: UIFont.Weight = .regular,
        monospacedDigits: Bool = false,
        compatibleWith traits: UITraitCollection? = nil
    ) -> UIFont {
        var descriptor = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).fontDescriptor
        if weight != .regular {
            descriptor = descriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        }
        if monospacedDigits {
            descriptor = descriptor.addingAttributes([
                .featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]],
            ])
        }
        return UIFont(descriptor: descriptor, size: 0)
    }
}
