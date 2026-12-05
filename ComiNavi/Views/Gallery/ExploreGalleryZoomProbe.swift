#if DEBUG
import UIKit

/// What the gallery reports to the zoom probe each frame.
struct ExploreGalleryZoomProbeSnapshot {
    var phase: String
    var restColumns: Int
    var arrangements: ExploreGalleryArrangements?
    var zoomFrame: ExploreGalleryZoomFrame?
    /// The state the last zoom frame drew; nil at rest.
    var state: ExploreGalleryZoomState?
    var tracker: ExploreGalleryPinchTracker?
    /// Rest points (in `state.columns`) under each finger when the current
    /// touches were first seen.
    var fingerContent: [CGPoint]
    var events: [String]
    var workMilliseconds: Double
    var releaseVelocity: ExploreGalleryVelocity?
    var settleColumns: Int?
    /// The running settle and the time (since its start) of its last drawn
    /// frame; nil before the first settle frame is drawn.
    var settle: ExploreGallerySettle?
    var settleTime: Double?
}

@MainActor
protocol ExploreGalleryZoomProbeSource: AnyObject {
    func probeSnapshot() -> ExploreGalleryZoomProbeSnapshot
}

/// A DEBUG-only frame probe for the gallery zoom, on with
/// `-cominavi-debug-zoom-probe`. Every display frame in which a zoom or a
/// touch is active it appends one JSON line to
/// `Library/Caches/zoom-probe/probe-<time>.jsonl` in the app container:
/// the touches, the zoom state, where the anchor and the content first under
/// each finger actually are on screen (read from the cells' model and
/// presentation layers), every visible cell, and counters of cell builds,
/// reloads, reconfigures, layout invalidations, artwork requests and
/// placeholder fills. `Scripts/sim/zoom-probe-analyze.py` reads the file.
///
/// `-cominavi-debug-zoom-overlay` also draws crosses over the app: red at the
/// finger centroid, green where the anchor is drawn, blue at the touches and
/// cyan where their content is drawn.
///
/// `-cominavi-debug-zoom-probe-scroll-to <fraction>` scrolls the gallery once,
/// when it first has content, to that fraction of its scrollable range
/// (1 is the end), so a run can pinch at the end of a catalog that is too
/// long to scroll through.
@MainActor
final class ExploreGalleryZoomProbe {
    enum Counter: String, CaseIterable {
        case cellForItem
        case reconfigure
        case reloadData
        case fullInvalidation
        case layoutPrepare
        case attributesQuery
        case artworkRequest
        case placeholderShown
        case placeholderFlash
    }

    static private(set) var shared: ExploreGalleryZoomProbe?

    static func attachIfRequested(
        to collectionView: UICollectionView,
        source: ExploreGalleryZoomProbeSource
    ) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-cominavi-debug-zoom-probe") else { return }
        let probe = shared ?? ExploreGalleryZoomProbe()
        shared = probe
        probe.collectionView = collectionView
        probe.source = source
        probe.showsOverlay = arguments.contains("-cominavi-debug-zoom-overlay")
        if let index = arguments.firstIndex(of: "-cominavi-debug-zoom-probe-scroll-to"),
           arguments.indices.contains(index + 1),
           let fraction = Double(arguments[index + 1])
        {
            probe.scrollFraction = min(max(fraction, 0), 1)
        }
        probe.start()
    }

    private var counters: [Counter: Int] = [:]
    private var scrollFraction: Double?
    private weak var collectionView: UICollectionView?
    private weak var source: ExploreGalleryZoomProbeSource?
    private var link: CADisplayLink?
    private var handle: FileHandle?
    private var buffer = ""
    private var frameIndex = 0
    private var quietFrames = 0
    private var lastCounters: [Counter: Int] = [:]
    private var showsOverlay = false
    private var overlay: ExploreGalleryZoomProbeOverlay?
    private(set) var fileURL: URL?

    func count(_ counter: Counter) {
        counters[counter, default: 0] += 1
    }

    /// Main-thread milliseconds spent in `body`, summed per frame under `name`.
    func time<T>(_ name: String, _ body: () -> T) -> T {
        let start = CACurrentMediaTime()
        defer { timers[name, default: 0] += (CACurrentMediaTime() - start) * 1_000 }
        return body()
    }

    private var timers: [String: Double] = [:]

    private func start() {
        guard link == nil else { return }
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("zoom-probe", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(
            "probe-\(Int(Date().timeIntervalSince1970)).jsonl"
        )
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        fileURL = url
        try? url.path.write(
            to: directory.appendingPathComponent("latest.txt"),
            atomically: true,
            encoding: .utf8
        )
        NSLog("ComiNavi zoom probe: %@", url.path)
        let target = ExploreGalleryDisplayLinkTarget { [weak self] link in
            self?.tick(link)
        }
        let link = CADisplayLink(
            target: target,
            selector: #selector(ExploreGalleryDisplayLinkTarget.tick(_:))
        )
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        // Sample at the end of the run loop pass, after Core Animation
        // committed the frame (at order 2_000_000 at the latest), so the
        // record holds what was sent to the screen and not a layout that is
        // still pending.
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue,
            true,
            2_100_000
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let target = self.pendingTarget else { return }
                self.pendingTarget = nil
                self.sample(target: target)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private var pendingTarget: CFTimeInterval?

    private func tick(_ link: CADisplayLink) {
        pendingTarget = link.targetTimestamp
    }

    private func sample(target: CFTimeInterval) {
        guard let collectionView, let source else { return }
        scrollIfRequested(collectionView)
        let snapshot = source.probeSnapshot()
        let pinch = collectionView.gestureRecognizers?
            .first { $0 is ExploreGalleryPinchGestureRecognizer } as? ExploreGalleryPinchGestureRecognizer
        let origin = collectionView.bounds.origin
        var touches: [CGPoint] = []
        if let pinch, pinch.state == .began || pinch.state == .changed {
            // The touches that are down, by identity (see the recognizer).
            touches = pinch.locations(in: collectionView).map {
                CGPoint(x: $0.x - origin.x, y: $0.y - origin.y)
            }
        }
        let active = snapshot.phase != "rest" || !touches.isEmpty || !snapshot.events.isEmpty
            || counters != lastCounters
        if active {
            quietFrames = 0
        } else {
            quietFrames += 1
        }
        // Log a short tail after activity, then stay quiet.
        guard quietFrames < 30 else {
            if quietFrames == 30 {
                // The tail is complete: write it out for a reader that does
                // not wait for the next activity.
                flush()
            }
            overlay?.update(red: nil, green: nil, blue: [], cyan: [])
            return
        }
        lastCounters = counters
        frameIndex += 1

        var record = JSONLine()
        record.number("frame", Double(frameIndex))
        record.number("t", CACurrentMediaTime())
        record.number("target", target)
        record.number(
            "presentedOffsetY",
            Double(collectionView.layer.presentation()?.bounds.origin.y ?? origin.y)
        )
        record.string("phase", snapshot.phase)
        record.number("pinchState", Double(pinch?.state.rawValue ?? -1))
        record.number("n", Double(touches.count))
        record.points("touches", touches)
        record.number("restColumns", Double(snapshot.restColumns))
        record.number("offsetY", origin.y)
        record.number("insetTop", collectionView.adjustedContentInset.top)
        record.number("insetBottom", collectionView.adjustedContentInset.bottom)
        record.number("contentHeight", collectionView.contentSize.height)
        record.number("viewY", collectionView.convert(CGPoint.zero, to: nil).y)
        record.numbers("viewport", [Double(collectionView.bounds.width), Double(collectionView.bounds.height)])
        // The width the arrangements were built for, against the width the
        // collection view has now.
        let insets = collectionView.adjustedContentInset
        record.number("contentWidth", Double(collectionView.bounds.width - insets.left - insets.right))
        if let metrics = snapshot.arrangements?.metrics {
            record.number("layoutWidth", Double(metrics.contentWidth))
        }
        record.number("workMs", snapshot.workMilliseconds)
        if !timers.isEmpty {
            record.object("timersMs", timers.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
            timers = [:]
        }
        if !snapshot.events.isEmpty {
            record.strings("events", snapshot.events)
        }
        if let velocity = snapshot.releaseVelocity, snapshot.events.contains("release") {
            record.numbers("releaseVelocity", [
                Double(velocity.logWidth), Double(velocity.point.dx), Double(velocity.point.dy),
            ])
        }
        if let columns = snapshot.settleColumns {
            record.number("settleColumns", Double(columns))
        }
        if let time = snapshot.settleTime {
            record.number("settleTime", time)
        }
        record.object("counters", Counter.allCases.map { ($0.rawValue, Double(counters[$0, default: 0])) })

        var red: CGPoint?
        var green: CGPoint?
        var cyan: [CGPoint] = []
        if let arrangements = snapshot.arrangements, let state = snapshot.state {
            record.number("columns", Double(state.columns))
            record.number("scale", Double(state.pose.scale))
            record.number("anchorItem", Double(state.anchorItem))
            let logWidth = arrangements.effectiveLogWidth(state)
            record.number("logWidth", Double(logWidth))
            if let frame = snapshot.zoomFrame {
                record.number("scrollOffsetY", Double(frame.scrollOffsetY))
                record.array("layers", frame.layers.map {
                    "[\($0.columns),\(JSONLine.format(Double($0.weight))),\(JSONLine.format(Double($0.opacity))),\(JSONLine.format(Double($0.pose.scale)))]"
                })
            }
            if let tracker = snapshot.tracker {
                let reference = touches.count >= 2
                    ? ExploreGalleryPinchTracker.reference(of: touches)
                    : touches.first
                record.number("trackerTouches", Double(tracker.touches.count))
                record.number("rawLogWidth", Double(tracker.rawLogWidth))
                if touches.count >= 2, tracker.touches.count == 2, tracker.startDistance > 0 {
                    let distance = ExploreGalleryPinchTracker.distance(of: touches)
                    let expectedRaw = tracker.startRawLogWidth + log(distance / tracker.startDistance)
                    let expected = arrangements.rubberBanded(expectedRaw)
                    let startDrawn = arrangements.rubberBanded(tracker.startRawLogWidth)
                    record.number("distance", Double(distance))
                    record.number("startDistance", Double(tracker.startDistance))
                    // m/m0 against d/d0, and against the rubber-banded target.
                    record.number(
                        "scaleRatioError",
                        Double(exp(logWidth - startDrawn) / (distance / tracker.startDistance) - 1)
                    )
                    record.number("scaleModelError", Double(exp(logWidth - expected) - 1))
                    record.bool("rubberBand", abs(expected - expectedRaw) > 1e-6)
                }
                if let reference {
                    red = reference
                    record.point("centroid", reference)
                }
            }
            if let settle = snapshot.settle {
                let value = snapshot.settleTime.map { settle.components(at: $0).value } ?? settle.start
                func numbers(_ vector: SIMD3<Double>) -> [Double] { [vector.x, vector.y, vector.z] }
                record.numbers("settleStart", numbers(settle.start))
                record.numbers("settleVelocity", numbers(settle.velocity))
                record.numbers("settleTarget", numbers(settle.target))
                record.numbers("settleValue", numbers(value))
                record.point("settleRestOffset", settle.restOffset)
            }
            // The tracker's anchor is a rest point of the state's arrangement,
            // the settle's one of the arrangement it settles in.
            let anchor: (point: CGPoint, columns: Int)? = snapshot.tracker.map { ($0.anchor, state.columns) }
                ?? snapshot.settle.map { ($0.anchor, $0.columns) }
            if let anchor {
                let modelAnchor = arrangements.pose(of: anchor.columns, in: state).viewportPoint(anchor.point)
                record.point("anchorModel", modelAnchor)
                // The anchor through every drawn layer's anchor cell.
                var layerPoints: [(Int, CGPoint, CGPoint)] = []
                for layer in snapshot.zoomFrame?.layers ?? [] where layer.opacity > 0 {
                    let arrangement = arrangements[layer.columns]
                    let restPoint = layer.pose.restPoint(modelAnchor)
                    if let measured = Self.measure(
                        restPoint: restPoint,
                        item: state.anchorItem,
                        arrangement: arrangement,
                        in: collectionView
                    ) {
                        layerPoints.append((layer.columns, measured.model, measured.presentation))
                    }
                }
                if !layerPoints.isEmpty {
                    record.array("anchorLayers", layerPoints.map {
                        "[\($0.0),\(JSONLine.format(Double($0.1.x))),\(JSONLine.format(Double($0.1.y))),\(JSONLine.format(Double($0.2.x))),\(JSONLine.format(Double($0.2.y)))]"
                    })
                    green = layerPoints.first?.1
                }
            }
            if snapshot.tracker != nil {
                // The content first under each finger, through the most opaque layer.
                if let layer = snapshot.zoomFrame?.layers.max(by: { $0.opacity < $1.opacity }) {
                    var fingerModel: [CGPoint] = []
                    var fingerLayer: [CGPoint] = []
                    for content in snapshot.fingerContent {
                        let viewport = state.pose.viewportPoint(content)
                        fingerModel.append(viewport)
                        let arrangement = arrangements[layer.columns]
                        let restPoint = layer.pose.restPoint(viewport)
                        if let item = arrangement.nearestItem(to: restPoint),
                           let measured = Self.measure(
                               restPoint: restPoint, item: item,
                               arrangement: arrangement, in: collectionView
                           )
                        {
                            fingerLayer.append(measured.model)
                        }
                    }
                    record.points("fingerModel", fingerModel)
                    record.points("fingerLayer", fingerLayer)
                    cyan = fingerLayer
                }
            }
        }

        // Every visible cell: section, item, viewport center (model layer),
        // the center the layout asked for, presentation center, scale, alpha.
        var cells: [String] = []
        let presentedOrigin = collectionView.layer.presentation()?.bounds.origin ?? origin
        let arrangements = snapshot.arrangements
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }
            let layer = cell.layer
            let presentation = layer.presentation() ?? layer
            let center = CGPoint(x: layer.position.x - origin.x, y: layer.position.y - origin.y)
            let presented = CGPoint(
                x: presentation.position.x - presentedOrigin.x,
                y: presentation.position.y - presentedOrigin.y
            )
            var expected = center
            if let arrangements {
                let columns = ExploreGalleryLayout.columns(forSection: indexPath.section)
                let rest = arrangements[columns].center(ofItem: indexPath.item)
                if let layer = snapshot.zoomFrame?.layers.first(where: { $0.columns == columns }) {
                    expected = layer.pose.viewportPoint(rest)
                } else if snapshot.zoomFrame == nil {
                    expected = CGPoint(x: rest.x - origin.x, y: rest.y - origin.y)
                }
            }
            cells.append(
                "[\(indexPath.section),\(indexPath.item),"
                    + "\(JSONLine.format(Double(center.x))),\(JSONLine.format(Double(center.y))),"
                    + "\(JSONLine.format(Double(expected.x))),\(JSONLine.format(Double(expected.y))),"
                    + "\(JSONLine.format(Double(presented.x))),\(JSONLine.format(Double(presented.y))),"
                    + "\(JSONLine.format(Double(layer.transform.m11))),"
                    + "\(JSONLine.format(Double(presentation.opacity))),"
                    + "\((cell as? ExploreGalleryCardCell)?.card.artworkView.isShowingPlaceholder == true ? 1 : 0)]"
            )
        }
        record.array("cells", cells)

        buffer += record.finish() + "\n"
        if buffer.utf8.count > 64_000 || snapshot.events.contains("settled") {
            flush()
        }
        if showsOverlay {
            if overlay == nil, let window = collectionView.window {
                overlay = ExploreGalleryZoomProbeOverlay(window: window)
            }
            let toWindow: (CGPoint) -> CGPoint = {
                collectionView.convert(
                    CGPoint(x: $0.x + origin.x, y: $0.y + origin.y),
                    to: nil
                )
            }
            overlay?.update(
                red: red.map(toWindow),
                green: green.map(toWindow),
                blue: touches.map(toWindow),
                cyan: cyan.map(toWindow)
            )
        }
    }

    /// Scrolls once to `scrollFraction` of the scrollable range, at rest and
    /// on a whole pixel.
    private func scrollIfRequested(_ collectionView: UICollectionView) {
        guard let fraction = scrollFraction, source?.probeSnapshot().phase == "rest" else { return }
        let insets = collectionView.adjustedContentInset
        let lowest = -insets.top
        let highest = collectionView.contentSize.height + insets.bottom - collectionView.bounds.height
        guard highest > lowest + collectionView.bounds.height else { return }
        scrollFraction = nil
        let scale = max(collectionView.traitCollection.displayScale, 1)
        let y = (lowest + (highest - lowest) * fraction) * scale
        collectionView.contentOffset = CGPoint(
            x: collectionView.contentOffset.x,
            y: (fraction == 1 ? y.rounded(.down) : y.rounded()) / scale
        )
    }

    private func flush() {
        guard !buffer.isEmpty, let data = buffer.data(using: .utf8) else { return }
        handle?.write(data)
        buffer = ""
    }

    /// Where `restPoint` of the cell for `item` is drawn, in viewport
    /// coordinates, through the cell's model layer and its presentation layer.
    private static func measure(
        restPoint: CGPoint,
        item: Int,
        arrangement: ExploreGalleryArrangement,
        in collectionView: UICollectionView
    ) -> (model: CGPoint, presentation: CGPoint)? {
        let indexPath = IndexPath(
            item: item,
            section: ExploreGalleryLayout.section(forColumns: arrangement.columns)
        )
        guard let cell = collectionView.cellForItem(at: indexPath), !cell.isHidden else { return nil }
        let frame = arrangement.frame(ofItem: item)
        let local = CGPoint(x: restPoint.x - frame.minX, y: restPoint.y - frame.minY)
        let origin = collectionView.layer.bounds.origin
        let presentedOrigin = collectionView.layer.presentation()?.bounds.origin ?? origin
        func project(_ layer: CALayer, from origin: CGPoint) -> CGPoint {
            let scale = layer.transform.m11
            let anchor = layer.anchorPoint
            return CGPoint(
                x: layer.position.x + scale * (local.x - layer.bounds.width * anchor.x) - origin.x,
                y: layer.position.y + scale * (local.y - layer.bounds.height * anchor.y) - origin.y
            )
        }
        return (
            project(cell.layer, from: origin),
            project(cell.layer.presentation() ?? cell.layer, from: presentedOrigin)
        )
    }
}

/// A compact JSON object writer for one probe line.
private struct JSONLine {
    private var fields: [String] = []

    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        let rounded = (value * 1_000_000).rounded() / 1_000_000
        return rounded == rounded.rounded() && abs(rounded) < 1e15
            ? String(Int(rounded)) : String(rounded)
    }

    mutating func number(_ key: String, _ value: Double) {
        fields.append("\"\(key)\":\(Self.format(value))")
    }

    mutating func numbers(_ key: String, _ values: [Double]) {
        fields.append("\"\(key)\":[\(values.map(Self.format).joined(separator: ","))]")
    }

    mutating func bool(_ key: String, _ value: Bool) {
        fields.append("\"\(key)\":\(value)")
    }

    mutating func string(_ key: String, _ value: String) {
        fields.append("\"\(key)\":\"\(value)\"")
    }

    mutating func strings(_ key: String, _ values: [String]) {
        fields.append("\"\(key)\":[\(values.map { "\"\($0)\"" }.joined(separator: ","))]")
    }

    mutating func point(_ key: String, _ point: CGPoint) {
        fields.append("\"\(key)\":[\(Self.format(Double(point.x))),\(Self.format(Double(point.y)))]")
    }

    mutating func points(_ key: String, _ points: [CGPoint]) {
        array(key, points.map { "[\(Self.format(Double($0.x))),\(Self.format(Double($0.y)))]" })
    }

    mutating func array(_ key: String, _ items: [String]) {
        fields.append("\"\(key)\":[\(items.joined(separator: ","))]")
    }

    mutating func object(_ key: String, _ pairs: [(String, Double)]) {
        fields.append(
            "\"\(key)\":{\(pairs.map { "\"\($0.0)\":\(Self.format($0.1))" }.joined(separator: ","))}"
        )
    }

    func finish() -> String {
        "{\(fields.joined(separator: ","))}"
    }
}

/// Crosses drawn over the app for recordings; it never takes a touch.
@MainActor
private final class ExploreGalleryZoomProbeOverlay {
    private let view = UIView()
    private let layers: [CAShapeLayer]

    init(window: UIWindow) {
        view.frame = window.bounds
        view.isUserInteractionEnabled = false
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        layers = [UIColor.systemRed, .systemGreen, .systemBlue, .systemCyan].map { color in
            let layer = CAShapeLayer()
            layer.strokeColor = color.cgColor
            layer.lineWidth = 2
            layer.fillColor = nil
            return layer
        }
        layers.forEach(view.layer.addSublayer)
        window.addSubview(view)
    }

    func update(red: CGPoint?, green: CGPoint?, blue: [CGPoint], cyan: [CGPoint]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.superview?.bringSubviewToFront(view)
        layers[0].path = Self.crosses(red.map { [$0] } ?? [], size: 14)
        layers[1].path = Self.crosses(green.map { [$0] } ?? [], size: 10)
        layers[2].path = Self.crosses(blue, size: 14)
        layers[3].path = Self.crosses(cyan, size: 9)
        CATransaction.commit()
    }

    private static func crosses(_ points: [CGPoint], size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for point in points {
            path.move(to: CGPoint(x: point.x - size, y: point.y))
            path.addLine(to: CGPoint(x: point.x + size, y: point.y))
            path.move(to: CGPoint(x: point.x, y: point.y - size))
            path.addLine(to: CGPoint(x: point.x, y: point.y + size))
        }
        return path
    }
}
#endif
