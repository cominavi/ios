import SwiftUI
import UIKit
import XCTest

@testable import ComiNavi

/// The size contract of the shared controls in docs/design-system.md: every
/// control reaches the 44 pt hit area, and controls that play one role share
/// one size. A screen that routes its buttons through these components gets
/// the contract for free; these tests keep the components honest.
final class DesignSystemControlSizeTests: XCTestCase {
    @MainActor
    func testActionButtonsMeetTheirMinimumHeights() {
        for role in [ActionButtonStyle.Role.primary, .secondary, .tertiary, .destructive] {
            let regular = fittingSize(
                Button("Save") {}.buttonStyle(ActionButtonStyle(role: role))
            )
            XCTAssertEqual(regular.height, HitArea.minimum, accuracy: 0.5, "\(role) regular")

            let large = fittingSize(
                Button("Save") {}.buttonStyle(ActionButtonStyle(role: role, size: .large))
            )
            XCTAssertEqual(large.height, 50, accuracy: 0.5, "\(role) large")
        }
    }

    @MainActor
    func testChipsPadTheirCapsuleToTheHitArea() {
        let plain = fittingSize(Button("All") {}.buttonStyle(.chip))
        let selected = fittingSize(Button("All") {}.buttonStyle(.chip(selected: true)))

        XCTAssertEqual(plain.height, HitArea.minimum, accuracy: 0.5)
        XCTAssertEqual(selected.height, plain.height, accuracy: 0.5)
    }

    @MainActor
    func testChipTonesShareOneSize() {
        let neutral = fittingSize(Button("All") {}.buttonStyle(.chip))

        for tone in [ChipButtonStyle.Tone.inset, .accentTint] {
            let size = fittingSize(Button("All") {}.buttonStyle(.chip(tone: tone)))
            XCTAssertEqual(size.height, neutral.height, accuracy: 0.5, "\(tone)")
            XCTAssertEqual(size.width, neutral.width, accuracy: 0.5, "\(tone)")
        }
    }

    /// The presets drew a 48 pt `.bordered` capsule with their own padding,
    /// taller than every other chip.
    @MainActor
    func testPurchasePresetChipsUseTheChipHeight() {
        let row = fittingSize(SharedPlanPurchaseItemPresetRow { _ in })

        XCTAssertEqual(row.height, HitArea.minimum, accuracy: 0.5)
    }

    @MainActor
    func testRoundMapControlsShareOneSize() {
        let icon = fittingSize(MapChromeIconLabel(icon: "magnifyingglass"))
        XCTAssertEqual(icon.width, HitArea.minimum, accuracy: 0.5)
        XCTAssertEqual(icon.height, HitArea.minimum, accuracy: 0.5)

        let close = fittingSize(MapSheetCloseButton {})
        XCTAssertGreaterThanOrEqual(close.width, HitArea.minimum - 0.5)
        XCTAssertGreaterThanOrEqual(close.height, HitArea.minimum - 0.5)
    }

    /// SwiftUI's `PasteButton` drew about 34 pt tall on iOS 26, under the hit
    /// area, and ignored `.controlSize(.large)`.
    @MainActor
    func testPasteControlReachesTheHitArea() {
        let size = fittingSize(ClipboardPasteButton { _ in })

        // Only the height: the control reports its width once it is in a
        // window, and the width is the system's choice.
        XCTAssertGreaterThanOrEqual(size.height, HitArea.minimum - 0.5)
    }

    @MainActor
    private func fittingSize(_ view: some View) -> CGSize {
        let host = UIHostingController(rootView: view.fixedSize())
        return host.sizeThatFits(
            in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        )
    }
}
