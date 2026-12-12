import SwiftUI
import UIKit

/// A piece of SwiftUI inside a UIKit layout, for the parts of a screen that
/// are not ported yet. Auto Layout gives it a width; it takes the height its
/// SwiftUI content needs at that width, as inside a vertical `ScrollView`.
@MainActor
final class SwiftUIIsland {
    let controller = UIHostingController(rootView: AnyView(EmptyView()))
    private var height: NSLayoutConstraint
    /// Called when the SwiftUI content's height changes, 0 included.
    var onHeightChange: (CGFloat) -> Void = { _ in }

    var view: UIView { controller.view }

    init() {
        // The island sits inside a scroll view whose insets already hold the
        // bars, so it takes no safe area of its own.
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        height = controller.view.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true
    }

    /// Adds the island's controller to `parent`. Call before the first
    /// `setContent`, with the view already placed by the caller.
    func attach(to parent: UIViewController) {
        parent.addChild(controller)
        controller.didMove(toParent: parent)
    }

    func setContent(_ content: some View) {
        controller.rootView = AnyView(
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { [weak self] height in
                    self?.setHeight(height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        )
    }

    private func setHeight(_ value: CGFloat) {
        guard abs(height.constant - value) > 0.5 else { return }
        height.constant = value
        onHeightChange(value)
    }
}
