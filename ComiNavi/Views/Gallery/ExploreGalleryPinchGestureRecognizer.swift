import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The gallery's zoom gesture.
///
/// At rest it begins as a pinch: once two fingers change their distance by
/// `pinchHysteresis`. It keeps where the two fingers were in the view when
/// they started to pinch (`pairStart`), so the zoom can put that content
/// under the fingers from its first frame, the spread before it began
/// included. While the zoom still moves after a release
/// (`beginsAtTouchDown` returns true) it begins as soon as a finger lands,
/// the way a scroll view stops under a finger while it decelerates: that
/// finger holds the grid, drags it up or down (never across), or pinches it
/// with a second finger, and its touch never reaches a card as a tap.
///
/// It follows the touches that are down by identity. UIKit's
/// `location(ofTouch:)` goes by index: a finger that is lifting still counts
/// in the event that ends it, and when one finger lifts as another lands in
/// the same event the new finger takes the old one's index. Read that way,
/// the grid would jump to the lifting finger's last point or to the new
/// finger. This recognizer keeps the touches that are down in the order they
/// landed, takes a lifting touch's last position, drops the touch, and tells
/// its owner at once, so the zoom re-anchors on the touches that remain in
/// the same event.
///
/// It also measures each touch sequence (`sequenceTravel`,
/// `sequenceTouchCount`), so a drag across the grid, which the scroll view
/// does not take (it scrolls up and down only), or two fingers, never open
/// the card under them as a tap would.
@MainActor
final class ExploreGalleryPinchGestureRecognizer: UIGestureRecognizer {
    /// How far the distance between two fingers changes before they pinch.
    static let pinchHysteresis: CGFloat = 8

    private var activeTouches: [UITouch] = []
    private var pairStartDistance: CGFloat?

    /// Where the two tracked fingers were in the view (its bounds
    /// coordinates: the content under them) when they started to pinch, and
    /// the time. Nil until two fingers are down, and for a gesture that
    /// began at touch down.
    private(set) var pairStart: (locations: [CGPoint], time: TimeInterval)?

    /// Called while the gesture is under way when touches moved outside a
    /// `touchesMoved` (a lifting touch's last position) and after a touch
    /// lands or lifts.
    var onTouchesChanged: (() -> Void)?
    /// Asked when a finger lands while the gesture has not begun: true
    /// begins it at once.
    var beginsAtTouchDown: (() -> Bool)?
    /// Called when the first finger of a touch sequence lands.
    var onSequenceBegan: (() -> Void)?

    /// The time of the last touch event, in `CACurrentMediaTime()` seconds.
    private(set) var eventTime: TimeInterval = 0

    /// How far, in points, a touch of the current (or last) touch sequence
    /// has moved from where it landed, at most. Kept after the sequence
    /// ends, until the next one begins, so the collection view can still
    /// read it when it selects a card on the last lift.
    private(set) var sequenceTravel: CGFloat = 0
    /// The most touches down at once in the current (or last) sequence.
    private(set) var sequenceTouchCount = 0
    /// Where each touch of the sequence landed, in window coordinates (a
    /// scroll under it does not count as travel).
    private var landings: [ObjectIdentifier: CGPoint] = [:]

    /// The touches the zoom follows: the first two that are still down.
    var trackedTouches: [UITouch] {
        Array(activeTouches.prefix(2))
    }

    func locations(in view: UIView) -> [CGPoint] {
        trackedTouches.map { $0.location(in: view) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        eventTime = event.timestamp
        let sequenceBegins = activeTouches.isEmpty
        if sequenceBegins {
            sequenceTravel = 0
            sequenceTouchCount = 0
            landings = [:]
        }
        activeTouches.append(contentsOf: touches.sorted { $0.timestamp < $1.timestamp })
        for touch in touches {
            landings[ObjectIdentifier(touch)] = touch.location(in: nil)
        }
        sequenceTouchCount = max(sequenceTouchCount, activeTouches.count)
        if sequenceBegins {
            onSequenceBegan?()
        }
        switch state {
        case .possible:
            if beginsAtTouchDown?() == true {
                pairStart = nil
                state = .began
            } else if activeTouches.count >= 2, pairStartDistance == nil {
                startPair()
            }
        case .began, .changed:
            onTouchesChanged?()
        default:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        eventTime = event.timestamp
        noteTravel(of: touches)
        switch state {
        case .possible:
            guard activeTouches.count >= 2 else { return }
            guard let start = pairStartDistance else {
                startPair()
                return
            }
            if abs(pairDistance - start) > Self.pinchHysteresis {
                state = .began
            }
        case .began, .changed:
            state = .changed
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        eventTime = event.timestamp
        noteTravel(of: touches)
        lift(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        eventTime = event.timestamp
        lift(touches)
    }

    override func reset() {
        super.reset()
        activeTouches = []
        pairStartDistance = nil
        pairStart = nil
    }

    private func noteTravel(of touches: Set<UITouch>) {
        for touch in touches {
            guard let landing = landings[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: nil)
            sequenceTravel = max(sequenceTravel, hypot(point.x - landing.x, point.y - landing.y))
        }
    }

    private func startPair() {
        pairStartDistance = pairDistance
        pairStart = (view.map { locations(in: $0) } ?? [], eventTime)
    }

    private func lift(_ touches: Set<UITouch>) {
        let isActive = state == .began || state == .changed
        if isActive, !activeTouches.allSatisfy({ touches.contains($0) }) {
            // Where the lifting fingers left the screen counts first. When
            // the last fingers lift, it does not: the settle goes on from
            // the picture on screen, so the release frame is one spring
            // step from it.
            onTouchesChanged?()
        }
        activeTouches.removeAll { touches.contains($0) }
        if isActive {
            if activeTouches.isEmpty {
                state = .ended
            } else {
                onTouchesChanged?()
            }
            return
        }
        if activeTouches.count < 2 {
            pairStartDistance = nil
            pairStart = nil
        }
        if activeTouches.isEmpty, state == .possible {
            state = .failed
        }
    }

    private var pairDistance: CGFloat {
        let points = trackedTouches.map { $0.location(in: view) }
        guard points.count >= 2 else { return 0 }
        return hypot(points[1].x - points[0].x, points[1].y - points[0].y)
    }
}
