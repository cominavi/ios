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
    /// For each arrangement drawn: its rest points under each finger when
    /// the current touches were first seen, or when it joined after that.
    var fingerContent: [Int: [CGPoint]]
    var events: [String]
    var workMilliseconds: Double
    var releaseVelocity: ExploreGalleryVelocity?
    /// The arrangements built ahead at zero weight.
    var warming: Set<Int> = []
    /// The viewport the settle clamps its rest offset in.
    var viewport: ExploreGalleryViewport?
    var settleColumns: Int?
    /// The running settle and the time (since its start) of its last drawn
    /// frame; nil before the first settle frame is drawn.
    var settle: ExploreGallerySettle?
    var settleTime: Double?
    /// When the picture this frame drew was expected to reach the screen;
    /// nil when it drew nothing.
    var presented: CFTimeInterval?
    /// When the touches of the pinch picture this frame drew were made.
    var touchTime: CFTimeInterval?
    /// At a release: the newest pinch picture's touch time, and the
    /// presentation and touch time of the last one drawn in an earlier frame
    /// (nan without one).
    var releaseClock: [CFTimeInterval]?
    /// The touches before and after each change of the fingers that are
    /// down in this frame.
    var rebases: [(before: [CGPoint], after: [CGPoint])] = []
    /// At `began`: where the touches were when the pair started, which the
    /// first frame holds the content of; nil when that is where they are.
    var startTouches: [CGPoint]?
    /// Where the zoom's mask cuts the picture off (viewport y); nil when
    /// nothing is cut.
    var clipTop: CGFloat?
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
        /// A card's detail page opened from a tap.
        case cardOpened
        /// A cover a zoom loaded before its card asked for it.
        case coverPrefetch
        /// A new gallery cell; `cellForItem` counts reused ones as well.
        case cellCreated
        /// `artworkRequest` and `placeholderShown` for a cell built ahead,
        /// drawn at zero opacity: nothing on screen loads or shows gray.
        case aheadArtworkRequest
        case aheadPlaceholderShown
        /// A cell added to the collection view's visible cells, and one
        /// taken out of them (into the reuse queue).
        case cellShown
        case cellRemoved
        /// A move of the content offset that the collection view kept out
        /// during a zoom (UIKit's, after the bars changed the top inset).
        case offsetHeld
        /// A cell a hold frame (the release frame's own draw) had to build
        /// because the frame shows its card and it had none.
        case holdBuild
        /// A cell any zoom frame had to build because it shows the card and
        /// the card had none built ahead: the builds no budget limits.
        case shownBuild
        /// A card's text block drawn into a bitmap (none when a bitmap for
        /// the same text, width and appearance is kept).
        case textDrawn
        /// A card built ahead that came on screen before its text, drawn
        /// off the main thread, had arrived, and drew it on the main thread.
        case textDrawnLate
        /// An accessibility client read the gallery's value (XCUITest does
        /// for every element of a snapshot of the app).
        case accessibilityRead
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

    func count(_ counter: Counter, by amount: Int = 1) {
        counters[counter, default: 0] += amount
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
                guard let self else { return }
                self.noteMainThreadIdle()
                guard let target = self.pendingTarget else { return }
                self.pendingTarget = nil
                self.sample(target: target)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        // The main thread's own time per frame: from each wake-up of the
        // run loop to the end of its Core Animation commit (order
        // 2_000_000), and that commit on its own. Everything the app does
        // for a frame is in it: touches, display links, layout, cell builds,
        // text drawing and the commit, but not the probe's own sampling,
        // which runs after the commit.
        let wake = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.afterWaiting.rawValue,
            true,
            CFIndex.min
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.wakeTime = CACurrentMediaTime()
                self?.wakeCPUTime = Self.threadCPUTime()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        let commit = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue,
            true,
            1_999_999
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.commitStart = CACurrentMediaTime()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), commit, .commonModes)
    }

    private var wakeTime: CFTimeInterval?
    private var wakeCPUTime: Double?
    private var commitStart: CFTimeInterval?
    /// The main thread's CPU time since the last sample. Far below the
    /// wall-clock time, the thread waited for a CPU (other processes on a
    /// busy Mac) or for a lock, rather than working.
    private var cpuMilliseconds: Double = 0

    /// The calling thread's CPU time in seconds.
    private static func threadCPUTime() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }
    /// Main-thread time since the last sample: all of it, and the commits.
    private var busyMilliseconds: Double = 0
    private var commitMilliseconds: Double = 0
    /// The longest single run-loop pass since the last sample.
    private var longestPassMilliseconds: Double = 0

    /// Adds the run-loop pass that ends now to the frame's main-thread time.
    private func noteMainThreadIdle() {
        let now = CACurrentMediaTime()
        if let wakeTime {
            let pass = (now - wakeTime) * 1_000
            busyMilliseconds += pass
            longestPassMilliseconds = max(longestPassMilliseconds, pass)
        }
        if let wakeCPUTime {
            cpuMilliseconds += (Self.threadCPUTime() - wakeCPUTime) * 1_000
        }
        wakeCPUTime = nil
        if let commitStart {
            commitMilliseconds += (now - commitStart) * 1_000
        }
        wakeTime = nil
        commitStart = nil
    }

    private var pendingTarget: CFTimeInterval?
    /// The display's frame grid: the last display frame's start and length.
    private var frameGrid: (timestamp: CFTimeInterval, duration: CFTimeInterval)?
    /// The main-thread time the previous sample took, logged with the next.
    private var ownMilliseconds: Double = 0

    private func tick(_ link: CADisplayLink) {
        pendingTarget = link.targetTimestamp
        frameGrid = (link.timestamp, max(link.targetTimestamp - link.timestamp, 1.0 / 240))
    }

    /// The display frame a commit at `time` reaches: the end of the frame it
    /// falls in. The same as the link's target when the run loop pass starts
    /// on time (a device), one frame later when it starts after the target
    /// (the Simulator fires display links late).
    private func shownTime(ofCommitAt time: CFTimeInterval, target: CFTimeInterval) -> CFTimeInterval {
        guard let grid = frameGrid else { return target }
        let frames = max(floor((time - grid.timestamp) / grid.duration) + 1, 1)
        return grid.timestamp + frames * grid.duration
    }

    private func sample(target: CFTimeInterval) {
        let started = CACurrentMediaTime()
        defer { ownMilliseconds = (CACurrentMediaTime() - started) * 1_000 }
        // This display frame's main-thread time, also for a frame that is
        // not logged, so the next logged one counts only its own frame.
        let main = (
            busy: busyMilliseconds, commit: commitMilliseconds,
            longestPass: longestPassMilliseconds, cpu: cpuMilliseconds
        )
        busyMilliseconds = 0
        commitMilliseconds = 0
        longestPassMilliseconds = 0
        cpuMilliseconds = 0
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
        let scrolling = collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
        let active = snapshot.phase != "rest" || !touches.isEmpty || !snapshot.events.isEmpty
            || counters != lastCounters || scrolling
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
        // The frame the sampled picture reaches the screen in, and the
        // display link's own target for it.
        record.number("target", shownTime(ofCommitAt: started, target: target))
        record.number("linkTarget", target)
        record.number(
            "presentedOffsetY",
            Double(collectionView.layer.presentation()?.bounds.origin.y ?? origin.y)
        )
        record.string("phase", snapshot.phase)
        if snapshot.phase == "rest",
           collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
        {
            // A scroll at rest: the attendee's next action, not the zoom's.
            record.bool("scrolling", true)
        }
        record.number("pinchState", Double(pinch?.state.rawValue ?? -1))
        record.number("n", Double(touches.count))
        record.points("touches", touches)
        record.number("restColumns", Double(snapshot.restColumns))
        record.number("offsetY", origin.y)
        // The horizontal axis, which never scrolls: the offset across, the
        // side insets and the content width the scroll view scrolls over.
        record.number("offsetX", origin.x)
        record.number("insetLeft", collectionView.adjustedContentInset.left)
        record.number("insetRight", collectionView.adjustedContentInset.right)
        record.number("contentSizeWidth", collectionView.contentSize.width)
        record.bool("bouncesSideways", collectionView.alwaysBounceHorizontal)
        record.number("insetTop", collectionView.adjustedContentInset.top)
        record.number("insetBottom", collectionView.adjustedContentInset.bottom)
        if let clipTop = snapshot.clipTop {
            record.number("clipTop", Double(clipTop))
        }
        if let mask = collectionView.layer.mask {
            // The mask's frame as it reaches the screen, in viewport points:
            // only what it covers is drawn.
            let frame = (mask.presentation() ?? mask).frame
            record.numbers("mask", [
                Double(frame.minX - origin.x), Double(frame.minY - origin.y),
                Double(frame.width), Double(frame.height),
            ])
        }
        recordBars(&record, collectionView: collectionView, origin: origin)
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
        record.number("probeMs", ownMilliseconds)
        // All main-thread time since the previous sample, with the commits
        // (layout, cell layout, text drawing) on their own.
        record.number("mainMs", main.busy)
        record.number("commitMs", main.commit)
        record.number("longestPassMs", main.longestPass)
        record.number("mainCpuMs", main.cpu)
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
        if let presented = snapshot.presented {
            record.number("presented", presented)
        }
        if let touchTime = snapshot.touchTime {
            record.number("touchTime", touchTime)
        }
        if let clock = snapshot.releaseClock, snapshot.events.contains("release") {
            record.numbers("releaseClock", clock.map { $0.isNaN ? -1 : $0 })
        }
        if let start = snapshot.startTouches {
            record.points("startTouches", start)
        }
        if !snapshot.rebases.isEmpty {
            // [[before x, y, ...], [after x, y, ...]] per change.
            record.array("rebases", snapshot.rebases.map { change in
                let list: ([CGPoint]) -> String = { points in
                    "[" + points.map {
                        "\(JSONLine.format(Double($0.x))),\(JSONLine.format(Double($0.y)))"
                    }.joined(separator: ",") + "]"
                }
                return "[\(list(change.before)),\(list(change.after))]"
            })
        }
        record.object("counters", Counter.allCases.map { ($0.rawValue, Double(counters[$0, default: 0])) })

        var red: CGPoint?
        var green: CGPoint?
        var cyan: [CGPoint] = []
        if let arrangements = snapshot.arrangements, let state = snapshot.state {
            record.number("columns", Double(state.columns))
            record.number("scale", Double(state.pose.scale))
            let logWidth = arrangements.effectiveLogWidth(state)
            record.number("logWidth", Double(logWidth))
            if let frame = snapshot.zoomFrame {
                // The offset the frame sets: where a scroll would show the
                // header it draws.
                record.number("zoomOffsetY", Double(frame.scrollOffsetY))
                if let viewport = snapshot.viewport {
                    // The offset past which the bars and the header show
                    // the same (see `ExploreGalleryBarsMotion.hidden`).
                    record.number("barsHidden", Double(ExploreGalleryBarsMotion.hiddenOffset(
                        viewport: viewport, headerHeight: arrangements.metrics.headerHeight
                    )))
                }
                // The offset of the scroll that shows the picture's own
                // top, where the bars come to rest with the zoom.
                record.number("pictureOffsetY", Double(frame.pictureOffsetY))
                // columns, weight, opacity, scale, translation x and y.
                // The scale in full: far down the catalog a millionth of it
                // is most of a point.
                record.array("layers", frame.layers.map {
                    "[\($0.columns),\(JSONLine.format(Double($0.weight))),\(JSONLine.format(Double($0.opacity))),\(Double($0.pose.scale)),\(JSONLine.format(Double($0.pose.translation.x))),\(JSONLine.format(Double($0.pose.translation.y)))]"
                })
                // Where each layer draws its grid: columns, left and right
                // edges and top, in viewport points (the model's).
                record.array("grids", frame.layers.map { layer in
                    let arrangement = arrangements[layer.columns]
                    let origin = layer.pose.viewportPoint(arrangement.gridOrigin)
                    let right = origin.x + layer.pose.scale * arrangement.gridWidth
                    return "[\(layer.columns),\(JSONLine.format(Double(origin.x))),"
                        + "\(JSONLine.format(Double(right))),\(JSONLine.format(Double(origin.y)))]"
                })
            }
            if !snapshot.warming.isEmpty {
                record.numbers("warming", snapshot.warming.sorted().map(Double.init))
            }
            if let tracker = snapshot.tracker {
                let reference = touches.count >= 2
                    ? ExploreGalleryPinchTracker.reference(of: touches)
                    : touches.first
                record.number("trackerTouches", Double(tracker.touches.count))
                record.number("rawLogWidth", Double(tracker.rawLogWidth))
                if tracker.scroll != nil {
                    // One finger: how far the content it holds lags it (the
                    // rubber band past an end of the scroll range), and the
                    // scale and position across of the settle under it.
                    record.number("scrollBand", Double(tracker.scrollBand))
                    record.bool("scrollSettles", tracker.scrollSettles(at: tracker.clock))
                    if let pull = tracker.scrollPull {
                        record.numbers("scrollPull", [Double(pull.raw), Double(pull.banded), Double(pull.dimension)])
                    }
                }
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
                record.numbers("settleSprings", [
                    settle.spring.response, settle.spring.dampingRatio,
                    settle.verticalSpring.response, settle.verticalSpring.dampingRatio,
                ])
                if snapshot.events.contains("release"), let viewport = snapshot.viewport {
                    record.numbers("releaseTravel", Self.releaseTravel(
                        settle: settle, arrangements: arrangements,
                        frame: snapshot.zoomFrame, viewport: viewport
                    ))
                    // The picture the spring starts from, which the release
                    // frame may draw only one step on: columns, scale,
                    // translation x and y of each drawn layer.
                    record.array("settleStartLayers", arrangements.frame(for: settle.state(at: 0)).layers
                        .filter { $0.weight > 0 }
                        .map {
                            "[\($0.columns),\(Double($0.pose.scale)),\(JSONLine.format(Double($0.pose.translation.x))),\(JSONLine.format(Double($0.pose.translation.y)))]"
                        })
                }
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
                    if let item = arrangement.nearestItem(to: restPoint),
                       let measured = Self.measure(
                           restPoint: restPoint,
                           item: item,
                           arrangement: arrangement,
                           in: collectionView
                       )
                    {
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
                // The content first under each finger, through every drawn
                // layer: [columns, x0, y0, x1, y1] per layer, as drawn by its
                // cells' model layers. Each arrangement's content is the one
                // under the fingers when they were first seen or when it
                // joined the zoom, whichever came later.
                var fingerModel: [CGPoint] = []
                var fingerLayers: [String] = []
                let drawnLayers = (snapshot.zoomFrame?.layers ?? []).filter { $0.opacity > 0 }
                let topOpacity = drawnLayers.map(\.opacity).max()
                for layer in drawnLayers {
                    guard let content = snapshot.fingerContent[layer.columns] else { continue }
                    let arrangement = arrangements[layer.columns]
                    let model = content.map { layer.pose.viewportPoint($0) }
                    if fingerModel.isEmpty || layer.columns == state.columns {
                        fingerModel = model
                    }
                    var points: [CGPoint] = []
                    for restPoint in content {
                        if let item = arrangement.nearestItem(to: restPoint),
                           let measured = Self.measure(
                               restPoint: restPoint, item: item,
                               arrangement: arrangement, in: collectionView
                           )
                        {
                            points.append(measured.model)
                        }
                    }
                    guard points.count == content.count else { continue }
                    let coordinates = points.map {
                        "\(JSONLine.format(Double($0.x))),\(JSONLine.format(Double($0.y)))"
                    }
                    fingerLayers.append("[\(layer.columns)," + coordinates.joined(separator: ",") + "]")
                    if layer.opacity == topOpacity {
                        cyan = points
                    }
                }
                record.points("fingerModel", fingerModel)
                record.array("fingerLayers", fingerLayers)
            }
            // The card under the reference point in the heaviest layer, and
            // where each other drawn layer draws the same circle:
            // [columns, item, dx, dy, on-screen column pitch of that layer].
            var reference = red
            if reference == nil, let settle = snapshot.settle {
                let value = snapshot.settleTime.map { settle.components(at: $0).value } ?? settle.start
                reference = CGPoint(x: value.y, y: value.z)
            }
            if let frame = snapshot.zoomFrame, let reference {
                let drawn = frame.layers.filter { $0.opacity > 0 }
                if drawn.count > 1, let heaviest = drawn.max(by: { $0.weight < $1.weight }) {
                    let arrangement = arrangements[heaviest.columns]
                    if let item = arrangement.item(under: heaviest.pose.restPoint(reference)) {
                        let here = heaviest.pose.viewportPoint(arrangement.center(ofItem: item))
                        var copies: [String] = []
                        for layer in drawn where layer.columns != heaviest.columns {
                            let other = arrangements[layer.columns]
                            let there = layer.pose.viewportPoint(other.center(ofItem: item))
                            copies.append(
                                "[\(layer.columns),\(item),"
                                    + "\(JSONLine.format(Double(there.x - here.x))),"
                                    + "\(JSONLine.format(Double(there.y - here.y))),"
                                    + "\(JSONLine.format(Double(layer.pose.scale * other.columnPitch)))]"
                            )
                        }
                        record.array("crossfadeCard", copies)
                    }
                }
                // The card whose row two drawn arrangements share, as each
                // draws its artwork (from the cells' model layers): [columns,
                // partner, item, x, y, width, height, partner x, y, width,
                // height]. Logged in every frame that draws two
                // arrangements; an entry without rectangles has a card
                // without a cell, and one that ends in -1 a card above or
                // below the screen in either arrangement (the first card,
                // when the grids share their tops), which needs none.
                let shown = Set(drawn.map(\.columns))
                if shown.count > 1 {
                    var shared: [String] = []
                    let screen = CGRect(origin: .zero, size: collectionView.bounds.size)
                    for (columns, link) in state.links.sorted(by: { $0.key < $1.key })
                        where shown.contains(columns) && shown.contains(link.partner)
                    {
                        var entry = "[\(columns),\(link.partner),\(link.item)"
                        let offScreen = [columns, link.partner].contains { columns in
                            guard let layer = drawn.first(where: { $0.columns == columns }) else { return false }
                            let rect = layer.pose.viewportRect(arrangements[columns].artworkFrame(ofItem: link.item))
                            return !rect.intersects(screen)
                        }
                        if offScreen {
                            entry += ",-1"
                        } else if let own = Self.artworkRect(
                            item: link.item, arrangement: arrangements[columns], in: collectionView
                        ),
                            let partner = Self.artworkRect(
                                item: link.item, arrangement: arrangements[link.partner], in: collectionView
                            )
                        {
                            for rect in [own, partner] {
                                entry += "," + [rect.minX, rect.minY, rect.width, rect.height]
                                    .map { JSONLine.format(Double($0)) }.joined(separator: ",")
                            }
                        }
                        shared.append(entry + "]")
                    }
                    record.array("sharedCards", shared)
                }
            }
        }

        // Every cell drawn (transparent ones are built ahead): section, item,
        // viewport center (model layer), the center the layout asked for,
        // presentation center, scale, alpha, loading fill shown, text not
        // drawn yet.
        var cells: [String] = []
        let presentedOrigin = collectionView.layer.presentation()?.bounds.origin ?? origin
        let arrangements = snapshot.arrangements
        for cell in collectionView.visibleCells where !cell.isHidden && cell.alpha > 0 {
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
                    + "\((cell as? ExploreGalleryCardCell)?.card.artwork.isShowingPlaceholder == true ? 1 : 0),"
                    + "\((cell as? ExploreGalleryCardCell)?.card.isWaitingForText == true ? 1 : 0)]"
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

    /// The bars against the picture: where the navigation bar (with the
    /// search field) ends on screen, the top of the topmost drawn content
    /// (visible cells and the header), and the state of the scroll edge
    /// effect views UIKit draws under the bars. All in viewport points.
    ///
    /// - `barBottom`: the navigation bar's bottom edge.
    /// - `contentTop`: the topmost drawn edge of a visible cell (opacity over
    ///   0.01) or of the header.
    /// - `edge`: per scroll edge effect view UIKit put over the collection
    ///   view: [opacity, hidden, minY, maxY]; their class names in
    ///   `edgeKinds` (logged once).
    private func recordBars(_ record: inout JSONLine, collectionView: UICollectionView, origin: CGPoint) {
        if let bar = Self.navigationBar(of: collectionView) {
            let frame = bar.convert(bar.bounds, to: collectionView)
            record.number("barBottom", Double(frame.maxY - origin.y))
        }
        if let searchBar = Self.searchBar(of: collectionView) {
            let frame = searchBar.convert(searchBar.bounds, to: collectionView)
            record.numbers("searchBar", [Double(frame.minY - origin.y), Double(frame.height), Double(searchBar.alpha)])
        }
        var top = CGFloat.infinity
        for cell in collectionView.visibleCells where !cell.isHidden && cell.alpha > 0.01 {
            top = min(top, cell.frame.minY - origin.y)
        }
        for view in collectionView.visibleSupplementaryViews(ofKind: ExploreGalleryLayout.headerKind)
            where !view.isHidden && view.alpha > 0.01
        {
            top = min(top, view.frame.minY - origin.y)
        }
        if top.isFinite {
            record.number("contentTop", Double(top))
        }
        if edgeViews.isEmpty || edgeViews.contains(where: { $0.value == nil }) {
            edgeViews = Self.edgeEffectViews(near: collectionView).map { WeakView(value: $0) }
        }
        let views = edgeViews.compactMap(\.value)
        if !views.isEmpty {
            record.array("edge", views.map { view in
                let frame = view.convert(view.bounds, to: collectionView)
                let opacity = Double(view.layer.presentation()?.opacity ?? view.layer.opacity) * Double(view.alpha)
                let hidden = view.isHidden || Self.hiddenAncestor(view)
                return "[\(JSONLine.format(opacity)),\(hidden ? 1 : 0),"
                    + "\(JSONLine.format(Double(frame.minY - origin.y))),\(JSONLine.format(Double(frame.maxY - origin.y)))]"
            })
            if !loggedEdgeKinds {
                loggedEdgeKinds = true
                record.strings("edgeKinds", views.map { String(describing: type(of: $0)) })
            }
        }
    }

    private struct WeakView {
        weak var value: UIView?
    }

    private var edgeViews: [WeakView] = []
    private var loggedEdgeKinds = false

    private static func navigationBar(of view: UIView) -> UINavigationBar? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController, let bar = controller.navigationController?.navigationBar {
                return bar
            }
            responder = next
        }
        return nil
    }

    private static func searchBar(of view: UIView) -> UISearchBar? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let bar = (next as? UIViewController)?.navigationItem.searchController?.searchBar {
                return bar
            }
            responder = next
        }
        return nil
    }

    private static func hiddenAncestor(_ view: UIView) -> Bool {
        var current = view.superview
        while let view = current {
            if view.isHidden || view.alpha < 0.01 { return true }
            current = view.superview
        }
        return false
    }

    /// The views UIKit draws a scroll edge effect with: any view in the
    /// window named for a scroll pocket or an edge effect.
    private static func edgeEffectViews(near collectionView: UIView) -> [UIView] {
        guard let window = collectionView.window else { return [] }
        var found: [UIView] = []
        var queue: [UIView] = [window]
        while !queue.isEmpty, found.count < 8 {
            let view = queue.removeFirst()
            let name = String(describing: type(of: view))
            if name.contains("Pocket") || name.contains("EdgeEffect") {
                found.append(view)
                continue
            }
            queue.append(contentsOf: view.subviews)
        }
        return found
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
        // The jump stands for a scroll the user made, so it ends like one.
        collectionView.delegate?.scrollViewDidEndDecelerating?(collectionView)
    }

    private func flush() {
        guard !buffer.isEmpty, let data = buffer.data(using: .utf8) else { return }
        handle?.write(data)
        buffer = ""
    }

    /// How far the content under the release point travels in the settle,
    /// against how far a scroll view would carry it: the arrangement it
    /// settles in, placed where the release found it, brought into its
    /// scroll range after the glide (if any) projected the offset on:
    /// [settle x, settle y, needed x, needed y, glide y, needed y of the
    /// heaviest arrangement on screen].
    private static func releaseTravel(
        settle: ExploreGallerySettle,
        arrangements: ExploreGalleryArrangements,
        frame: ExploreGalleryZoomFrame?,
        viewport: ExploreGalleryViewport
    ) -> [Double] {
        let reference = CGPoint(x: settle.start.y, y: settle.start.z)
        let glide = settle.anchor.y - reference.y - settle.releaseOffsetY
        let start = settle.state(at: 0)
        func needed(_ columns: Int) -> CGPoint {
            let anchor = arrangements.pose(of: columns, in: start).restPoint(reference)
            let rest = viewport.restOffset(
                y: anchor.y - reference.y - glide,
                contentHeight: arrangements[columns].contentHeight,
                displayScale: arrangements.metrics.displayScale
            )
            return CGPoint(x: anchor.x - rest.x - reference.x, y: anchor.y - rest.y - reference.y)
        }
        let target = needed(settle.columns)
        let heaviest = frame?.layers.max { $0.weight < $1.weight }?.columns ?? settle.columns
        return [
            settle.target.y - settle.start.y, settle.target.z - settle.start.z,
            Double(target.x), Double(target.y), Double(glide), Double(needed(heaviest).y),
        ]
    }

    /// Where the cell for `item` draws its artwork, in viewport coordinates,
    /// through the cell's model layer.
    private static func artworkRect(
        item: Int,
        arrangement: ExploreGalleryArrangement,
        in collectionView: UICollectionView
    ) -> CGRect? {
        let indexPath = IndexPath(
            item: item,
            section: ExploreGalleryLayout.section(forColumns: arrangement.columns)
        )
        guard let cell = collectionView.cellForItem(at: indexPath), !cell.isHidden, cell.alpha > 0 else { return nil }
        let layer = cell.layer
        let scale = layer.transform.m11
        let origin = collectionView.layer.bounds.origin
        let minX = layer.position.x - scale * layer.bounds.width * layer.anchorPoint.x - origin.x
        let minY = layer.position.y - scale * layer.bounds.height * layer.anchorPoint.y - origin.y
        return CGRect(x: minX, y: minY, width: scale * layer.bounds.width, height: scale * arrangement.artworkHeight)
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
        guard let cell = collectionView.cellForItem(at: indexPath), !cell.isHidden, cell.alpha > 0 else { return nil }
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
