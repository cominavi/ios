import UIKit
import XCTest
@testable import ComiNavi

/// The Explore gallery zoom as pure arithmetic: the rest arrangements, the
/// similarity poses a pinch draws, the crossfade between arrangements, the
/// rubber band, the release spring and the touch-count changes.
final class ExploreGalleryZoomGeometryTests: XCTestCase {
    // MARK: Fixtures

    private func metrics(
        width: CGFloat = 402,
        items: Int = 500,
        displayScale: CGFloat = 3,
        headerHeight: CGFloat = 120
    ) -> ExploreGalleryGridMetrics {
        ExploreGalleryGridMetrics(
            contentWidth: width,
            horizontalInset: 16,
            interitemSpacing: 12,
            lineSpacing: 20,
            headerHeight: headerHeight,
            artworkAspectRatio: 0.8,
            displayScale: displayScale,
            text: ExploreGalleryCardTextMetrics(
                penNameHeight: 15.666_666_666_666_666,
                titleHeight: 18,
                locationHeight: 16.333_333_333_333_332
            ),
            itemCount: items
        )
    }

    private lazy var arrangements = ExploreGalleryArrangements(metrics: metrics())

    private let viewport = ExploreGalleryViewport(
        size: CGSize(width: 402, height: 874),
        topInset: 170,
        leftInset: 0,
        bottomInset: 83
    )

    private func restState(columns: Int, offsetY: CGFloat, under point: CGPoint) -> ExploreGalleryZoomState {
        let pose = ExploreGalleryPose.rest(boundsOrigin: CGPoint(x: 0, y: offsetY))
        return ExploreGalleryZoomState(
            columns: columns,
            pose: pose,
            anchorItem: arrangements[columns].nearestItem(to: pose.restPoint(point)) ?? 0
        )
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func assertEqual(
        _ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 1e-9,
        _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, message(), file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, message(), file: file, line: line)
    }

    /// Where `state` draws every item of every arrangement it shows: the
    /// picture, as viewport rectangles keyed by (columns, item).
    private func picture(
        _ state: ExploreGalleryZoomState,
        items: Range<Int> = 0..<40
    ) -> [Int: [CGRect]] {
        let frame = arrangements.frame(for: state, viewportSize: viewport.size)
        var result: [Int: [CGRect]] = [:]
        for layer in frame.layers {
            result[layer.columns] = items.map {
                layer.pose.viewportRect(arrangements[layer.columns].frame(ofItem: $0))
            }
        }
        return result
    }

    private func assertSamePicture(
        _ a: ExploreGalleryZoomState, _ b: ExploreGalleryZoomState, accuracy: CGFloat = 1e-9,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(
            arrangements.effectiveLogWidth(a), arrangements.effectiveLogWidth(b),
            accuracy: 1e-10, file: file, line: line
        )
        let first = picture(a)
        let second = picture(b)
        XCTAssertEqual(Set(first.keys), Set(second.keys), file: file, line: line)
        for (columns, rects) in first {
            for (index, rect) in rects.enumerated() {
                let other = second[columns]?[index] ?? .null
                XCTAssertEqual(rect.minX, other.minX, accuracy: accuracy, file: file, line: line)
                XCTAssertEqual(rect.minY, other.minY, accuracy: accuracy, file: file, line: line)
                XCTAssertEqual(rect.width, other.width, accuracy: accuracy, file: file, line: line)
            }
        }
    }

    // MARK: Rest arrangements

    func testRestArrangementsAreOnThePixelGridAndFitTheWidth() {
        for columns in arrangements.columnRange {
            let arrangement = arrangements[columns]
            let width = arrangement.itemSize.width
            XCTAssertEqual((width * 3).rounded(), width * 3, accuracy: 1e-9, "columns \(columns)")
            XCTAssertLessThanOrEqual(CGFloat(columns) * width + CGFloat(columns - 1) * 12, 402 - 32)
            for item in 0..<30 {
                let frame = arrangement.frame(ofItem: item)
                for value in [frame.minX, frame.minY, frame.width, frame.height] {
                    XCTAssertEqual((value * 3).rounded(), value * 3, accuracy: 1e-9, "item \(item)")
                }
            }
        }
        // Fewer columns means wider items.
        let widths = arrangements.columnRange.map { arrangements[$0].itemSize.width }
        XCTAssertEqual(widths, widths.sorted(by: >))
    }

    func testRestPoseIsTheRestLayoutBitForBit() {
        for offset in [CGPoint(x: 0, y: -170), CGPoint(x: 0, y: 1_234.333_333_333_333_3), CGPoint(x: -20, y: 77.666_666_666_666_67)] {
            let pose = ExploreGalleryPose.rest(boundsOrigin: offset)
            for columns in arrangements.columnRange {
                for item in 0..<60 {
                    let center = arrangements[columns].center(ofItem: item)
                    XCTAssertEqual(pose.contentPoint(center, boundsOrigin: offset), center)
                }
            }
        }
    }

    func testVisibleItemsAreTheItemsUnderTheViewportThroughThePose() {
        let viewportRect = CGRect(origin: .zero, size: viewport.size)
        let poses = [
            ExploreGalleryPose(scale: 1, translation: CGPoint(x: 0, y: -300)),
            ExploreGalleryPose(scale: 0.55, translation: CGPoint(x: 60, y: -1_200)),
            ExploreGalleryPose(scale: 1.8, translation: CGPoint(x: -150, y: -2_000)),
            ExploreGalleryPose(scale: 1.3, translation: CGPoint(x: 31.5, y: 400)),
        ]
        for columns in arrangements.columnRange {
            let arrangement = arrangements[columns]
            for pose in poses {
                let expected = (0..<arrangement.itemCount).filter {
                    pose.viewportRect(arrangement.frame(ofItem: $0)).intersects(viewportRect)
                }
                XCTAssertEqual(
                    arrangement.items(in: pose.restRect(viewportRect)), expected,
                    "columns \(columns), pose \(pose)"
                )
            }
        }
    }

    // MARK: Following the fingers

    func testPinchHoldsTheContentUnderTheCentroidAndScalesWithTheFingers() {
        let first = [CGPoint(x: 140, y: 420), CGPoint(x: 260, y: 560)]
        let center = ExploreGalleryPinchTracker.reference(of: first)
        let state = restState(columns: 2, offsetY: 300, under: center)
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        XCTAssertEqual(tracker.state, state, "Touching down moves nothing")
        let content = first.map { state.pose.restPoint($0) }
        let startLogWidth = arrangements.effectiveLogWidth(state)
        let d0 = ExploreGalleryPinchTracker.distance(of: first)

        // A pinch that also pans and twists, inside the levels.
        var touches = first
        for step in 1...30 {
            let t = CGFloat(step) / 30
            let spread = 1 - 0.35 * t
            let pan = CGPoint(x: 25 * t, y: -60 * t)
            let twist = 0.2 * t
            let mid = CGPoint(x: center.x + pan.x, y: center.y + pan.y)
            let half = CGPoint(
                x: (first[1].x - first[0].x) / 2 * spread, y: (first[1].y - first[0].y) / 2 * spread
            )
            let rotated = CGPoint(
                x: half.x * cos(twist) - half.y * sin(twist), y: half.x * sin(twist) + half.y * cos(twist)
            )
            touches = [
                CGPoint(x: mid.x - rotated.x, y: mid.y - rotated.y),
                CGPoint(x: mid.x + rotated.x, y: mid.y + rotated.y),
            ]
            let drawn = tracker.update(touches: touches, time: Double(step) / 60, arrangements: arrangements)
            let reference = ExploreGalleryPinchTracker.reference(of: touches)
            // P(a) = c.
            assertEqual(drawn.pose.viewportPoint(tracker.anchor), reference, "step \(step)")
            // m / m0 = d / d0.
            let ratio = exp(arrangements.effectiveLogWidth(drawn) - startLogWidth)
            XCTAssertEqual(ratio, ExploreGalleryPinchTracker.distance(of: touches) / d0, accuracy: 1e-12)
            // Distances between content points scale by d / d0.
            let drawnContent = content.map { drawn.pose.viewportPoint($0) }
            XCTAssertEqual(
                distance(drawnContent[0], drawnContent[1]),
                distance(touches[0], touches[1]),
                accuracy: 1e-9
            )
        }
    }

    func testARadialPinchKeepsEachFingerOnItsContent() {
        let first = [CGPoint(x: 120, y: 500), CGPoint(x: 282, y: 500)]
        let state = restState(columns: 3, offsetY: -170, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let content = first.map { state.pose.restPoint($0) }
        for spread in stride(from: CGFloat(1), through: 1.6, by: 0.05) {
            let touches = [
                CGPoint(x: 201 - 81 * spread, y: 500 + 10 * spread),
                CGPoint(x: 201 + 81 * spread, y: 500 + 10 * spread),
            ]
            let drawn = tracker.update(touches: touches, time: Double(spread), arrangements: arrangements)
            for (point, touch) in zip(content, touches) {
                assertEqual(drawn.pose.viewportPoint(point), touch, accuracy: 1e-9)
            }
        }
    }

    func testEveryArrangementDrawsTheAnchorArtworkInTheSamePlace() {
        let state = ExploreGalleryZoomState(
            columns: 2,
            pose: ExploreGalleryPose(scale: 0.83, translation: CGPoint(x: 31, y: -410)),
            anchorItem: 17
        )
        let base = state.pose.viewportRect(arrangements[2].artworkFrame(ofItem: 17))
        for columns in arrangements.columnRange {
            let pose = arrangements.pose(of: columns, in: state)
            let rect = pose.viewportRect(arrangements[columns].artworkFrame(ofItem: 17))
            XCTAssertEqual(rect.midX, base.midX, accuracy: 1e-9, "columns \(columns)")
            XCTAssertEqual(rect.midY, base.midY, accuracy: 1e-9, "columns \(columns)")
            XCTAssertEqual(rect.width, base.width, accuracy: 1e-9, "columns \(columns)")
            // Heights are rounded to pixels per arrangement.
            XCTAssertEqual(rect.height, base.height, accuracy: 1, "columns \(columns)")
            // Rebasing is the same frame.
            assertSamePicture(arrangements.rebased(state, to: columns), state, accuracy: 1e-7)
        }
    }

    // MARK: Crossfade

    func testCrossfadeWeightsSumToOneAndMoveTowardMoreColumnsAsItemsShrink() {
        let range = arrangements.logWidthRange
        var previousMean = CGFloat.infinity
        var x = range.lowerBound - 0.4
        while x <= range.upperBound + 0.4 {
            let weights = arrangements.weights(forLogWidth: x)
            XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-12, "x \(x)")
            XCTAssertTrue(weights.allSatisfy { $0 >= 0 && $0 <= 1 })
            let nonZero = weights.indices.filter { weights[$0] > 0 }
            XCTAssertLessThanOrEqual(nonZero.count, 2)
            if nonZero.count == 2 {
                XCTAssertEqual(nonZero[1] - nonZero[0], 1, "only adjacent arrangements crossfade")
            }
            // Mean column count, as the width grows, never goes up.
            let mean = zip(arrangements.columnRange, weights).map { CGFloat($0) * $1 }.reduce(0, +)
            XCTAssertLessThanOrEqual(mean, previousMean + 1e-12, "x \(x)")
            previousMean = mean
            // The top layer is opaque whenever two are drawn.
            XCTAssertEqual(weights.map(ExploreGalleryArrangements.opacity(forWeight:)).max(), 1)
            x += 0.0005
        }
        for columns in arrangements.columnRange {
            let weights = arrangements.weights(forLogWidth: arrangements.logWidth(columns: columns))
            XCTAssertEqual(weights[columns - 1], 1, "columns \(columns) at its own width")
        }
    }

    func testARestStateDrawsOnlyItsOwnArrangement() {
        for columns in arrangements.columnRange {
            let state = ExploreGalleryZoomState(
                columns: columns, pose: .rest(boundsOrigin: CGPoint(x: 0, y: 500)), anchorItem: 3
            )
            let frame = arrangements.frame(for: state, viewportSize: viewport.size)
            XCTAssertEqual(frame.layers.map(\.columns), [columns])
            XCTAssertEqual(frame.layers.first?.opacity, 1)
            XCTAssertEqual(frame.layers.first?.pose, state.pose)
            XCTAssertEqual(frame.scrollOffsetY, 500, accuracy: 1e-9)
            XCTAssertEqual(frame.contentHeight, arrangements[columns].contentHeight)
        }
    }

    // MARK: Rubber band

    func testTheRubberBandIsContinuousMonotonicBoundedAndInvertible() {
        let range = arrangements.logWidthRange
        let limit = ExploreGalleryArrangements.rubberBandLimit
        var previous = -CGFloat.infinity
        var x = range.lowerBound - 3
        while x <= range.upperBound + 3 {
            let banded = arrangements.rubberBanded(x)
            XCTAssertGreaterThan(banded, previous)
            XCTAssertGreaterThan(banded, range.lowerBound - limit)
            XCTAssertLessThan(banded, range.upperBound + limit)
            XCTAssertEqual(arrangements.unrubberBanded(banded), x, accuracy: 1e-9)
            if range.contains(x) {
                XCTAssertEqual(banded, x)
            }
            previous = banded
            x += 0.001
        }
        // The slope at the edge matches the inside (no kink in speed).
        let edge = range.upperBound
        let slope = (arrangements.rubberBanded(edge + 1e-6) - arrangements.rubberBanded(edge)) / 1e-6
        XCTAssertEqual(slope, ExploreGalleryArrangements.rubberBandStiffness, accuracy: 1e-4)
    }

    func testPinchingPastOneColumnResistsAndKeepsTheCentroid() {
        let first = [CGPoint(x: 150, y: 450), CGPoint(x: 250, y: 550)]
        let state = restState(columns: 1, offsetY: 0, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let touches = [CGPoint(x: 20, y: 320), CGPoint(x: 380, y: 680)]
        let drawn = tracker.update(touches: touches, time: 0.1, arrangements: arrangements)
        let logWidth = arrangements.effectiveLogWidth(drawn)
        XCTAssertGreaterThan(logWidth, arrangements.logWidthRange.upperBound)
        XCTAssertLessThan(logWidth, arrangements.logWidthRange.upperBound + ExploreGalleryArrangements.rubberBandLimit)
        assertEqual(drawn.pose.viewportPoint(tracker.anchor), ExploreGalleryPinchTracker.reference(of: touches))
    }

    // MARK: Release

    private func releasedTracker() -> ExploreGalleryPinchTracker {
        let first = [CGPoint(x: 130, y: 430), CGPoint(x: 270, y: 590)]
        let state = restState(columns: 2, offsetY: 900, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        for step in 1...20 {
            let t = CGFloat(step)
            tracker.update(
                touches: [
                    CGPoint(x: 130 + 3 * t, y: 430 + 2 * t + 1.5 * t),
                    CGPoint(x: 270 - 3 * t, y: 590 - 2 * t + 1.5 * t),
                ],
                time: Double(step) / 120,
                arrangements: arrangements
            )
        }
        return tracker
    }

    func testTheSpringStartsAtTheReleaseStateWithTheReleaseVelocity() {
        let tracker = releasedTracker()
        let velocity = tracker.releaseVelocity(at: 20.0 / 120)
        XCTAssertLessThan(velocity.logWidth, 0, "the fingers were closing")
        XCTAssertGreaterThan(velocity.point.dy, 0, "and moving down")
        for spring in [ExploreGallerySpring.standard, .reducedMotion] {
            let settle = ExploreGallerySettle(
                releasing: tracker.state,
                referencePoint: tracker.referencePoint,
                velocity: velocity,
                arrangements: arrangements,
                viewport: viewport,
                spring: spring
            )
            assertSamePicture(settle.state(at: 0), tracker.state, accuracy: 1e-7)
            let start = settle.components(at: 0)
            XCTAssertEqual(start.value, settle.start)
            if spring == .standard {
                XCTAssertEqual(start.velocity.x, Double(velocity.logWidth), accuracy: 1e-12)
                XCTAssertEqual(start.velocity.y, Double(velocity.point.dx), accuracy: 1e-9)
                XCTAssertEqual(start.velocity.z, Double(velocity.point.dy), accuracy: 1e-9)
            }
            // The first frame moves by velocity * dt, plus the spring's own
            // acceleration (at most omega^2 * distance) times dt / 2.
            let dt = 1e-6
            let next = settle.components(at: dt)
            let omega = spring.angularFrequency
            for index in 0..<3 {
                let acceleration = omega * omega * abs(settle.start[index] - settle.target[index])
                    + 2 * omega * abs(start.velocity[index])
                XCTAssertEqual(
                    (next.value[index] - start.value[index]) / dt, start.velocity[index],
                    accuracy: acceleration * dt + abs(start.velocity[index]) * 1e-6 + 1e-6
                )
            }
        }
    }

    func testTheSettleEndsExactlyAtTheRestPose() {
        let tracker = releasedTracker()
        let settle = ExploreGallerySettle(
            releasing: tracker.state,
            referencePoint: tracker.referencePoint,
            velocity: tracker.releaseVelocity(at: 20.0 / 120),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
        var time = 0.0
        while !settle.isSettled(at: time) {
            time += 1.0 / 120
            XCTAssertLessThan(time, 3, "the settle never ended")
            if time >= 3 { return }
        }
        let rest = settle.state(at: time)
        XCTAssertEqual(rest, settle.restState)
        XCTAssertEqual(rest.pose, .rest(boundsOrigin: settle.restOffset))
        let frame = arrangements.frame(for: rest, viewportSize: viewport.size)
        XCTAssertEqual(frame.layers.map(\.columns), [settle.columns])
        // The last spring frame is within a quarter pixel of the rest pose.
        let last = settle.state(at: time - 1.0 / 120)
        let lastFrame = arrangements.frame(for: last, viewportSize: viewport.size)
        let restPose = frame.layers[0].pose
        if let lastPose = lastFrame.layers.first(where: { $0.columns == settle.columns })?.pose {
            for item in 0..<40 {
                let center = arrangements[settle.columns].center(ofItem: item)
                XCTAssertLessThan(
                    distance(lastPose.viewportPoint(center), restPose.viewportPoint(center)), 1.0 / 3
                )
            }
        }
        // The rest offset is valid and on the pixel grid.
        XCTAssertGreaterThanOrEqual(settle.restOffset.y, -viewport.topInset)
        XCTAssertEqual((settle.restOffset.y * 3).rounded(), settle.restOffset.y * 3)
    }

    func testReduceMotionNeverPassesTheTarget() {
        let tracker = releasedTracker()
        for speed: CGFloat in [-6_000, -1_500, -200, 0, 200, 1_500, 6_000] {
            for rate: CGFloat in [-6, -1, 0, 1, 6] {
                let settle = ExploreGallerySettle(
                    releasing: tracker.state,
                    referencePoint: tracker.referencePoint,
                    velocity: ExploreGalleryVelocity(logWidth: rate, point: CGVector(dx: speed / 3, dy: speed)),
                    arrangements: arrangements,
                    viewport: viewport,
                    spring: .reducedMotion
                )
                let initial = settle.start - settle.target
                for step in 0...240 {
                    let error = settle.components(at: Double(step) / 120).value - settle.target
                    for index in 0..<3 where initial[index] != 0 {
                        XCTAssertGreaterThanOrEqual(
                            error[index] * initial[index].sign.multiplier, -1e-9,
                            "component \(index), speed \(speed), rate \(rate), step \(step)"
                        )
                    }
                }
            }
        }
    }

    func testARetargetedSettleContinuesWithoutAJump() {
        let tracker = releasedTracker()
        let settle = ExploreGallerySettle(
            releasing: tracker.state,
            referencePoint: tracker.referencePoint,
            velocity: tracker.releaseVelocity(at: 20.0 / 120),
            arrangements: arrangements,
            viewport: ExploreGalleryViewport(size: viewport.size, topInset: 170, leftInset: 0, bottomInset: 83),
            spring: .standard
        )
        XCTAssertNil(settle.retargeted(to: viewport, at: 0.1), "same insets, same target")
        // Retarget toward an offset the clamp changes: a tall bottom inset.
        let shorter = ExploreGalleryViewport(
            size: viewport.size, topInset: 116, leftInset: 0, bottomInset: 83
        )
        let farTop = ExploreGallerySettle(
            releasing: ExploreGalleryZoomState(
                columns: 2, pose: .rest(boundsOrigin: CGPoint(x: 0, y: -400)), anchorItem: 0
            ),
            referencePoint: CGPoint(x: 100, y: 500),
            velocity: .zero,
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
        XCTAssertEqual(farTop.restOffset.y, -170)
        guard let moved = farTop.retargeted(to: shorter, at: 0.08) else {
            return XCTFail("a different top inset moves a clamped target")
        }
        XCTAssertEqual(moved.restOffset.y, -116)
        let before = farTop.components(at: 0.08)
        let after = moved.components(at: 0)
        for index in 0..<3 {
            XCTAssertEqual(after.value[index], before.value[index], accuracy: 1e-12)
            XCTAssertEqual(after.velocity[index], before.velocity[index], accuracy: 1e-9)
        }
        assertSamePicture(moved.state(at: 0), farTop.state(at: 0.08), accuracy: 1e-7)
    }

    func testTheRestOffsetStaysInsideTheScrollableRangeOnThePixelGrid() {
        let height = arrangements[2].contentHeight
        let maximum = height - viewport.size.height + viewport.bottomInset
        XCTAssertEqual(viewport.restOffset(y: -900, contentHeight: height, displayScale: 3).y, -170)
        XCTAssertEqual(viewport.restOffset(y: 1e7, contentHeight: height, displayScale: 3).y, (maximum * 3).rounded(.down) / 3)
        for y in stride(from: CGFloat(-171), through: maximum + 2, by: 0.07) {
            let offset = viewport.restOffset(y: y, contentHeight: height, displayScale: 3)
            XCTAssertGreaterThanOrEqual(offset.y, -170)
            XCTAssertLessThanOrEqual(offset.y, maximum)
            XCTAssertEqual((offset.y * 3).rounded(), offset.y * 3, accuracy: 1e-9)
        }
        // Content shorter than the viewport rests at the top.
        XCTAssertEqual(viewport.restOffset(y: 300, contentHeight: 200, displayScale: 3).y, -170)
    }

    func testTheSettleArrangementFollowsTheFlingByOneStepAtMost() {
        let two = arrangements.logWidth(columns: 2)
        XCTAssertEqual(arrangements.settleColumns(logWidth: two, velocity: 0), 2)
        XCTAssertEqual(arrangements.settleColumns(logWidth: two - 0.05, velocity: 0), 2)
        XCTAssertEqual(arrangements.settleColumns(logWidth: two, velocity: -4), 3)
        XCTAssertEqual(arrangements.settleColumns(logWidth: two, velocity: -40), 3)
        XCTAssertEqual(arrangements.settleColumns(logWidth: two, velocity: 40), 1)
        XCTAssertEqual(arrangements.settleColumns(logWidth: arrangements.logWidthRange.lowerBound - 0.2, velocity: -10), 5)
    }

    func testTheReleaseVelocityIsTheRecentSlope() {
        let first = [CGPoint(x: 150, y: 450), CGPoint(x: 250, y: 550)]
        let state = restState(columns: 3, offsetY: 400, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        // Still for a while, then a steady pan of 600 pt/s down.
        tracker.update(touches: first, time: 0.5, arrangements: arrangements)
        for step in 1...12 {
            let dy = CGFloat(step) * 5
            tracker.update(
                touches: first.map { CGPoint(x: $0.x, y: $0.y + dy) },
                time: 0.5 + Double(step) / 120,
                arrangements: arrangements
            )
        }
        let velocity = tracker.releaseVelocity(at: 0.6)
        XCTAssertEqual(velocity.point.dy, 600, accuracy: 1e-6)
        XCTAssertEqual(velocity.point.dx, 0, accuracy: 1e-9)
        XCTAssertEqual(velocity.logWidth, 0, accuracy: 1e-9)
        XCTAssertEqual(tracker.releaseVelocity(at: 5), .zero, "old samples do not fling")
    }

    // MARK: Touch-count changes

    func testLiftingOneFingerMovesNothingAndTheOtherFingerPans() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 2, offsetY: 200, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let pinched = [CGPoint(x: 120, y: 380), CGPoint(x: 290, y: 545)]
        let before = tracker.update(touches: pinched, time: 0.05, arrangements: arrangements)
        // The first finger lifts; the second has not moved.
        let after = tracker.update(touches: [pinched[1]], time: 0.06, arrangements: arrangements)
        XCTAssertEqual(after.pose.scale, before.pose.scale, accuracy: 1e-12)
        assertEqual(after.pose.translation, before.pose.translation, accuracy: 1e-9)
        // Lifting with the other finger already moved: only its motion shows.
        let content = after.pose.restPoint(pinched[1])
        let moved = CGPoint(x: pinched[1].x - 30, y: pinched[1].y + 70)
        let panned = tracker.update(touches: [moved], time: 0.08, arrangements: arrangements)
        XCTAssertEqual(panned.pose.scale, before.pose.scale, accuracy: 1e-12)
        assertEqual(panned.pose.viewportPoint(content), moved)
    }

    func testAFingerLiftedWhileTheOtherMovesHoldsTheMovingFinger() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 4, offsetY: 900, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let before = tracker.update(touches: first, time: 0.01, arrangements: arrangements)
        let content = before.pose.restPoint(first[1])
        let moved = CGPoint(x: 262, y: 530)
        let after = tracker.update(touches: [moved], time: 0.02, arrangements: arrangements)
        assertEqual(after.pose.viewportPoint(content), moved)
        XCTAssertEqual(after.pose.scale, before.pose.scale, accuracy: 1e-12)
    }

    func testAFingerLandingMovesNothingAndStartsANewPinch() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 2, offsetY: 200, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        tracker.update(touches: [first[0]], time: 0.02, arrangements: arrangements)
        let single = tracker.update(touches: [CGPoint(x: 150, y: 410)], time: 0.03, arrangements: arrangements)
        // A second finger lands while the first stays put.
        let pair = [CGPoint(x: 150, y: 410), CGPoint(x: 300, y: 600)]
        let landed = tracker.update(touches: pair, time: 0.04, arrangements: arrangements)
        XCTAssertEqual(landed.pose.scale, single.pose.scale, accuracy: 1e-12)
        assertEqual(landed.pose.translation, single.pose.translation, accuracy: 1e-9)
        // The new pair pinches about its own centroid from its own distance.
        let content = pair.map { landed.pose.restPoint($0) }
        // 1.3 times as far apart, about the same centroid, no twist.
        let spread = [CGPoint(x: 127.5, y: 381.5), CGPoint(x: 322.5, y: 628.5)]
        let pinched = tracker.update(touches: spread, time: 0.06, arrangements: arrangements)
        for (point, touch) in zip(content, spread) {
            assertEqual(pinched.pose.viewportPoint(point), touch, accuracy: 1e-9)
        }
    }

    func testAFingerSwappedForAnotherInOneEventMovesNothing() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 3, offsetY: 400, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let pinched = [CGPoint(x: 130, y: 390), CGPoint(x: 275, y: 530)]
        let before = tracker.update(touches: pinched, time: 0.02, arrangements: arrangements)
        // The second finger lifts as a third lands far away, in one event:
        // as many touches as before, but not the same ones.
        let swapped = [pinched[0], CGPoint(x: 90, y: 700)]
        let after = tracker.update(
            touches: swapped, time: 0.03, arrangements: arrangements, replacingTouches: true
        )
        XCTAssertEqual(after.pose.scale, before.pose.scale, accuracy: 1e-12)
        assertEqual(after.pose.translation, before.pose.translation, accuracy: 1e-9)
        // The new pair pinches from its own distance about its own centroid.
        let content = swapped.map { after.pose.restPoint($0) }
        // 1.2 times as far apart about the centroid (110, 545), no twist.
        let spread = [CGPoint(x: 134, y: 359), CGPoint(x: 86, y: 731)]
        let pinchedAgain = tracker.update(touches: spread, time: 0.05, arrangements: arrangements)
        for (point, touch) in zip(content, spread) {
            assertEqual(pinchedAgain.pose.viewportPoint(point), touch, accuracy: 1e-9)
        }
    }

    // MARK: Densities and card detail

    func testInitialDensityAdaptsToEffectiveContainerWidth() {
        XCTAssertEqual(ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: 390), 2)
        XCTAssertEqual(ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: 744), 4)
        XCTAssertEqual(ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: 1_366), 5)
    }

    func testAccessibilityDensityKeepsCardsReadableAcrossResizing() {
        for width: CGFloat in [320, 466, 678, 800] {
            XCTAssertEqual(
                ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: width, isAccessibilityCategory: true), 1
            )
        }
        XCTAssertEqual(
            ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: 1_100, isAccessibilityCategory: true), 2
        )
    }

    func testAsymmetricInsetsDetermineUsableGalleryWidth() {
        let width = ExploreGalleryZoomGeometry.availableWidth(744, left: 12, right: 88)
        XCTAssertEqual(width, 644)
        XCTAssertEqual(ExploreGalleryZoomGeometry.preferredInitialColumnCount(for: width), 2)
        XCTAssertEqual(ExploreGalleryZoomGeometry.availableWidth(50, left: 12, right: 88), 1)
    }

    func testCompactGalleryUsesShorterArtworkFrame() {
        XCTAssertEqual(ExploreLayoutMetrics.galleryArtworkAspectRatio(for: .compact), 0.8, accuracy: 0.000_1)
        XCTAssertEqual(
            ExploreLayoutMetrics.galleryArtworkAspectRatio(for: .regular),
            ExploreLayoutMetrics.circleArtworkAspectRatio
        )
    }

    func testNarrowCardsDropTextInSteps() {
        XCTAssertEqual(ExploreGalleryZoomGeometry.cardDetail(forItemWidth: 179), .full)
        XCTAssertEqual(ExploreGalleryZoomGeometry.cardDetail(forItemWidth: 115), .title)
        XCTAssertEqual(ExploreGalleryZoomGeometry.cardDetail(forItemWidth: 64), .artworkOnly)
        let heights = arrangements.columnRange.map { arrangements[$0].itemSize.height - arrangements[$0].artworkHeight }
        XCTAssertEqual(heights, heights.sorted(by: >), "text never grows with more columns")
    }

    // MARK: Resizing

    @MainActor
    func testTheCollectionViewReportsWidthChangesAroundItsLayout() {
        final class Recorder: ExploreTouchCancellingCollectionViewResizeDelegate {
            var events: [String] = []
            func collectionViewWillResize(_ collectionView: ExploreTouchCancellingCollectionView) {
                events.append("will \(Int(collectionView.bounds.width))")
            }

            func collectionViewDidResize(_ collectionView: ExploreTouchCancellingCollectionView) {
                events.append("did \(Int(collectionView.bounds.width))")
            }
        }
        let view = ExploreTouchCancellingCollectionView(
            frame: CGRect(x: 0, y: 0, width: 402, height: 874),
            collectionViewLayout: UICollectionViewFlowLayout()
        )
        let recorder = Recorder()
        view.resizeDelegate = recorder
        view.layoutIfNeeded()
        XCTAssertEqual(recorder.events, [], "the first layout is not a resize")
        view.frame.size.height = 600
        view.layoutIfNeeded()
        XCTAssertEqual(recorder.events, [], "a height change keeps the arrangements")
        view.frame.size.width = 874
        view.layoutIfNeeded()
        XCTAssertEqual(recorder.events, ["will 874", "did 874"])
    }
}

private extension FloatingPointSign {
    var multiplier: Double { self == .minus ? -1 : 1 }
}
