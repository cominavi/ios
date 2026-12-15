import QuartzCore
import SpriteKit

/// Moves the map's camera on its own, the same way every launch, for
/// measuring frames on a device without touches (cominavi/cominavi#100).
///
/// XCUITest takes an accessibility snapshot of the app on its main thread
/// before every gesture it sends, so a change to the accessibility tree
/// changes the hitches measured under XCUITest, though no user sees them.
/// The autopilot drives the renderer's own gesture calls from a display
/// link instead: four pans, then four zoom steps (to about 25 times), each
/// followed by four pans, 36 s in all.
///
/// Off unless the app is launched with `-cominavi.map.autopilot YES`; it
/// starts 12 s after the map is made, so the street tiles have loaded.
/// `AutopilotUITests` launches it and reads `MapFrameLog`, which the
/// autopilot finishes at the end of the script. The #102
/// session wrote the first version.
@MainActor
final class MapAutopilot: NSObject {
    static let defaultsKey = "cominavi.map.autopilot"
    static let startDelay: TimeInterval = 12

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    /// A segment: how long, the pan in points per second, and the zoom
    /// factor over the whole segment (1 for a pan).
    struct Segment: Equatable {
        var seconds: Double
        var pan: CGVector = .zero
        var zoom: CGFloat = 1
    }

    static let script: [Segment] = {
        func pans(_ speed: CGFloat, seconds: Double) -> [Segment] {
            [CGVector(dx: -speed, dy: 0), CGVector(dx: speed, dy: 0),
             CGVector(dx: 0, dy: -speed), CGVector(dx: 0, dy: speed)]
                .map { Segment(seconds: seconds, pan: $0) }
        }
        var script = pans(250, seconds: 2)
        for zoom: CGFloat in [2.5, 2.5, 2, 2] {
            script.append(Segment(seconds: 1, zoom: zoom))
            script += pans(300, seconds: 1.5)
        }
        return script
    }()

    /// The segment at `elapsed` seconds from the start, and the time into
    /// it, or nil after the last one.
    static func segment(at elapsed: Double) -> (index: Int, offset: Double)? {
        var offset = elapsed
        for (index, segment) in script.enumerated() {
            if offset < segment.seconds { return (index, offset) }
            offset -= segment.seconds
        }
        return nil
    }

    private weak var renderer: UnifiedBigSightScene?
    private weak var view: SKView?
    private let onStart: () -> Void
    private let onFinish: () -> Void
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var current: Int?

    init(
        renderer: UnifiedBigSightScene,
        view: SKView,
        onStart: @escaping () -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.renderer = renderer
        self.view = view
        self.onStart = onStart
        self.onFinish = onFinish
    }

    func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startDelay) { [weak self] in
            self?.begin()
        }
    }

    private func begin() {
        onStart()
        start = CACurrentMediaTime()
        last = start
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let renderer, let view else { return link.invalidate() }
        let now = CACurrentMediaTime()
        let step = now - last
        last = now
        let position = Self.segment(at: now - start)
        if position?.index != current {
            if let current {
                if Self.script[current].zoom == 1 {
                    renderer.endPan(velocity: .zero, in: view)
                } else {
                    renderer.endGesture()
                }
            }
            current = position?.index
            guard position != nil else {
                link.invalidate()
                self.link = nil
                onFinish()
                return
            }
            renderer.beginGesture()
        }
        guard let index = position?.index else { return }
        let segment = Self.script[index]
        if segment.zoom == 1 {
            renderer.pan(by: CGPoint(x: segment.pan.dx * step, y: segment.pan.dy * step), in: view)
        } else {
            let factor = pow(segment.zoom, CGFloat(step / segment.seconds))
            renderer.zoom(by: factor, around: CGPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
        }
    }
}
