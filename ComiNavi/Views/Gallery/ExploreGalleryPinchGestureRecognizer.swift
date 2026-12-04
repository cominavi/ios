import UIKit

/// A pinch recognizer that knows which touches are down.
///
/// UIKit's `location(ofTouch:)` goes by index: a finger that is lifting
/// still counts in the event that ends it, and when one finger lifts as
/// another lands in the same event the new finger takes the old one's
/// index. Read that way, the grid would jump to the lifting finger's last
/// point or to the new finger. This recognizer keeps the touches that are
/// down in the order they landed, drops a touch the moment it ends, and
/// tells its owner at once, so the zoom re-anchors on the touches that
/// remain in the same event.
@MainActor
final class ExploreGalleryPinchGestureRecognizer: UIPinchGestureRecognizer {
    private var activeTouches: [UITouch] = []
    /// Called after a touch lands or lifts while the pinch is under way.
    var onTouchesChanged: (() -> Void)?

    /// The touches the zoom follows: the first two that are still down.
    var trackedTouches: [UITouch] {
        Array(activeTouches.prefix(2))
    }

    func locations(in view: UIView) -> [CGPoint] {
        trackedTouches.map { $0.location(in: view) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.append(contentsOf: touches.sorted { $0.timestamp < $1.timestamp })
        super.touchesBegan(touches, with: event)
        notify()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.removeAll { touches.contains($0) }
        super.touchesEnded(touches, with: event)
        notify()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.removeAll { touches.contains($0) }
        super.touchesCancelled(touches, with: event)
        notify()
    }

    override func reset() {
        super.reset()
        activeTouches = []
    }

    private func notify() {
        guard state == .began || state == .changed, !activeTouches.isEmpty else { return }
        onTouchesChanged?()
    }
}
