import QuartzCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Frame timing of the map, for measuring on a device without Instruments
/// (cominavi/cominavi#100). XCTest's hitch metric does not see MapLibre's
/// Metal frames, and xctrace could not connect to the test iPhone.
///
/// Off unless the app is launched with `-cominavi.map.frameLog YES`. Then
/// the map host adds `MapFrameLog.View`, an accessibility element with the
/// identifier `map-frame-log`; a UI test reads its label. The label is
/// computed when it is read, so the accessibility tree does not change
/// every frame.
///
/// Two series, from the first touch on the map:
/// - `basemap`: the time between frames that MapLibre finished drawing.
/// - `main`: the time between callbacks of a display link at the screen's
///   rate. A late callback means the main thread was busy; SpriteKit and
///   MapLibre both draw on it.
///
/// A gap over 250 ms is idle (nothing to draw), not a slow frame, and is
/// left out. A frame over 25 ms (slower than 40 fps) is a hitch; `hitch`
/// is the time beyond 16.7 ms of those frames, in ms per second of drawing.
/// `MapAutopilot` ends the count with `finish()`.
@MainActor
final class MapFrameLog {
    static let defaultsKey = "cominavi.map.frameLog"
    static let accessibilityIdentifier = "map-frame-log"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    struct Series {
        static let idleGap: CFTimeInterval = 0.25
        static let hitchThreshold: CFTimeInterval = 0.025
        static let frameBudget: CFTimeInterval = 1.0 / 60

        private(set) var intervals: [CFTimeInterval] = []
        private var last: CFTimeInterval?

        mutating func frame(at time: CFTimeInterval) {
            defer { last = time }
            guard let last else { return }
            let interval = time - last
            if interval > 0, interval <= Self.idleGap { intervals.append(interval) }
        }

        func summary(_ name: String) -> String {
            guard !intervals.isEmpty else { return "\(name) frames=0" }
            let sorted = intervals.sorted()
            func ms(_ value: CFTimeInterval) -> String { String(format: "%.1f", value * 1000) }
            func percentile(_ p: Double) -> CFTimeInterval {
                sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
            }
            let active = intervals.reduce(0, +)
            let hitches = intervals.filter { $0 > Self.hitchThreshold }
            let hitchTime = hitches.reduce(0) { $0 + ($1 - Self.frameBudget) }
            return "\(name) frames=\(intervals.count)"
                + String(format: " fps=%.1f", Double(intervals.count) / active)
                + " p50=\(ms(percentile(0.5)))ms p95=\(ms(percentile(0.95)))ms max=\(ms(sorted.last ?? 0))ms"
                + " hitches=\(hitches.count)"
                + String(format: " hitchMsPerS=%.1f", hitchTime * 1000 / active)
        }
    }

    private(set) var basemap = Series()
    private(set) var main = Series()
    private var isCounting = false
    private var isFinished = false
    private var displayLink: CADisplayLink?

    /// The summary ends with `| finished` once `finish()` ran, so a UI test
    /// waits for that instead of for a fixed time.
    var summary: String {
        guard isCounting else { return "waiting for a touch" }
        let series = basemap.summary("basemap") + " | " + main.summary("main")
        return isFinished ? series + " | finished" : series
    }

    /// Counts from the first touch on the map, so that loading at launch
    /// is not measured.
    func touchBegan() {
        guard !isCounting else { return }
        isCounting = true
        let link = CADisplayLink(target: DisplayLinkTarget(log: self), selector: #selector(DisplayLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 1, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func basemapFrameFinished() {
        guard isCounting, !isFinished else { return }
        basemap.frame(at: CACurrentMediaTime())
    }

    fileprivate func tick(_ link: CADisplayLink) {
        main.frame(at: link.timestamp)
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Stops counting for good, at the end of a scripted run.
    func finish() {
        stop()
        isFinished = true
    }

    /// The display link holds its target strongly; this breaks the cycle.
    /// A display link added to the main run loop calls it on the main thread.
    @MainActor
    private final class DisplayLinkTarget: NSObject {
        weak var log: MapFrameLog?
        init(log: MapFrameLog) { self.log = log }
        @objc func tick(_ link: CADisplayLink) {
            guard let log else { return link.invalidate() }
            log.tick(link)
        }
    }

    /// The element a UI test reads. One point, at the map's top-left
    /// corner; it takes no touches.
    final class View: UIView {
        let log: MapFrameLog

        init(log: MapFrameLog) {
            self.log = log
            super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityIdentifier = MapFrameLog.accessibilityIdentifier
            accessibilityTraits = .staticText
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var accessibilityLabel: String? {
            get { log.summary }
            set {}
        }
    }

    /// Sees every touch that reaches the map and never recognizes, so the
    /// map's own gestures are unaffected.
    final class TouchObserver: UIGestureRecognizer {
        var onTouch: (() -> Void)?

        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            onTouch?()
            state = .failed
        }
    }
}
