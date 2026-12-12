import SwiftUI
import UIKit

/// SwiftUI map chrome inside `MapViewController`, for the controls not yet
/// ported. Each island covers the whole screen, under the same safe area as
/// the SwiftUI screen, and places its content with the same modifiers, so
/// the two screens lay out alike and a `.global` frame is a window frame (it
/// is relative to the hosting view, which starts at the window's origin).
///
/// A hosting view takes every touch inside its bounds, even where its
/// SwiftUI content draws nothing. Over the map that would swallow pans, so
/// the island takes touches only inside the frame its content draws, and
/// none when the content is empty.
@MainActor
final class MapChromeIsland: UIView {
    let controller = UIHostingController(rootView: AnyView(EmptyView()))
    /// The content's frame in this view, as SwiftUI last laid it out.
    private var contentFrame: CGRect = .zero

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            controller.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Adds the island's controller to `parent`. Call after placing the
    /// island in `parent`'s view.
    func attach(to parent: UIViewController) {
        parent.addChild(controller)
        controller.didMove(toParent: parent)
    }

    /// `content`, placed by `placement` as the SwiftUI screen's ZStack
    /// places it. Touches count inside `content`'s frame only.
    func setContent<Content: View, Placed: View>(
        _ content: Content,
        placement: (AnyView) -> Placed
    ) {
        let measured = AnyView(
            // A ZStack is measured even when its content is empty, so an
            // island that shows nothing takes no touches.
            ZStack { content }
                // `.global` is this view's own space: the hosting view fills
                // it. A named space on the root would start at the safe area.
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { [weak self] frame in
                    self?.contentFrame = frame
                }
        )
        controller.rootView = AnyView(
            ZStack(alignment: .topLeading) { placement(measured) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        )
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard contentFrame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}
