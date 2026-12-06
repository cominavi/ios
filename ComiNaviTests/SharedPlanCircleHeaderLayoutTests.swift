@testable import ComiNavi
import UIKit
import XCTest

/// The left edges of the Circle screen's header card (design §5.4).
@MainActor
final class SharedPlanCircleHeaderLayoutTests: XCTestCase {
    /// At accessibility sizes the header drops its cut and the sold-out row
    /// drops its glyph and stacks Available Again under its line. The
    /// header's text, the sold-out line, Available Again and the separator
    /// between the two rows then make one left edge on the card.
    func testAtAccessibilitySizesTheHeaderAndTheSoldOutRowShareOneLeftEdge() {
        for category in [UIContentSizeCategory.accessibilityMedium, .accessibilityExtraExtraExtraLarge] {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            XCTAssertEqual(
                SharedPlanCircleHeader.cardLeading(isAccessibilitySize: true),
                SharedPlanCircleSoldOutRow.textInset(compatibleWith: traits),
                "\(category.rawValue)"
            )
        }
    }
}
