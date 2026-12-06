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
        ExploreGalleryZoomState(columns: columns, pose: .rest(boundsOrigin: CGPoint(x: 0, y: offsetY)))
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
        let frame = arrangements.frame(for: state)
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

    /// Content followed through a zoom in every arrangement it draws: the
    /// rest points of each arrangement under `points` in the first frame it
    /// drew in. The frame's base arrangement may change during a zoom, so
    /// content is held per arrangement, not as rest points of the base.
    private struct FollowedContent {
        var content: [Int: [CGPoint]] = [:]

        /// Where each arrangement `state` draws, that also drew in the
        /// previous frame, now draws its followed content. Arrangements new
        /// in this frame start following `points`.
        mutating func follow(
            _ state: ExploreGalleryZoomState,
            points: [CGPoint],
            arrangements: ExploreGalleryArrangements
        ) -> [Int: [CGPoint]] {
            let frame = arrangements.frame(for: state)
            let drawn = Set(frame.layers.map(\.columns))
            content = content.filter { drawn.contains($0.key) }
            var result: [Int: [CGPoint]] = [:]
            for layer in frame.layers {
                if let known = content[layer.columns] {
                    result[layer.columns] = known.map { layer.pose.viewportPoint($0) }
                } else {
                    content[layer.columns] = points.map { layer.pose.restPoint($0) }
                }
            }
            return result
        }
    }

    func testPinchHoldsTheContentUnderTheCentroidAndScalesWithTheFingers() {
        let first = [CGPoint(x: 140, y: 420), CGPoint(x: 260, y: 560)]
        let center = ExploreGalleryPinchTracker.reference(of: first)
        let state = restState(columns: 2, offsetY: 300, under: center)
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        XCTAssertEqual(tracker.state.columns, state.columns, "Touching down moves nothing")
        XCTAssertEqual(tracker.state.pose, state.pose, "Touching down moves nothing")
        XCTAssertEqual(Set(tracker.state.placements.keys), [1, 3], "and places the arrangements either side")
        var followed = FollowedContent()
        _ = followed.follow(state, points: first + [center], arrangements: arrangements)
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
            // In every arrangement drawn: the content under the centroid
            // stays under it, and distances between content points scale by
            // d / d0.
            let shown = followed.follow(drawn, points: touches + [reference], arrangements: arrangements)
            for (columns, points) in shown {
                assertEqual(points[2], reference, accuracy: 1e-9, "columns \(columns), step \(step)")
                XCTAssertEqual(
                    distance(points[0], points[1]),
                    distance(touches[0], touches[1]),
                    accuracy: 1e-9
                )
            }
        }
        XCTAssertNotEqual(tracker.state.columns, 2, "the pinch went through a crossfade")
    }

    func testARadialPinchKeepsEachFingerOnItsContent() {
        let first = [CGPoint(x: 120, y: 500), CGPoint(x: 282, y: 500)]
        let state = restState(columns: 3, offsetY: -170, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        var followed = FollowedContent()
        _ = followed.follow(state, points: first, arrangements: arrangements)
        for spread in stride(from: CGFloat(1), through: 1.6, by: 0.05) {
            let touches = [
                CGPoint(x: 201 - 81 * spread, y: 500 + 10 * spread),
                CGPoint(x: 201 + 81 * spread, y: 500 + 10 * spread),
            ]
            let drawn = tracker.update(touches: touches, time: Double(spread), arrangements: arrangements)
            for (columns, points) in followed.follow(drawn, points: touches, arrangements: arrangements) {
                for (point, touch) in zip(points, touches) {
                    assertEqual(point, touch, accuracy: 1e-9, "columns \(columns), spread \(spread)")
                }
            }
        }
        XCTAssertEqual(tracker.state.columns, 2, "the pinch went through the 3|2 crossfade")
    }

    /// A pinch about `center` from rest in `columns`: two fingers 140 pt
    /// apart whose distance changes by `spread` over `steps` moves.
    private func pinch(
        from columns: Int,
        offsetY: CGFloat,
        center: CGPoint,
        spread: CGFloat,
        steps: Int = 40
    ) -> (tracker: ExploreGalleryPinchTracker, states: [ExploreGalleryZoomState], touches: [[CGPoint]]) {
        func touches(_ factor: CGFloat) -> [CGPoint] {
            [CGPoint(x: center.x - 70 * factor, y: center.y), CGPoint(x: center.x + 70 * factor, y: center.y)]
        }
        var tracker = ExploreGalleryPinchTracker(
            state: restState(columns: columns, offsetY: offsetY, under: center),
            touches: touches(1),
            time: 0,
            arrangements: arrangements
        )
        var states: [ExploreGalleryZoomState] = []
        var all: [[CGPoint]] = []
        for step in 1...steps {
            let current = touches(pow(spread, CGFloat(step) / CGFloat(steps)))
            states.append(tracker.update(
                touches: current, time: Double(step) / 120, arrangements: arrangements
            ))
            all.append(current)
        }
        return (tracker, states, all)
    }

    func testEachArrangementStaysOnTheFingersFromTheFrameItJoins() {
        for (offsetY, center) in [
            (CGFloat(2_400), CGPoint(x: 230, y: 520)),
            (-viewport.topInset, CGPoint(x: 150, y: 400)),
            (arrangements[2].contentHeight - viewport.size.height + viewport.bottomInset, CGPoint(x: 280, y: 700)),
        ] {
            // Inside the levels: past them the rubber band holds back the scale.
            for spread: CGFloat in [0.45, 1.9] {
                let run = pinch(from: 2, offsetY: offsetY, center: center, spread: spread)
                // The content of each drawn arrangement under each finger,
                // from the frame the arrangement joined.
                var joined: [Int: [CGPoint]] = [:]
                var seen: Set<Int> = []
                for (state, touches) in zip(run.states, run.touches) {
                    let frame = arrangements.frame(for: state)
                    let drawn = Set(frame.layers.map(\.columns))
                    joined = joined.filter { drawn.contains($0.key) }
                    for layer in frame.layers {
                        seen.insert(layer.columns)
                        guard let content = joined[layer.columns] else {
                            joined[layer.columns] = touches.map { layer.pose.restPoint($0) }
                            continue
                        }
                        for (point, touch) in zip(content, touches) {
                            assertEqual(
                                layer.pose.viewportPoint(point), touch, accuracy: 1e-6,
                                "columns \(layer.columns), offset \(offsetY), spread \(spread)"
                            )
                        }
                    }
                }
                XCTAssertTrue(seen.contains(spread < 1 ? 3 : 1), "the pinch reached the next arrangement")
            }
        }
    }

    /// Where `pose` draws the artwork of `item` in `arrangement`.
    private func artwork(_ item: Int, _ arrangement: ExploreGalleryArrangement, _ pose: ExploreGalleryPose) -> CGRect {
        pose.viewportRect(arrangement.artworkFrame(ofItem: item))
    }

    private func assertSameArtwork(
        _ a: CGRect, _ b: CGRect, _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // Centers exactly; sizes to the pixel rounding of the artwork height.
        XCTAssertEqual(a.midX, b.midX, accuracy: 1e-9, message(), file: file, line: line)
        XCTAssertEqual(a.midY, b.midY, accuracy: 1e-9, message(), file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-9, message(), file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 0.5, message(), file: file, line: line)
    }

    /// Two artworks in the same row: the same top on screen exactly, and the
    /// same height to the pixel rounding of the artwork height.
    private func assertSameRow(
        _ a: CGRect, _ b: CGRect, _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(a.minY, b.minY, accuracy: 1e-7, message(), file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 0.5, message(), file: file, line: line)
    }

    /// The left and right edges of the grid of `columns` drawn with `pose`.
    private func gridEdges(_ columns: Int, _ pose: ExploreGalleryPose) -> (left: CGFloat, right: CGFloat) {
        let grid = arrangements[columns]
        let left = pose.viewportPoint(grid.gridOrigin).x
        return (left, left + pose.scale * grid.gridWidth)
    }

    /// `reference` is as far across both grids, as a share of their widths;
    /// so the grid with more columns (the wider one at the same item width)
    /// reaches past the other on both sides and never leaves one blank.
    private func assertSameShareAcross(
        _ a: (columns: Int, pose: ExploreGalleryPose),
        _ b: (columns: Int, pose: ExploreGalleryPose),
        reference: CGPoint,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let ea = gridEdges(a.columns, a.pose)
        let eb = gridEdges(b.columns, b.pose)
        XCTAssertEqual(
            (reference.x - ea.left) / (ea.right - ea.left), (reference.x - eb.left) / (eb.right - eb.left),
            accuracy: 1e-9, message(), file: file, line: line
        )
        let (wide, narrow) = ea.right - ea.left >= eb.right - eb.left ? (ea, eb) : (eb, ea)
        XCTAssertLessThanOrEqual(wide.left, narrow.left + 1e-7, message(), file: file, line: line)
        XCTAssertGreaterThanOrEqual(wide.right, narrow.right - 1e-7, message(), file: file, line: line)
    }

    func testTheCardUnderTheFingersIsTheOneWhoseFrameHoldsThem() {
        let grid = arrangements[2]
        let first = grid.frame(ofItem: 0)
        let second = grid.frame(ofItem: 1)
        // On the artwork and on the text.
        XCTAssertEqual(grid.item(under: CGPoint(x: first.midX, y: first.minY + 10)), 0)
        XCTAssertEqual(grid.item(under: CGPoint(x: second.midX, y: second.maxY - 2)), 1)
        // In the gap between two columns: the nearer card.
        XCTAssertEqual(grid.item(under: CGPoint(x: first.maxX + 2, y: first.midY)), 0)
        XCTAssertEqual(grid.item(under: CGPoint(x: second.minX - 2, y: first.midY)), 1)
        // In the gap between two rows: the nearer row.
        let below = grid.frame(ofItem: 2)
        XCTAssertEqual(grid.item(under: CGPoint(x: first.midX, y: first.maxY + 3)), 0)
        XCTAssertEqual(grid.item(under: CGPoint(x: first.midX, y: below.minY - 3)), 2)
        // Over the header: the first row.
        XCTAssertEqual(grid.item(under: CGPoint(x: second.midX, y: 10)), 1)
        // Beside the last card of a short last row: that card; far past it,
        // the nearest card, which is in the row above.
        let short = ExploreGalleryArrangement(columns: 3, metrics: metrics(items: 7))
        let last = short.frame(ofItem: 6)
        XCTAssertEqual(short.item(under: CGPoint(x: last.maxX + 4, y: last.midY)), 6)
        let empty = CGPoint(x: short.frame(ofItem: 5).midX, y: last.minY + 4)
        XCTAssertEqual(short.item(under: empty), 5)
    }

    func testAnArrangementJoinsSharingTheRowUnderTheFingers() {
        let state = ExploreGalleryZoomState(
            columns: 2,
            pose: ExploreGalleryPose(scale: 0.8, translation: CGPoint(x: 40, y: -2_000))
        )
        let source = arrangements.pose(of: 2, in: state)
        let from = arrangements[2]
        for reference in [
            CGPoint(x: 262, y: 540), CGPoint(x: 201, y: 610), CGPoint(x: 90, y: 300), CGPoint(x: 330, y: 760),
        ] {
            for columns in [1, 3] {
                let aligned = arrangements.aligned(state, reference: reference, warming: [columns])
                XCTAssertNotNil(aligned.placements[columns])
                guard let link = aligned.links[columns] else {
                    XCTFail("columns \(columns) joined without a shared card")
                    continue
                }
                XCTAssertEqual(link.partner, 2)
                XCTAssertEqual(link.item, from.item(under: source.restPoint(reference)))
                let target = arrangements.pose(of: columns, in: aligned)
                let to = arrangements[columns]
                // The same on-screen item width.
                XCTAssertEqual(target.scale * to.itemSize.width, source.scale * from.itemSize.width, accuracy: 1e-9)
                // The card under the fingers keeps its row: its artwork's
                // top and height on screen.
                assertSameRow(
                    artwork(link.item, to, target), artwork(link.item, from, source),
                    "columns \(columns), fingers at \(reference)"
                )
                // Across, the point under the fingers is as far across both
                // grids, as a share of their widths: the column count
                // changes about the fingers, and the grid does not slide.
                assertSameShareAcross(
                    (columns, target), (2, source), reference: reference, "columns \(columns), fingers at \(reference)"
                )
                // Rebasing is the same picture.
                assertSamePicture(arrangements.rebased(aligned, to: columns), aligned, accuracy: 1e-7)
                XCTAssertEqual(arrangements.rebased(aligned, to: columns).links, aligned.links)
            }
        }
    }

    func testEveryCrossfadeSharesTheRowUnderTheFingers() {
        let bottom = arrangements[2].contentHeight - viewport.size.height + viewport.bottomInset
        for (offsetY, center) in [
            (CGFloat(2_400), CGPoint(x: 230, y: 520)),
            (-viewport.topInset, CGPoint(x: 150, y: 400)),
            (bottom, CGPoint(x: 280, y: 700)),
        ] {
            // Out through every level and past 5, and in past 1.
            for spread: CGFloat in [0.2, 2.6] {
                let run = pinch(from: 2, offsetY: offsetY, center: center, spread: spread, steps: 160)
                var crossfades = 0
                for state in run.states {
                    let frame = arrangements.frame(for: state)
                    let shown = frame.layers.filter { $0.weight > 0 }
                    guard shown.count == 2 else { continue }
                    crossfades += 1
                    let pair = Set(shown.map(\.columns))
                    let link = state.links.first { pair == [$0.key, $0.value.partner] }
                    guard let (columns, shared) = link else {
                        XCTFail("columns \(pair) crossfade without a shared card")
                        continue
                    }
                    let own = shown.first { $0.columns == columns }!
                    let partner = shown.first { $0.columns == shared.partner }!
                    assertSameRow(
                        artwork(shared.item, arrangements[columns], own.pose),
                        artwork(shared.item, arrangements[shared.partner], partner.pose),
                        "columns \(pair), offset \(offsetY), spread \(spread)"
                    )
                }
                XCTAssertGreaterThan(crossfades, spread < 1 ? 9 : 3, "offset \(offsetY), spread \(spread)")
            }
        }
    }

    /// Checks the frame of `state` with the fingers' reference point at
    /// `reference`. When it crossfades two arrangements: a link joins them;
    /// its card is the card under the fingers in the arrangement it was
    /// placed from, or, where that would start the incoming grid lower on
    /// screen (near the top of the list), the first card, with both grids'
    /// tops together; both draw that card's artwork in the same row; and the
    /// point under the fingers is as far across both grids.
    /// Returns whether it crossfades.
    @discardableResult
    private func assertSharesTheRowUnderTheFingers(
        _ state: ExploreGalleryZoomState,
        reference: CGPoint,
        _ message: @autoclosure () -> String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let frame = arrangements.frame(for: state)
        let shown = frame.layers.filter { $0.weight > 0 }
        guard shown.count == 2 else { return false }
        let pair = Set(shown.map(\.columns))
        guard let (columns, shared) = state.links.first(where: { pair == [$0.key, $0.value.partner] }) else {
            XCTFail("columns \(pair) crossfade without a shared card; \(message())", file: file, line: line)
            return true
        }
        let own = shown.first { $0.columns == columns }!
        let partner = shown.first { $0.columns == shared.partner }!
        let source = arrangements[shared.partner]
        let topsTogether = abs(
            own.pose.viewportPoint(arrangements[columns].gridOrigin).y
                - partner.pose.viewportPoint(source.gridOrigin).y
        ) < 1e-7
        if !(shared.item == 0 && topsTogether) {
            XCTAssertEqual(
                source.item(under: partner.pose.restPoint(reference)), shared.item,
                "the shared card is not the one under the fingers; columns \(pair); \(message())",
                file: file, line: line
            )
        }
        assertSameRow(
            artwork(shared.item, arrangements[columns], own.pose),
            artwork(shared.item, source, partner.pose),
            "columns \(pair); \(message())", file: file, line: line
        )
        assertSameShareAcross(
            (columns, own.pose), (shared.partner, partner.pose), reference: reference,
            "columns \(pair); \(message())", file: file, line: line
        )
        return true
    }

    func testAPinchOutAndBackInOneGestureSharesTheRowUnderTheFingersInEveryCrossfade() {
        let grid = arrangements[2]
        let card = grid.frame(ofItem: 0)
        let art = grid.artworkFrame(ofItem: 0)
        let below = grid.frame(ofItem: 2)
        let top = -viewport.topInset
        let middle: CGFloat = 2_400
        // Rest points of the 2-column grid: on a cover, on a card's text,
        // in the gap between two columns and in the gap between two rows.
        let places: [(String, CGPoint)] = [
            ("artwork", CGPoint(x: card.midX, y: art.midY)),
            ("text", CGPoint(x: card.midX, y: (art.maxY + card.maxY) / 2)),
            ("column gap", CGPoint(x: card.maxX + 4, y: art.midY)),
            // A third of the way down the gap: not on its midline, where
            // either row is the nearer one by rounding.
            ("row gap", CGPoint(x: card.midX + 20, y: card.maxY + (below.minY - card.maxY) / 3)),
        ]
        // Finger spreads, relative to the start, that one gesture passes
        // through: out past 5 columns and back to 2, in past 1 and back,
        // and back and forth over several levels.
        let paths: [(String, [CGFloat])] = [
            ("out past 5 and back", [1, 0.2, 1]),
            ("in past 1 and back", [1, 2.6, 1]),
            ("back and forth", [1, 0.3, 0.75, 0.25, 1.9, 0.6, 1]),
        ]
        for offsetY in [top, middle] {
            for (place, rest) in places {
                // The same place on a card whole rows further down in the
                // middle of the catalog, about halfway down the screen.
                let rows = offsetY == top ? 0 : ((offsetY + 500 - rest.y) / grid.rowPitch).rounded(.down)
                let center = CGPoint(x: rest.x, y: rest.y + rows * grid.rowPitch - offsetY)
                for (name, spreads) in paths {
                    let label = "\(name), fingers on the \(place), offset \(offsetY)"
                    func touches(_ factor: CGFloat) -> [CGPoint] {
                        [CGPoint(x: center.x - 70 * factor, y: center.y), CGPoint(x: center.x + 70 * factor, y: center.y)]
                    }
                    var tracker = ExploreGalleryPinchTracker(
                        state: restState(columns: 2, offsetY: offsetY, under: center),
                        touches: touches(1),
                        time: 0,
                        arrangements: arrangements
                    )
                    var crossfades = 0
                    var step = 0
                    for (from, to) in zip(spreads, spreads.dropFirst()) {
                        for index in 1...160 {
                            step += 1
                            let factor = from * pow(to / from, CGFloat(index) / 160)
                            let state = tracker.update(
                                touches: touches(factor), time: Double(step) / 120, arrangements: arrangements
                            )
                            if assertSharesTheRowUnderTheFingers(state, reference: center, "\(label), step \(step)") {
                                crossfades += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(crossfades, 20, label)
                }
            }
        }
    }

    func testACrossfadeAfterTheFingersChangeSharesTheRowUnderTheNewFingers() {
        // From 4 columns: a pinch out starts building 5 under the first
        // fingers. One finger lifts and the other drags the grid; a finger
        // lands (or one finger is swapped for another) somewhere else and
        // the new pair pinches into the 4|5 crossfade.
        let center = CGPoint(x: 150, y: 420)
        for change in ["land", "swap"] {
            for (pinchIn, dx, dy) in [(false, CGFloat(60), CGFloat(170)), (false, -90, -40), (true, 40, 120)] {
                let start = restState(columns: pinchIn ? 2 : 4, offsetY: 900, under: center)
                let first = [CGPoint(x: center.x - 50, y: center.y), CGPoint(x: center.x + 50, y: center.y)]
                var tracker = ExploreGalleryPinchTracker(
                    state: start, touches: first, time: 0, arrangements: arrangements
                )
                let label = "\(change), pinch \(pinchIn ? "in" : "out"), drag (\(dx), \(dy))"
                // A little way toward the next arrangement, short of its band.
                let toward: CGFloat = pinchIn ? 1.06 : 0.95
                var touches = [
                    CGPoint(x: center.x - 50 * toward, y: center.y), CGPoint(x: center.x + 50 * toward, y: center.y),
                ]
                var time = 0.0
                time += 0.02
                tracker.update(touches: touches, time: time, arrangements: arrangements)
                let next = pinchIn ? 1 : 5
                XCTAssertNotNil(tracker.state.placements[next], "\(label): \(next) is built ahead")
                var reference = center
                switch change {
                case "land":
                    // The left finger lifts after the fingers held still a
                    // moment (a release at speed would settle in the next
                    // arrangement); the right one drags; a finger lands to
                    // its left.
                    var finger = touches[1]
                    time += 0.1
                    for index in 1...10 {
                        time += 0.02
                        finger = CGPoint(x: touches[1].x + dx * CGFloat(index) / 10, y: touches[1].y + dy * CGFloat(index) / 10)
                        tracker.update(touches: [finger], time: time, arrangements: arrangements)
                    }
                    time += 0.02
                    touches = [CGPoint(x: finger.x - 90, y: finger.y + 30), finger]
                    tracker.update(touches: touches, time: time, arrangements: arrangements)
                default:
                    // The left finger is swapped for one that lands far away.
                    time += 0.02
                    touches = [CGPoint(x: touches[1].x + dx - 60, y: touches[1].y + dy), touches[1]]
                    tracker.update(touches: touches, time: time, arrangements: arrangements, replacingTouches: true)
                }
                reference = ExploreGalleryPinchTracker.reference(of: touches)
                // The new pair pinches through the crossfade about its centroid.
                let half = CGPoint(x: (touches[1].x - touches[0].x) / 2, y: (touches[1].y - touches[0].y) / 2)
                var crossfades = 0
                for index in 1...80 {
                    time += 1.0 / 120
                    let factor = pow(pinchIn ? 1.9 : 0.5, CGFloat(index) / 80)
                    let pair = [
                        CGPoint(x: reference.x - half.x * factor, y: reference.y - half.y * factor),
                        CGPoint(x: reference.x + half.x * factor, y: reference.y + half.y * factor),
                    ]
                    let state = tracker.update(touches: pair, time: time, arrangements: arrangements)
                    if assertSharesTheRowUnderTheFingers(state, reference: reference, "\(label), step \(index)") {
                        crossfades += 1
                    }
                }
                XCTAssertGreaterThan(crossfades, 5, label)
            }
        }
    }

    func testACrossfadeAfterTheFingersChangeInABandSharesTheRowUnderTheNewFingers() {
        // The fingers change in the middle of a crossfade (a finger lifts,
        // the other drags, a finger lands; or one finger is swapped for
        // another). The two arrangements on screen keep the card they share,
        // which is no longer under the fingers. The new pair then pinches out
        // of the band, back into it, out past several levels and back: every
        // later crossfade, the one back into the same pair included, shares
        // the card under the new fingers.
        let center = CGPoint(x: 150, y: 420)
        for change in ["land", "swap"] {
            for (pinchIn, dx, dy) in [(false, CGFloat(60), CGFloat(170)), (false, -90, -40), (true, 40, 120)] {
                let label = "\(change), pinch \(pinchIn ? "in" : "out"), drag (\(dx), \(dy))"
                let first = [CGPoint(x: center.x - 50, y: center.y), CGPoint(x: center.x + 50, y: center.y)]
                var tracker = ExploreGalleryPinchTracker(
                    state: restState(columns: 2, offsetY: 900, under: center),
                    touches: first, time: 0, arrangements: arrangements
                )
                // Into the middle of the 2|3 (or 1|2) crossfade.
                let middle: CGFloat = pinchIn ? 1.44 : 0.8
                var touches = first
                var time = 0.0
                for index in 1...20 {
                    time += 1.0 / 120
                    let factor = pow(middle, CGFloat(index) / 20)
                    touches = [CGPoint(x: center.x - 50 * factor, y: center.y), CGPoint(x: center.x + 50 * factor, y: center.y)]
                    tracker.update(touches: touches, time: time, arrangements: arrangements)
                }
                let pair = Set(arrangements.frame(for: tracker.state).layers.filter { $0.weight > 0 }.map(\.columns))
                XCTAssertEqual(pair, pinchIn ? [1, 2] : [2, 3], "\(label): in the band")
                switch change {
                case "land":
                    // Quickly, so the crossfade is still under way when the
                    // finger lands: one finger lets the zoom settle.
                    var finger = touches[1]
                    for index in 1...10 {
                        time += 1.0 / 240
                        finger = CGPoint(
                            x: touches[1].x + dx * CGFloat(index) / 10, y: touches[1].y + dy * CGFloat(index) / 10
                        )
                        tracker.update(touches: [finger], time: time, arrangements: arrangements)
                    }
                    time += 0.02
                    touches = [CGPoint(x: finger.x - 90, y: finger.y + 30), finger]
                    tracker.update(touches: touches, time: time, arrangements: arrangements)
                default:
                    time += 0.02
                    touches = [CGPoint(x: touches[1].x + dx - 60, y: touches[1].y + dy), touches[1]]
                    tracker.update(touches: touches, time: time, arrangements: arrangements, replacingTouches: true)
                }
                let reference = ExploreGalleryPinchTracker.reference(of: touches)
                let half = CGPoint(x: (touches[1].x - touches[0].x) / 2, y: (touches[1].y - touches[0].y) / 2)
                // Out of the band, back into it, out past several levels and
                // back (in the other direction for a pinch in).
                let spreads: [CGFloat] = pinchIn ? [1, 1.15, 0.85, 2.0, 0.5] : [1, 0.85, 1.15, 0.4, 1.3]
                var continuing = true
                var crossfades = 0
                var returns = 0
                var step = 0
                for (from, to) in zip(spreads, spreads.dropFirst()) {
                    for index in 1...80 {
                        step += 1
                        time += 1.0 / 120
                        let factor = from * pow(to / from, CGFloat(index) / 80)
                        let state = tracker.update(
                            touches: [
                                CGPoint(x: reference.x - half.x * factor, y: reference.y - half.y * factor),
                                CGPoint(x: reference.x + half.x * factor, y: reference.y + half.y * factor),
                            ],
                            time: time, arrangements: arrangements
                        )
                        let shown = Set(arrangements.frame(for: state).layers.filter { $0.weight > 0 }.map(\.columns))
                        // The crossfade under way when the fingers changed
                        // goes on with the card it shares until it ends.
                        if continuing, shown == pair { continue }
                        if continuing, !shown.isSuperset(of: pair) {
                            continuing = false
                        }
                        guard !continuing else { continue }
                        if assertSharesTheRowUnderTheFingers(state, reference: reference, "\(label), step \(step)") {
                            crossfades += 1
                            if shown == pair {
                                returns += 1
                            }
                        }
                    }
                }
                XCTAssertGreaterThan(crossfades, 20, label)
                XCTAssertGreaterThan(returns, 3, "\(label): the pinch came back into the same crossfade")
            }
        }
    }

    func testTheZoomMaskCutsOnlyALineOnScreen() {
        let topInset = viewport.topInset
        // In the middle of the list a crossfade's grids start at different
        // heights far above the screen: nothing on screen is cut.
        let middle = pinch(from: 2, offsetY: 9_000, center: CGPoint(x: 201, y: 480), spread: 0.75, steps: 60)
        var crossfades = 0
        for state in middle.states {
            let frame = arrangements.frame(for: state)
            if frame.layers.filter({ $0.weight > 0 }).count == 2 {
                crossfades += 1
            }
            XCTAssertNil(arrangements.clipLine(of: frame, topInset: topInset))
        }
        XCTAssertGreaterThan(crossfades, 5)
        // A deep zoom at the top: the header is far above the screen.
        let deep = pinch(from: 2, offsetY: -topInset, center: CGPoint(x: 201, y: 700), spread: 2.4, steps: 60)
        let last = arrangements.frame(for: deep.states.last!)
        XCTAssertLessThan(last.headerViewportY, 0)
        XCTAssertNil(arrangements.clipLine(of: last, topInset: topInset))
        // At rest at the top nothing is drawn above the header.
        let rest = arrangements.frame(for: restState(columns: 2, offsetY: -topInset, under: .zero))
        XCTAssertNil(arrangements.clipLine(of: rest, topInset: topInset))
        // Near the top, a crossfade whose wider grid reaches above the
        // header it draws between them is cut at the header, on screen.
        let state = ExploreGalleryZoomState(
            columns: 2,
            pose: ExploreGalleryPose(scale: 0.8, translation: CGPoint(x: 40, y: 300)),
            placements: [3: CGPoint(x: 0, y: -561)]
        )
        let frame = arrangements.frame(for: state)
        XCTAssertEqual(frame.layers.filter { $0.weight > 0 }.count, 2)
        let line = arrangements.clipLine(of: frame, topInset: topInset)
        XCTAssertEqual(line ?? -1, min(topInset, frame.headerViewportY), accuracy: 1e-9)
        XCTAssertGreaterThan(line ?? -1, 0)
    }

    func testABarsMotionHoldsThenSpringsToRestWithoutTurningBack() throws {
        // Held: a pinch's bars stay where they are, settled at once.
        let held = ExploreGalleryBarsMotion.held(at: -170)
        XCTAssertEqual(held.offset(at: 0), -170)
        XCTAssertEqual(held.offset(at: 0.3), -170)
        XCTAssertTrue(held.isSettled(at: 0, displayScale: 3))
        // From the open search field at the top to a rest far down, from
        // the open field to the collapsed one, and back up.
        for (from, to) in [(CGFloat(-170), CGFloat(300)), (-170, -116), (-116, -170), (400, -170)] {
            let motion = ExploreGalleryBarsMotion(from: from, to: to)
            XCTAssertEqual(motion.offset(at: 0), from, accuracy: 1e-9)
            var previous = from
            var settledAt: Double?
            for frame in 1...240 {
                let time = Double(frame) / 120
                let offset = motion.offset(at: time)
                // Toward the rest offset in every frame, never past it.
                XCTAssertGreaterThanOrEqual((offset - previous) * (to - from), -1e-9, "\(from) to \(to)")
                XCTAssertGreaterThanOrEqual((to - offset) * (to - from), -1e-9, "\(from) to \(to)")
                previous = offset
                if settledAt == nil, motion.isSettled(at: time, displayScale: 3) {
                    settledAt = time
                }
            }
            // Settled within a quarter pixel in about the time a settle takes.
            let end = try XCTUnwrap(settledAt)
            XCTAssertEqual(motion.offset(at: end), to, accuracy: 1.0 / 12)
            XCTAssertLessThan(end, 0.5, "\(from) to \(to)")
            XCTAssertFalse(motion.isSettled(at: 0, displayScale: 3))
        }
        // A retarget starts where the motion is, as fast: nothing jumps.
        let motion = ExploreGalleryBarsMotion(from: -170, to: 300)
        let retargeted = motion.retargeted(to: 600, at: 0.05)
        XCTAssertEqual(retargeted.offset(at: 0), motion.offset(at: 0.05), accuracy: 1e-9)
        XCTAssertEqual(retargeted.speed(at: 0), motion.speed(at: 0.05), accuracy: 1e-6)
        // One that starts toward its rest faster than the spring brings it
        // there is slowed, so it does not pass the rest offset.
        let fast = ExploreGalleryBarsMotion(from: 0, velocity: 10_000, to: 50)
        for frame in 0...120 {
            XCTAssertLessThanOrEqual(fast.offset(at: Double(frame) / 120), 50 + 1e-9)
        }
    }

    func testABarsMotionSpringsOnlyOverThePartThatShows() throws {
        // The search field spans -170 (open) to -116 (collapsed); past 0 the
        // header (0 pt here) is off the screen and nothing shows the offset.
        let viewport = ExploreGalleryViewport(
            size: CGSize(width: 402, height: 874), topInset: 170, leftInset: 0, bottomInset: 115,
            collapsedTopInset: 116
        )
        let hidden = ExploreGalleryBarsMotion.hiddenOffset(viewport: viewport, headerHeight: 0)
        XCTAssertEqual(hidden, 0)
        XCTAssertEqual(ExploreGalleryBarsMotion.hiddenOffset(viewport: viewport, headerHeight: 60), 60)

        // A zoom in at the top of the list that rests 2,000 pt down.
        let down = ExploreGalleryBarsMotion(from: -170, to: 2_000, hidden: hidden)
        XCTAssertEqual(down.offset(at: 0), -170)
        var previous: CGFloat = -170
        var fieldFrames = 0
        var settledAt: Double?
        for frame in 1...240 {
            let time = Double(frame) / 120
            let offset = down.offset(at: time)
            XCTAssertGreaterThanOrEqual(offset, previous - 1e-9, "never turns back")
            XCTAssertLessThanOrEqual(offset, 2_000)
            if offset < hidden {
                // Over the part that shows, no faster than a quarter-second
                // spring over that part alone: the search field closes over
                // several frames, never at once.
                XCTAssertLessThan(offset - previous, 54.0 / 3, "frame \(frame)")
            } else {
                XCTAssertEqual(offset, 2_000, "the rest of the way in one step")
            }
            if offset > -170, previous < -116 {
                fieldFrames += 1
            }
            previous = offset
            if settledAt == nil, down.isSettled(at: time, displayScale: 3) {
                settledAt = time
            }
        }
        XCTAssertGreaterThanOrEqual(fieldFrames, 4)
        XCTAssertLessThan(try XCTUnwrap(settledAt), 0.5)

        // Back up to the top from far down: the step comes first, then the
        // spring over the part that shows.
        let up = ExploreGalleryBarsMotion(from: 2_000, to: -170, hidden: hidden)
        XCTAssertEqual(up.offset(at: 0), 2_000)
        XCTAssertLessThanOrEqual(up.offset(at: 1.0 / 120), hidden)
        previous = up.offset(at: 1.0 / 120)
        for frame in 2...240 {
            let offset = up.offset(at: Double(frame) / 120)
            XCTAssertLessThanOrEqual(offset, previous + 1e-9)
            XCTAssertGreaterThanOrEqual(offset, -170 - 1e-9)
            previous = offset
        }
        XCTAssertTrue(up.isSettled(at: 0.5, displayScale: 3))

        // The frame the motion starts in: its time comes from two display
        // clocks and can come out a hair above 0. It still shows where the
        // motion starts, and the step over the hidden part waits for the
        // next frame.
        for motion in [up, down] {
            for noise in [1e-9, 1e-6, 1e-4, 1.0 / 480] {
                XCTAssertEqual(motion.offset(at: noise), motion.from, "\(motion.from) at \(noise) s")
                XCTAssertEqual(motion.speed(at: noise), motion.velocity, "\(motion.from) at \(noise) s")
            }
            XCTAssertNotEqual(motion.offset(at: 1.0 / 120), motion.from)
            XCTAssertNotEqual(motion.offset(at: 1.0 / 60), motion.from)
        }
        XCTAssertFalse(up.isSettled(at: 1e-6, displayScale: 3))

        // Ending where the offset shows, the last points are one step: the
        // search field does not creep open a third of a point per frame,
        // each a layout of the bar.
        for motion in [up, ExploreGalleryBarsMotion(from: -116, to: -170, hidden: hidden)] {
            var last = motion.offset(at: 1.0 / 120)
            var tailFrames = 0
            for frame in 2...240 {
                let offset = motion.offset(at: Double(frame) / 120)
                if offset != last {
                    XCTAssertLessThan(abs(offset - last), 54.0 / 3)
                    // Never closer to the rest offset than the step, short of it.
                    if offset != motion.to {
                        XCTAssertGreaterThanOrEqual(abs(offset - motion.to), ExploreGalleryBarsMotion.arrivalStep)
                    }
                    if abs(last - motion.to) < 4 {
                        tailFrames += 1
                    }
                }
                last = offset
            }
            // The spring alone took 21 frames at 120 Hz over its last 4 pt.
            XCTAssertLessThanOrEqual(tailFrames, 7, "from \(motion.from)")
            XCTAssertEqual(last, motion.to)
        }
        // Without `hidden` (a glide's bars, which follow the grid) it springs
        // all the way.
        let glide = ExploreGalleryBarsMotion(from: -116, to: -170)
        XCTAssertNotEqual(glide.offset(at: 0.25), -170)
        XCTAssertLessThan(abs(glide.offset(at: 0.25) + 170), ExploreGalleryBarsMotion.arrivalStep)
        XCTAssertEqual(ExploreGalleryBarsMotion(from: -116, to: -170, hidden: hidden).offset(at: 0.25), -170)

        // Both ends past the part that shows: the plain spring.
        let deep = ExploreGalleryBarsMotion(from: 1_000, to: 3_000, hidden: hidden)
        let plain = ExploreGalleryBarsMotion(from: 1_000, to: 3_000)
        for frame in 0...60 {
            XCTAssertEqual(deep.offset(at: Double(frame) / 120), plain.offset(at: Double(frame) / 120))
        }

        // A retarget starts where the motion is and keeps what shows.
        let retargeted = down.retargeted(to: 2_400, at: 0.05)
        XCTAssertEqual(retargeted.offset(at: 0), down.offset(at: 0.05), accuracy: 1e-9)
        XCTAssertEqual(retargeted.hidden, hidden)
        XCTAssertEqual(retargeted.offset(at: 1), 2_400)
    }

    func testOneFingerMovesTheBarsNoFurtherThanTheGrid() {
        let top: CGFloat = -170
        // With the grid: up and down as far as it goes.
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: 300, scrollFrom: 300, scrollTo: 340, top: top), 340
        )
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: 300, scrollFrom: 300, scrollTo: 260, top: top), 260
        )
        // Taken 1,000 pt from where the bars are: the gap stays.
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -170, scrollFrom: 830, scrollTo: 900, top: top), -100
        )
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -120, scrollFrom: 880, scrollTo: 830, top: top), -170
        )
        // Pulled toward the top, the bars stop there while the grid still
        // has content above.
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -170, scrollFrom: 830, scrollTo: 600, top: top), -170
        )
        // In the grid's rubber band past its top they go as far as it does.
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -170, scrollFrom: -170, scrollTo: -200, top: top), -200
        )
        // Already past the top (a bounce the finger took): never back down.
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -220, scrollFrom: -200, scrollTo: -150, top: top), -170
        )
        XCTAssertEqual(
            ExploreGalleryBarsMotion.followingScroll(bars: -220, scrollFrom: -150, scrollTo: -160, top: top), -220
        )
    }

    func testAZoomFrameDrawsTheHeaderWhereTheBarsHoldIt() {
        let topInset = viewport.topInset
        // A pinch in at the top of the list: the picture's header goes up
        // under the bars, but the frame draws it where they hold it.
        let zoom = pinch(from: 2, offsetY: -topInset, center: CGPoint(x: 201, y: 600), spread: 1.3, steps: 30)
        var frame = arrangements.frame(for: zoom.states.last!)
        let picture = frame.pictureHeaderViewportY
        XCTAssertLessThan(picture, topInset - 1)
        XCTAssertEqual(frame.headerViewportY, picture, "the picture's header unless the gallery holds it")
        frame.headerViewportY = topInset
        XCTAssertEqual(frame.scrollOffsetY, -topInset)
        XCTAssertEqual(frame.pictureOffsetY, -picture)
        // The grid's top edge is still below the held header's top: the
        // header, drawn over it, covers what passes under it; nothing to cut.
        XCTAssertNil(arrangements.clipLine(of: frame, topInset: topInset))
        // Deeper, the grid reaches above the header and is cut where the
        // bars end: nothing shows above them.
        let deep = pinch(from: 2, offsetY: -topInset, center: CGPoint(x: 201, y: 700), spread: 2.4, steps: 60)
        var held = arrangements.frame(for: deep.states.last!)
        held.headerViewportY = topInset
        XCTAssertEqual(arrangements.clipLine(of: held, topInset: topInset) ?? -1, topInset, accuracy: 1e-9)
        // A pinch out there: the grid's top edge leaves the held header,
        // and nothing is drawn above it to cut.
        let out = pinch(from: 2, offsetY: -topInset, center: CGPoint(x: 201, y: 600), spread: 0.8, steps: 30)
        var away = arrangements.frame(for: out.states.last!)
        XCTAssertGreaterThan(away.pictureHeaderViewportY, topInset + 1)
        away.headerViewportY = topInset
        XCTAssertNil(arrangements.clipLine(of: away, topInset: topInset))
    }

    @MainActor
    func testAZoomFrameBuildsAheadOnlyAsManyCellsAsFitItsTimeBudget() {
        // Before any build is measured, and while cells are cheap, the count
        // limit holds; costly cells take fewer, and at least one.
        let limit = ExploreGalleryLayout.warmingLimit
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: nil), limit)
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: 0.000_11), limit)
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: 0.000_9), 3)
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: 0.001_2), 2)
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: 0.02), 1)
        // The measured cost rises half way to a dearer build at once, and
        // falls a fifth of the way toward a cheaper one.
        XCTAssertEqual(ExploreGalleryLayout.updatedCellBuildCost(nil, adding: 0.001), 0.001)
        XCTAssertEqual(ExploreGalleryLayout.updatedCellBuildCost(0.000_1, adding: 0.000_9), 0.000_5, accuracy: 1e-12)
        XCTAssertEqual(ExploreGalleryLayout.updatedCellBuildCost(0.001, adding: 0.000_1), 0.000_82, accuracy: 1e-12)
        // A frame after costly builds builds fewer ahead.
        let layout = ExploreGalleryLayout()
        for _ in 0..<6 {
            layout.noteCellBuild(seconds: 0.001)
        }
        XCTAssertEqual(ExploreGalleryLayout.buildLimit(cellCost: layout.cellBuildCost), 3)
    }

    func testAPinchAtTheTopOfTheListReflowsFromTheTopAndSettlesAtTheTop() {
        // At the top of the list a card further down sits in an earlier row
        // of an arrangement with more columns, so an incoming grid that
        // shared its row would start lower than the one it joins, under a
        // blank band. It starts where that one starts instead, and the two
        // share their first row: the grid reflows from the top of the list,
        // as the Photos grid does. The settle then rests at the top.
        var reflows = 0
        for center in [CGPoint(x: 150, y: 520), CGPoint(x: 290, y: 700), CGPoint(x: 120, y: 330), CGPoint(x: 250, y: 420)] {
            for spreads: [CGFloat] in [[1, 0.3], [1, 0.25, 1.9, 1]] {
                let label = "fingers at \(center), spreads \(spreads)"
                func touches(_ factor: CGFloat) -> [CGPoint] {
                    [CGPoint(x: center.x - 60 * factor, y: center.y), CGPoint(x: center.x + 60 * factor, y: center.y)]
                }
                var tracker = ExploreGalleryPinchTracker(
                    state: restState(columns: 2, offsetY: -viewport.topInset, under: center),
                    touches: touches(1),
                    time: 0,
                    arrangements: arrangements
                )
                var step = 0
                var crossfades = 0
                for (from, to) in zip(spreads, spreads.dropFirst()) {
                    for index in 1...160 {
                        step += 1
                        let state = tracker.update(
                            touches: touches(from * pow(to / from, CGFloat(index) / 160)),
                            time: Double(step) / 120,
                            arrangements: arrangements
                        )
                        if assertSharesTheRowUnderTheFingers(state, reference: center, "\(label), step \(step)") {
                            crossfades += 1
                        }
                        // A grid that joins never starts lower on screen than
                        // the one it joins.
                        let shown = arrangements.frame(for: state).layers.filter { $0.weight > 0 }
                        let top = { (columns: Int) -> CGFloat? in
                            shown.first { $0.columns == columns }
                                .map { $0.pose.viewportPoint(self.arrangements[columns].gridOrigin).y }
                        }
                        for (columns, link) in state.links {
                            guard let incoming = top(columns), let joined = top(link.partner) else { continue }
                            XCTAssertLessThanOrEqual(incoming, joined + 1e-6, "\(label), step \(step)")
                            if abs(incoming - joined) < 1e-6 {
                                reflows += 1
                            }
                        }
                    }
                }
                XCTAssertGreaterThan(crossfades, 10, label)
                guard spreads.last! < 1 else { continue }
                // Released out at 4 or 5 columns: it rests at the top.
                let settle = ExploreGallerySettle(
                    releasing: tracker.state,
                    referencePoint: tracker.referencePoint,
                    velocity: tracker.releaseVelocity(at: Double(step) / 120),
                    arrangements: arrangements,
                    viewport: viewport,
                    spring: .standard
                )
                XCTAssertEqual(settle.restOffset.y, -viewport.topInset, accuracy: 1e-9, label)
                XCTAssertEqual(
                    settle.state(at: 5).pose.translation.y, settle.restState.pose.translation.y, accuracy: 0.5, label
                )
            }
        }
        XCTAssertGreaterThan(reflows, 50, "some pinches at the top reflow the grid from its top")
    }

    func testAPinchThatPansSharesTheRowUnderTheFingersInEveryCrossfade() {
        // Two fingers hold the content under their centroid however far it
        // moves, so a pinch that drags the grid while it goes out past
        // several levels and back crossfades every pair of arrangements on
        // the card under the fingers.
        let start = CGPoint(x: 160, y: 420)
        for offsetY in [CGFloat(2_400), 9_000] {
            for (dx, dy) in [(CGFloat(120), CGFloat(200)), (-150, 90), (0, 400), (300, 0), (-200, -300)] {
                for spreads: [CGFloat] in [[1, 0.25, 1], [1, 2.4, 1], [1, 0.3, 1.8, 0.5, 1]] {
                    let label = "offset \(offsetY), drag (\(dx), \(dy)), spreads \(spreads)"
                    var tracker = ExploreGalleryPinchTracker(
                        state: restState(columns: 2, offsetY: offsetY, under: start),
                        touches: [CGPoint(x: start.x - 70, y: start.y), CGPoint(x: start.x + 70, y: start.y)],
                        time: 0,
                        arrangements: arrangements
                    )
                    let total = (spreads.count - 1) * 160
                    var step = 0
                    var crossfades = 0
                    for (from, to) in zip(spreads, spreads.dropFirst()) {
                        for index in 1...160 {
                            step += 1
                            let factor = from * pow(to / from, CGFloat(index) / 160)
                            let progress = CGFloat(step) / CGFloat(total)
                            let center = CGPoint(
                                x: start.x + dx * sin(progress * .pi), y: start.y + dy * sin(progress * .pi)
                            )
                            let state = tracker.update(
                                touches: [
                                    CGPoint(x: center.x - 70 * factor, y: center.y),
                                    CGPoint(x: center.x + 70 * factor, y: center.y),
                                ],
                                time: Double(step) / 120,
                                arrangements: arrangements
                            )
                            if assertSharesTheRowUnderTheFingers(state, reference: center, "\(label), step \(step)") {
                                crossfades += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(crossfades, 20, label)
                }
            }
        }
    }

    func testAPinchThatGrabsASettleSharesTheRowUnderTheNewFingers() {
        // Released part way to the next arrangement; new fingers land
        // elsewhere while the grid springs back and pinch out past several
        // levels and back. Every crossfade that starts after they land
        // shares the card under them.
        for offsetY in [CGFloat(2_400), 9_000] {
            for (spread, grabTime) in [(CGFloat(0.8), 0.05), (0.62, 0.1), (1.3, 0.05), (1.75, 0.15), (0.5, 0.02)] {
                for grab in [CGPoint(x: 300, y: 650), CGPoint(x: 80, y: 300), CGPoint(x: 200, y: 500)] {
                    let label = "offset \(offsetY), spread \(spread), grabbed at \(grabTime) s at \(grab)"
                    let run = pinch(from: 2, offsetY: offsetY, center: CGPoint(x: 160, y: 420), spread: spread)
                    let settle = ExploreGallerySettle(
                        releasing: run.tracker.state,
                        referencePoint: run.tracker.referencePoint,
                        velocity: run.tracker.releaseVelocity(at: 41.0 / 120),
                        arrangements: arrangements,
                        viewport: viewport,
                        spring: .standard
                    )
                    // What the gallery does when a touch grabs a settle.
                    let grabbed = arrangements.keepingVisiblePlacements(settle.state(at: grabTime))
                    let onScreen = Set(arrangements.frame(for: grabbed).layers.filter { $0.weight > 0 }.map(\.columns))
                    var tracker = ExploreGalleryPinchTracker(
                        state: grabbed,
                        touches: [CGPoint(x: grab.x - 60, y: grab.y), CGPoint(x: grab.x + 60, y: grab.y)],
                        time: 0,
                        arrangements: arrangements
                    )
                    var continuing = onScreen.count == 2
                    var crossfades = 0
                    var step = 0
                    let spreads: [CGFloat] = [1, 0.3, 1.9, 1]
                    for (from, to) in zip(spreads, spreads.dropFirst()) {
                        for index in 1...120 {
                            step += 1
                            let factor = from * pow(to / from, CGFloat(index) / 120)
                            let state = tracker.update(
                                touches: [
                                    CGPoint(x: grab.x - 60 * factor, y: grab.y),
                                    CGPoint(x: grab.x + 60 * factor, y: grab.y),
                                ],
                                time: Double(step) / 120,
                                arrangements: arrangements
                            )
                            // A crossfade under way when the fingers landed
                            // goes on with the card it shares until it ends.
                            let shown = Set(arrangements.frame(for: state).layers.filter { $0.weight > 0 }.map(\.columns))
                            if continuing, shown == onScreen { continue }
                            continuing = false
                            if assertSharesTheRowUnderTheFingers(state, reference: grab, "\(label), step \(step)") {
                                crossfades += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(crossfades, 20, label)
                }
            }
        }
    }

    func testSettlingInTheMiddleOfTheCatalogDoesNotMoveTheRowUnderTheFingers() {
        let center = CGPoint(x: 230, y: 520)
        for (spread, columns) in [(CGFloat(0.62), 3), (1.75, 1)] {
            let run = pinch(from: 2, offsetY: 2_400, center: center, spread: spread)
            let settle = ExploreGallerySettle(
                releasing: run.tracker.state,
                referencePoint: run.tracker.referencePoint,
                velocity: .zero,
                arrangements: arrangements,
                viewport: viewport,
                spring: .standard
            )
            XCTAssertEqual(settle.columns, columns, "spread \(spread)")
            // The rest offset is on the pixel grid: a sixth of a point at most.
            XCTAssertEqual(settle.target.z, settle.start.z, accuracy: 1.0 / 6 + 1e-9, "spread \(spread)")
        }
    }

    func testASettleBringsAGridPlacedPastItsEndsBackIntoItsScrollRange() {
        let bottom = arrangements[2].contentHeight - viewport.size.height + viewport.bottomInset
        for (offsetY, center) in [(-viewport.topInset, CGPoint(x: 150, y: 600)), (bottom, CGPoint(x: 280, y: 400))] {
            let run = pinch(from: 2, offsetY: offsetY, center: center, spread: 0.62)
            let settle = ExploreGallerySettle(
                releasing: run.tracker.state,
                referencePoint: run.tracker.referencePoint,
                velocity: .zero,
                arrangements: arrangements,
                viewport: viewport,
                spring: .standard
            )
            XCTAssertEqual(settle.columns, 3)
            // The settle starts from the picture the fingers left.
            assertSamePicture(settle.state(at: 0), run.tracker.state, accuracy: 1e-6)
            let range = viewport.offsetRange(contentHeight: arrangements[3].contentHeight)
            XCTAssertTrue(range.contains(settle.restOffset.y), "offset \(offsetY)")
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
            let state = ExploreGalleryZoomState(columns: columns, pose: .rest(boundsOrigin: CGPoint(x: 0, y: 500)))
            let frame = arrangements.frame(for: state)
            XCTAssertEqual(frame.layers.map(\.columns), [columns])
            XCTAssertEqual(frame.layers.first?.opacity, 1)
            XCTAssertEqual(frame.layers.first?.pose, state.pose)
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

    private func releasedTracker(offsetY: CGFloat = 900) -> ExploreGalleryPinchTracker {
        let first = [CGPoint(x: 130, y: 430), CGPoint(x: 270, y: 590)]
        let state = restState(columns: 2, offsetY: offsetY, under: ExploreGalleryPinchTracker.reference(of: first))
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
        // In the middle of the catalog: near the top the settle holds the
        // top, and its vertical spring there does not overshoot.
        let tracker = releasedTracker(offsetY: 9_000)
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
        let frame = arrangements.frame(for: rest)
        XCTAssertEqual(frame.layers.map(\.columns), [settle.columns])
        // The last spring frame is within a quarter pixel of the rest pose.
        let last = settle.state(at: time - 1.0 / 120)
        let lastFrame = arrangements.frame(for: last)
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

    func testASettleAtTheTopNeverCarriesTheBarsPastTheirRest() {
        // The bars follow the offset at which a scroll draws the header
        // where the frame does. Near the top of the list a scroll springs
        // back to its top without passing it, so once the crossfade is over
        // and the offset has reached its rest, the search field never moves
        // away from its rest height again while the scale spring overshoots.
        let bars = ExploreGalleryViewport(
            size: viewport.size, topInset: 170, leftInset: 0, bottomInset: 83, collapsedTopInset: 116
        )
        func fieldHeight(_ offsetY: CGFloat) -> CGFloat {
            min(max(-offsetY - 116, 0), 54)
        }
        var settles = 0
        var turns = 0
        for columns in [2, 3, 4] {
            for scale: CGFloat in [0.82, 0.95, 1.06, 1.25] {
                for y: CGFloat in [260, 480, 700] {
                    for rate: CGFloat in [-4, -1, 0, 1, 4] {
                        for speed: CGFloat in [-900, 0, 900] {
                            let reference = CGPoint(x: 180, y: y)
                            let rest = ExploreGalleryPose.rest(boundsOrigin: CGPoint(x: 0, y: -170))
                            let state = ExploreGalleryZoomState(
                                columns: columns,
                                pose: .anchoring(rest.restPoint(reference), at: reference, scale: scale)
                            )
                            let settle = ExploreGallerySettle(
                                releasing: state,
                                referencePoint: reference,
                                velocity: ExploreGalleryVelocity(logWidth: rate, point: CGVector(dx: 0, dy: speed)),
                                arrangements: arrangements,
                                viewport: bars,
                                spring: .standard
                            )
                            guard settle.restOffset.y == -170 else { continue }
                            settles += 1
                            let label = "columns \(columns), scale \(scale), y \(y), rate \(rate), speed \(speed)"
                            // The field's height in each frame from the one
                            // whose offset first reaches the rest offset
                            // once the crossfade is over. (In a crossfade
                            // the header lies between two grids' tops.)
                            var offsets: [CGFloat] = []
                            var time = 0.0
                            while time < 3 {
                                let frame = arrangements.frame(for: settle.state(at: time))
                                if frame.layers.filter({ $0.weight > 0 }).count == 1 {
                                    offsets.append(frame.scrollOffsetY)
                                } else {
                                    offsets = []
                                }
                                if settle.isSettled(at: time) { break }
                                time += 1.0 / 120
                            }
                            guard !offsets.isEmpty else { continue }
                            let side = offsets[0] - settle.restOffset.y
                            guard let reached = offsets.firstIndex(where: {
                                abs($0 - settle.restOffset.y) <= 1.0 / 6 || ($0 - settle.restOffset.y) * side < 0
                            }) else { continue }
                            // From there it only comes the rest of the way.
                            let restHeight = fieldHeight(settle.restOffset.y)
                            let gaps = offsets[reached...].map { abs(fieldHeight($0) - restHeight) }
                            let turned = zip(gaps, gaps.dropFirst()).contains { $1 > $0 + 1e-9 }
                            if turned { turns += 1 }
                            XCTAssertFalse(turned, "the search field turned back after reaching rest: \(label)")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(settles, 100)
        XCTAssertEqual(turns, 0)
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
            releasing: ExploreGalleryZoomState(columns: 2, pose: .rest(boundsOrigin: CGPoint(x: 0, y: -400))),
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

    /// The navigation bar's search field collapses as the grid scrolls, so
    /// the top inset is 170 with it open and 116 with it collapsed. Between
    /// the two a scroll never rests: it goes to the nearer end.
    private let searchViewport = ExploreGalleryViewport(
        size: CGSize(width: 402, height: 874),
        topInset: 170,
        leftInset: 0,
        bottomInset: 83,
        collapsedTopInset: 116
    )

    func testARestOffsetWithTheSearchFieldPartOpenGoesToTheNearerEnd() {
        let height = arrangements[2].contentHeight
        XCTAssertEqual(searchViewport.restOffset(y: -169, contentHeight: height, displayScale: 3).y, -170)
        XCTAssertEqual(searchViewport.restOffset(y: -144, contentHeight: height, displayScale: 3).y, -170)
        XCTAssertEqual(searchViewport.restOffset(y: -140, contentHeight: height, displayScale: 3).y, -116)
        XCTAssertEqual(searchViewport.restOffset(y: -117, contentHeight: height, displayScale: 3).y, -116)
        // Outside the field's range nothing changes.
        XCTAssertEqual(searchViewport.restOffset(y: -116, contentHeight: height, displayScale: 3).y, -116)
        XCTAssertEqual(searchViewport.restOffset(y: -900, contentHeight: height, displayScale: 3).y, -170)
        XCTAssertEqual(searchViewport.restOffset(y: 40.1, contentHeight: height, displayScale: 3).y, 40)
        XCTAssertEqual(viewport.restOffset(y: -140, contentHeight: height, displayScale: 3).y, -140)
        // Content too short to collapse the field rests with it open.
        XCTAssertEqual(searchViewport.restOffset(y: -120, contentHeight: 200, displayScale: 3).y, -170)
    }

    /// The search field's span comes from frames converted between views:
    /// a hair off the pixel grid must not move the rest offset by a pixel.
    func testARestOffsetTakesInsetsAHairOffThePixelGridOnIt() {
        let height = arrangements[2].contentHeight
        for hair in [CGFloat(-1e-5), -1e-9, 1e-9, 1e-5] {
            let landscape = ExploreGalleryViewport(
                size: CGSize(width: 750, height: 402),
                topInset: 132 + hair,
                leftInset: 0,
                bottomInset: 96,
                collapsedTopInset: 78 + hair
            )
            XCTAssertEqual(landscape.restOffset(y: -900, contentHeight: height, displayScale: 3).y, -132)
            XCTAssertEqual(landscape.restOffset(y: -131.8, contentHeight: height, displayScale: 3).y, -132)
            XCTAssertEqual(landscape.restOffset(y: -110, contentHeight: height, displayScale: 3).y, -132)
            XCTAssertEqual(landscape.restOffset(y: -100, contentHeight: height, displayScale: 3).y, -78)
            XCTAssertEqual(landscape.restOffset(y: -78.1, contentHeight: height, displayScale: 3).y, -78)
        }
    }

    func testAGlideThatStopsWithTheSearchFieldPartOpenSpringsToTheNearerEnd() {
        let reference = CGPoint(x: 200, y: 500)
        let settle = ExploreGallerySettle(
            releasing: restState(columns: 3, offsetY: 200, under: reference),
            referencePoint: reference,
            // Its projection ends with the field part open, short of the
            // top: a glide past the top would bounce off it instead.
            velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: 700)),
            arrangements: arrangements,
            viewport: searchViewport,
            spring: .standard,
            glides: true
        )
        guard let stop = (1...720).map({ Double($0) / 120 }).first(where: { settle.glideHasStopped(at: $0) }) else {
            return XCTFail("the glide never stopped")
        }
        let stoppedAt = arrangements.frame(for: settle.state(at: stop)).scrollOffsetY
        XCTAssertGreaterThan(stoppedAt, -170, "the glide stops with the field part open")
        XCTAssertLessThan(stoppedAt, -116, "the glide stops with the field part open")
        let stopped = settle.stopped(at: stop, viewport: searchViewport)
        XCTAssertEqual(stopped.restOffset.y, stoppedAt - -170 < -116 - stoppedAt ? -170 : -116)
        // It starts where the glide is, without a jump, and the same
        // viewport never moves its target again.
        assertSamePicture(stopped.state(at: 0), settle.state(at: stop), accuracy: 1e-7)
        XCTAssertNil(stopped.retargeted(to: searchViewport, at: 0.05))
        guard let end = (1...600).map({ Double($0) / 120 }).first(where: { stopped.isSettled(at: $0) }) else {
            return XCTFail("the spring to the nearer end never settled")
        }
        XCTAssertEqual(arrangements.frame(for: stopped.state(at: end)).scrollOffsetY, stopped.restOffset.y, accuracy: 1.0 / 6)
    }

    func testAZoomFrameScrollsToWhereItDrawsTheHeader() {
        // At rest, the offset of the rest layout itself.
        for offset in [CGFloat(-170), -116, 0, 1_234.333_333_333_333_3] {
            let frame = arrangements.frame(for: restState(columns: 3, offsetY: offset, under: .zero))
            XCTAssertEqual(frame.scrollOffsetY, offset, accuracy: 1e-9)
        }
        // A pinch moves it with the header: continuous from the rest
        // offset, frame to frame.
        let states = pinch(from: 2, offsetY: -170, center: CGPoint(x: 201, y: 480), spread: 1.6, steps: 30).states
        var previous: CGFloat = -170
        for state in states {
            let offset = arrangements.frame(for: state).scrollOffsetY
            XCTAssertLessThan(abs(offset - previous), 40)
            previous = offset
        }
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
        // Fingers that stop send no touches: a lift after a still moment
        // does not fling with the speed from before it.
        XCTAssertEqual(tracker.releaseVelocity(at: 0.6 + 1.5 / 120).point.dy, 600, accuracy: 1e-6)
        XCTAssertEqual(tracker.releaseVelocity(at: 0.6 + 0.05), .zero, "held still before lifting")
        let fading = tracker.releaseVelocity(at: 0.6 + 2.5 / 120).point.dy
        XCTAssertGreaterThan(fading, 0)
        XCTAssertLessThan(fading, 600)
    }

    func testFingersThatSlowBeforeTheyLiftReleaseAtTheirLastSpeed() {
        let first = [CGPoint(x: 150, y: 450), CGPoint(x: 250, y: 550)]
        let state = restState(columns: 3, offsetY: 400, under: ExploreGalleryPinchTracker.reference(of: first))
        for rate in [120.0, 60.0] {
            var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
            // 600 pt/s down, then two touch intervals at 150 pt/s.
            var dy: CGFloat = 0
            for step in 1...12 {
                dy += CGFloat((step <= 10 ? 600 : 150) / rate)
                tracker.update(
                    touches: first.map { CGPoint(x: $0.x, y: $0.y + dy) },
                    time: Double(step) / rate,
                    arrangements: arrangements
                )
            }
            XCTAssertEqual(tracker.releaseVelocity(at: 12 / rate).point.dy, 150, accuracy: 1e-6, "\(rate) Hz")
        }
    }

    // MARK: Touch-count changes

    func testLiftingOneFingerMovesNothingAndTheOtherFingerScrolls() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 2, offsetY: 200, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let pinched = [CGPoint(x: 120, y: 380), CGPoint(x: 290, y: 545)]
        let before = tracker.update(touches: pinched, time: 0.05, arrangements: arrangements)
        // The first finger lifts; the second has not moved. The pinch is
        // released under it (expressed on the arrangement it settles in).
        var lifted = tracker
        let after = lifted.update(touches: [pinched[1]], time: 0.06, arrangements: arrangements)
        assertSamePicture(after, before, accuracy: 1e-7)
        // Then the finger moves: only its vertical motion moves the content
        // under it; across, the zoom settles whatever the finger does.
        let content = after.pose.restPoint(pinched[1])
        let moved = CGPoint(x: pinched[1].x - 30, y: pinched[1].y + 70)
        var straight = lifted
        let panned = lifted.update(touches: [moved], time: 0.08, arrangements: arrangements)
        let down = straight.update(
            touches: [CGPoint(x: pinched[1].x, y: moved.y)], time: 0.08, arrangements: arrangements
        )
        XCTAssertEqual(panned.pose.viewportPoint(content).y, moved.y, accuracy: 1e-9)
        assertSamePicture(panned, down, accuracy: 1e-9)
    }

    func testAFingerLiftedWhileTheOtherMovesHoldsTheMovingFingersHeight() {
        let first = [CGPoint(x: 140, y: 400), CGPoint(x: 260, y: 520)]
        let state = restState(columns: 4, offsetY: 900, under: ExploreGalleryPinchTracker.reference(of: first))
        var tracker = ExploreGalleryPinchTracker(state: state, touches: first, time: 0, arrangements: arrangements)
        let before = tracker.update(touches: first, time: 0.01, arrangements: arrangements)
        let content = before.pose.restPoint(first[1])
        let moved = CGPoint(x: 262, y: 530)
        let after = tracker.update(touches: [moved], time: 0.02, arrangements: arrangements)
        assertEqual(after.pose.viewportPoint(content), CGPoint(x: first[1].x, y: moved.y))
        XCTAssertEqual(after.pose.scale, before.pose.scale, accuracy: 1e-12)
    }

    func testOneFingerScrollsTheGridOnlyUpAndDown() {
        // Like the Photos grid, the gallery never moves across under one
        // finger: not when a finger grabs a settle, not when it is the
        // finger left of a pinch, and not in the glide it flicks.
        let landing = CGPoint(x: 200, y: 600)
        let state = restState(columns: 3, offsetY: 1_200, under: landing)
        var tracker = ExploreGalleryPinchTracker(
            state: state, touches: [landing], time: 0, arrangements: arrangements
        )
        let content = tracker.state.pose.restPoint(landing)
        var drag: [CGPoint] = []
        for step in 1...12 {
            let t = CGFloat(step)
            // Mostly sideways, then a flick up and to the right.
            drag.append(CGPoint(x: 200 + 14 * t, y: 600 - (step > 8 ? 60 * (t - 8) : 2 * t)))
        }
        for (index, point) in drag.enumerated() {
            let shown = tracker.update(touches: [point], time: Double(index + 1) / 120, arrangements: arrangements)
            XCTAssertEqual(shown.pose.scale, 1, accuracy: 1e-12)
            assertEqual(shown.pose.viewportPoint(content), CGPoint(x: landing.x, y: point.y), accuracy: 1e-9)
            XCTAssertEqual(shown.pose.translation.x, state.pose.translation.x, accuracy: 1e-9)
        }
        let velocity = tracker.releaseVelocity(at: Double(drag.count) / 120)
        XCTAssertEqual(velocity.point.dx, 0, accuracy: 1e-9)
        XCTAssertLessThan(velocity.point.dy, -1_000)
        // The flick glides up and down only, and rests at the rest offset's x.
        let settle = ExploreGallerySettle(
            releasing: tracker.state,
            referencePoint: tracker.referencePoint,
            velocity: velocity,
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard,
            glides: true
        )
        XCTAssertTrue(settle.glides)
        XCTAssertEqual(settle.restOffset.x, -viewport.leftInset)
        for step in 0...600 {
            let components = settle.components(at: Double(step) / 120)
            XCTAssertEqual(components.value.y, Double(landing.x), accuracy: 1e-9)
            XCTAssertEqual(components.velocity.y, 0, accuracy: 1e-9)
        }
        // The bars glide with it, as a scroll's do: at the finger's speed,
        // slowing at the glide's pace, to the rest offset without passing it.
        let offset = arrangements.frame(for: tracker.state).pictureOffsetY
        let bars = ExploreGalleryBarsMotion(
            from: offset, velocity: -velocity.point.dy, to: settle.restOffset.y, spring: settle.verticalSpring
        )
        XCTAssertEqual(bars.speed(at: 0), -velocity.point.dy, accuracy: 1e-6)
        var previous = bars.offset(at: 0)
        for step in 1...600 {
            let next = bars.offset(at: Double(step) / 120)
            XCTAssertGreaterThanOrEqual(next - previous, -1e-9)
            XCTAssertLessThanOrEqual(next, settle.restOffset.y + 1e-9)
            previous = next
        }
        XCTAssertTrue(bars.isSettled(at: 10, displayScale: 3))
    }

    /// A settle released in the middle of a pinch: part way between two
    /// arrangements, off to one side.
    private func releasedSettle(offsetY: CGFloat = 2_400) -> ExploreGallerySettle {
        let run = pinch(from: 2, offsetY: offsetY, center: CGPoint(x: 160, y: 420), spread: 0.7)
        return ExploreGallerySettle(
            releasing: run.tracker.state,
            referencePoint: run.tracker.referencePoint,
            velocity: ExploreGalleryVelocity(logWidth: -0.6, point: CGVector(dx: 80, dy: 0)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
    }

    func testAFingerThatGrabsASettleScrollsWhileTheZoomSettlesUnderIt() {
        // A finger that lands on a settle takes only its height: the scale
        // and the position across go on springing to rest from where they
        // were, at the speed they had, as if no finger had landed, and
        // whatever the finger does across.
        let settle = releasedSettle()
        let grabTime = 0.08
        let finger = CGPoint(x: 220, y: 560)
        func run(_ path: (Int) -> CGPoint) -> [ExploreGalleryZoomState] {
            var tracker = ExploreGalleryPinchTracker(
                state: settle.state(at: grabTime), touches: [finger], time: 0, arrangements: arrangements,
                viewport: viewport, spring: .standard, settle: (settle, 0), clock: grabTime
            )
            XCTAssertEqual(tracker.warming, [settle.columns])
            var states = [tracker.state]
            for step in 1...240 {
                let clock = grabTime + Double(step) / 120
                states.append(tracker.update(
                    touches: [path(step)], time: Double(step) / 120, arrangements: arrangements, clock: clock
                ))
            }
            return states
        }
        let still = run { _ in finger }
        let across = run { step in CGPoint(x: finger.x + 2 * CGFloat(step) * sin(CGFloat(step) / 9), y: finger.y) }
        let down = run { step in CGPoint(x: finger.x - CGFloat(step), y: finger.y + CGFloat(step) / 2) }
        // Landing moves nothing.
        assertSamePicture(still[0], settle.state(at: grabTime), accuracy: 1e-7)
        for (step, state) in still.enumerated() {
            let clock = grabTime + Double(step) / 120
            let components = settle.components(at: clock).value
            // The scale and the position across are the settle's own, until
            // they are within a quarter pixel of rest: then rest exactly.
            XCTAssertEqual(Double(log(state.pose.scale)), components.x, accuracy: 1e-4, "step \(step)")
            XCTAssertEqual(
                Double(state.pose.viewportPoint(settle.anchor).x), components.y, accuracy: 1.0 / 12, "step \(step)"
            )
            if step < 30 {
                XCTAssertEqual(Double(log(state.pose.scale)), components.x, accuracy: 1e-9, "step \(step)")
                XCTAssertEqual(
                    Double(state.pose.viewportPoint(settle.anchor).x), components.y, accuracy: 1e-7, "step \(step)"
                )
            }
            // Moving the finger across changes nothing.
            assertSamePicture(across[step], state, accuracy: 1e-9)
            // Moving it down moves the grid down with it, and nothing else.
            XCTAssertEqual(down[step].pose.scale, state.pose.scale, accuracy: 1e-12)
            XCTAssertEqual(down[step].pose.translation.x, state.pose.translation.x, accuracy: 1e-9)
        }
        // The content under the finger stays at its height under it.
        let held = still[0].pose.restPoint(finger)
        for (step, state) in down.enumerated() {
            let y = finger.y + CGFloat(step) / 2
            XCTAssertEqual(
                arrangements.pose(of: settle.columns, in: state).viewportPoint(held).y,
                arrangements.pose(of: settle.columns, in: still[0]).viewportPoint(held).y + (y - finger.y),
                accuracy: 1e-7, "step \(step)"
            )
        }
        // Two seconds on, the zoom is at rest: rest scale, rest position across.
        let rest = settle.restState.pose
        XCTAssertEqual(still.last!.pose.scale, rest.scale, accuracy: 1e-12)
        XCTAssertEqual(still.last!.pose.translation.x, rest.translation.x, accuracy: 1e-9)
    }

    func testAFingerReleasedFromASettleCarriesTheZoomOnWithoutAJump() {
        // Lifted while the zoom still settles under it, the finger hands a
        // settle that starts where its last frame was, with the scale and
        // the position across at the speed they had, and rests where the
        // grabbed settle would have.
        let settle = releasedSettle()
        var tracker = ExploreGalleryPinchTracker(
            state: settle.state(at: 0.05), touches: [CGPoint(x: 200, y: 500)], time: 0,
            arrangements: arrangements, viewport: viewport, spring: .standard, settle: (settle, 0), clock: 0.05
        )
        for step in 1...6 {
            tracker.update(
                touches: [CGPoint(x: 200, y: 500 - 3 * CGFloat(step))], time: Double(step) / 120,
                arrangements: arrangements, clock: 0.05 + Double(step) / 120
            )
        }
        let clock = 0.05 + 7.0 / 120
        let release = tracker.release(at: 7.0 / 120, clock: clock, arrangements: arrangements)
        XCTAssertEqual(release.columns, settle.columns)
        let next = ExploreGallerySettle(
            releasing: release.state,
            referencePoint: release.referencePoint,
            velocity: release.velocity,
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard,
            columns: release.columns,
            glides: true
        )
        assertSamePicture(next.state(at: 0), release.state, accuracy: 1e-6)
        let before = settle.components(at: clock)
        let after = next.components(at: 0)
        XCTAssertEqual(after.velocity.x, before.velocity.x, accuracy: 1e-9)
        XCTAssertEqual(after.velocity.y, before.velocity.y, accuracy: 1e-6)
        XCTAssertEqual(next.restState.pose.scale, settle.restState.pose.scale, accuracy: 1e-12)
        XCTAssertEqual(next.restState.pose.translation.x, settle.restState.pose.translation.x, accuracy: 1e-9)
    }

    func testOneFingerPastAnEndPullsAgainstUIScrollViewsRubberBand() {
        // At the top of the list a finger that pulls the grid down moves it
        // by UIScrollView's rubber band past the top: (1 - 1 / (x * 0.55 /
        // d + 1)) * d for a pull of x past it, d the viewport's height. The
        // pull grows the band ever more slowly, never past d, and coming
        // back undoes it exactly.
        let finger = CGPoint(x: 200, y: 300)
        let state = restState(columns: 3, offsetY: -viewport.topInset, under: finger)
        var tracker = ExploreGalleryPinchTracker(
            state: state, touches: [finger], time: 0, arrangements: arrangements, viewport: viewport, clock: 0
        )
        let held = tracker.state.pose.restPoint(finger)
        let d = viewport.size.height
        var previous: CGFloat = 0
        var bands: [CGFloat] = []
        for step in 1...60 {
            let pull = CGFloat(step) * 10
            let point = CGPoint(x: finger.x, y: finger.y + pull)
            let shown = tracker.update(
                touches: [point], time: Double(step) / 120, arrangements: arrangements, clock: Double(step) / 120
            )
            let moved = shown.pose.viewportPoint(held).y - finger.y
            XCTAssertEqual(moved, (1 - 1 / (pull * 0.55 / d + 1)) * d, accuracy: 1e-7, "pull \(pull)")
            XCTAssertEqual(tracker.scrollBand, pull - moved, accuracy: 1e-7)
            XCTAssertEqual(tracker.scrollOffset!, -viewport.topInset - moved, accuracy: 1e-7)
            XCTAssertGreaterThan(moved, previous)
            XCTAssertLessThan(moved - previous, 10 + 1e-9)
            previous = moved
            bands.append(moved)
        }
        // Back the way it came.
        for step in (0..<60).reversed() {
            let pull = CGFloat(step) * 10
            let shown = tracker.update(
                touches: [CGPoint(x: finger.x, y: finger.y + pull)], time: Double(120 - step) / 120,
                arrangements: arrangements, clock: Double(120 - step) / 120
            )
            let moved = shown.pose.viewportPoint(held).y - finger.y
            XCTAssertEqual(moved, step == 0 ? 0 : bands[step - 1], accuracy: 1e-7, "pull \(pull)")
        }
        // Inside the range the finger moves the grid one to one.
        let up = tracker.update(
            touches: [CGPoint(x: finger.x, y: finger.y - 200)], time: 2, arrangements: arrangements, clock: 2
        )
        XCTAssertEqual(up.pose.viewportPoint(held).y, finger.y - 200, accuracy: 1e-7)
        XCTAssertEqual(tracker.scrollBand, 0, accuracy: 1e-9)
        // A finger that takes the grid while it is past the end moves nothing.
        var pulled = ExploreGalleryPinchTracker(
            state: state, touches: [finger], time: 0, arrangements: arrangements, viewport: viewport, clock: 0
        )
        let banded = pulled.update(
            touches: [CGPoint(x: finger.x, y: finger.y + 300)], time: 0.1, arrangements: arrangements, clock: 0.1
        )
        let retaken = ExploreGalleryPinchTracker(
            state: banded, touches: [CGPoint(x: 100, y: 700)], time: 0.2, arrangements: arrangements,
            viewport: viewport, clock: 0.2
        )
        assertSamePicture(retaken.state, banded, accuracy: 1e-6)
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

    func testFingersThatLiftLandAndLiftInOneFrameMoveNothing() {
        // In one display frame a finger of a pinch lifts, another lands and
        // lifts again (staggered fingers do this): the picture does not move,
        // and the finger that stayed down scrolls on from it.
        let first = [CGPoint(x: 120, y: 400), CGPoint(x: 280, y: 560)]
        let state = restState(columns: 3, offsetY: 0, under: ExploreGalleryPinchTracker.reference(of: first))
        for clocked in [false, true] {
            var tracker = ExploreGalleryPinchTracker(
                state: state, touches: first, time: 0, arrangements: arrangements, viewport: viewport,
                clock: clocked ? 0 : nil
            )
            var touches = first
            for step in 1...24 {
                let t = CGFloat(step)
                touches = [CGPoint(x: 120 + 3 * t, y: 400 + 3 * t), CGPoint(x: 280 - 2 * t, y: 560 - 2 * t)]
                tracker.update(
                    touches: touches, time: Double(step) / 120, arrangements: arrangements,
                    clock: clocked ? Double(step) / 120 : nil
                )
            }
            let before = tracker.state
            let staying = touches[0]
            let time = 25.0 / 120
            let clock = clocked ? time : nil
            for change in [[staying], [staying, CGPoint(x: 160, y: 380)], [staying]] {
                let shown = tracker.update(touches: change, time: time, arrangements: arrangements, clock: clock)
                assertSamePicture(shown, before, accuracy: 1e-6)
            }
            let moved = CGPoint(x: staying.x + 2, y: staying.y + 1.5)
            let after = tracker.update(touches: [moved], time: time + 0.004, arrangements: arrangements, clock: clock)
            let content = arrangements.pose(of: after.columns, in: before).restPoint(staying)
            XCTAssertEqual(
                arrangements.pose(of: after.columns, in: after).viewportPoint(content).y,
                moved.y - tracker.scrollBand, accuracy: 1e-6, "clocked \(clocked)"
            )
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
            touches: swapped, time: 0.03, arrangements: arrangements,
            replacingTouches: true
        )
        XCTAssertEqual(after.pose.scale, before.pose.scale, accuracy: 1e-12)
        assertEqual(after.pose.translation, before.pose.translation, accuracy: 1e-9)
        // The new pair pinches from its own distance about its own centroid.
        var followed = FollowedContent()
        _ = followed.follow(after, points: swapped, arrangements: arrangements)
        // 1.2 times as far apart about the centroid (110, 545), no twist.
        let spread = [CGPoint(x: 134, y: 359), CGPoint(x: 86, y: 731)]
        let pinchedAgain = tracker.update(touches: spread, time: 0.05, arrangements: arrangements)
        let shown = followed.follow(pinchedAgain, points: spread, arrangements: arrangements)
        XCTAssertFalse(shown.isEmpty)
        for (columns, points) in shown {
            for (point, touch) in zip(points, spread) {
                assertEqual(point, touch, accuracy: 1e-9, "columns \(columns)")
            }
        }
    }

    // MARK: One-finger glide

    func testAOneFingerReleaseGlidesLikeAScrollView() {
        let reference = CGPoint(x: 200, y: 500)
        let tau = ExploreGallerySettle.glideTimeConstant
        let settle = ExploreGallerySettle(
            releasing: restState(columns: 3, offsetY: 3_000, under: reference),
            referencePoint: reference,
            velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: -1_200)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard,
            glides: true
        )
        XCTAssertEqual(settle.columns, 3)
        XCTAssertEqual(settle.restOffset.y, 3_000 + 1_200 * tau, accuracy: 1.0 / 6 + 1e-9)
        let omega = settle.verticalSpring.angularFrequency
        XCTAssertEqual(omega, 1 / tau, accuracy: 0.01 / tau)
        let distance = settle.start.z - settle.target.z
        XCTAssertEqual(settle.components(at: 0).velocity.z, -1_200, accuracy: 1e-9)
        // An exponential slowdown that ends on the target without passing it.
        for step in 0...480 {
            let time = Double(step) / 120
            let value = settle.components(at: time).value.z
            XCTAssertEqual(value, settle.target.z + distance * exp(-omega * time), accuracy: 1e-6)
        }
        XCTAssertTrue(settle.isSettled(at: 6))
        XCTAssertEqual(settle.state(at: 6), settle.restState)

        // A slow release does not glide.
        let slow = ExploreGallerySettle(
            releasing: restState(columns: 3, offsetY: 3_000, under: reference),
            referencePoint: reference,
            velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: -40)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard,
            glides: true
        )
        XCTAssertEqual(slow.restOffset.y, 3_000)
    }

    func testAGlideStopsWhereItIsOnceItSlowsToACrawl() {
        let reference = CGPoint(x: 200, y: 500)
        let settle = ExploreGallerySettle(
            releasing: restState(columns: 3, offsetY: 3_000, under: reference),
            referencePoint: reference,
            velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: -1_200)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard,
            glides: true
        )
        guard let stop = (1...720).map({ Double($0) / 120 }).first(where: { settle.glideHasStopped(at: $0) }) else {
            return XCTFail("the glide never stopped")
        }
        // As a scroll view: once it is slower than the stop speed, which
        // for 1,200 pt/s comes about two seconds before the exponential
        // tail would reach a quarter pixel.
        XCTAssertLessThan(abs(settle.components(at: stop).velocity.z), ExploreGallerySettle.glideStopSpeed)
        XCTAssertGreaterThanOrEqual(
            abs(settle.components(at: stop - 1.0 / 120).velocity.z), ExploreGallerySettle.glideStopSpeed
        )
        XCTAssertFalse(settle.isSettled(at: stop))
        XCTAssertLessThan(stop, 2.5)
        // It rests where it is, on the pixel grid: half a pixel from the
        // frame drawn at that time.
        let stopped = settle.stopped(at: stop, viewport: viewport)
        XCTAssertEqual((stopped.restOffset.y * 3).rounded(), stopped.restOffset.y * 3, accuracy: 1e-9)
        let drawn = settle.anchorPoint(at: stop)
        let rest = stopped.restState.pose.viewportPoint(stopped.anchor)
        XCTAssertEqual(rest.y, drawn.y, accuracy: 1.0 / 6 + 1e-9)
        XCTAssertEqual(rest.x, drawn.x, accuracy: 1.0 / 12 + 1e-9)
        // A pinch's own spring never stops early.
        let pinch = ExploreGallerySettle(
            releasing: restState(columns: 3, offsetY: 3_000, under: reference),
            referencePoint: reference,
            velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: -1_200)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
        XCTAssertFalse((0...720).contains { pinch.glideHasStopped(at: Double($0) / 120) })
    }

    func testASettleProgressesFromItsStartToItsRest() {
        let run = pinch(from: 2, offsetY: 2_400, center: CGPoint(x: 230, y: 520), spread: 0.62)
        let settle = ExploreGallerySettle(
            releasing: run.tracker.state,
            referencePoint: run.tracker.referencePoint,
            velocity: ExploreGalleryVelocity(logWidth: -1.5, point: CGVector(dx: 40, dy: -30)),
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
        XCTAssertEqual(settle.progress(at: 0), 0, accuracy: 1e-12)
        XCTAssertEqual(settle.progress(at: 3), 1, accuracy: 1e-6)
        for step in 0...360 {
            let progress = settle.progress(at: Double(step) / 120)
            XCTAssertGreaterThanOrEqual(progress, 0)
            XCTAssertLessThanOrEqual(progress, 1)
        }
    }

    func testAGlidePastTheEndBouncesOffItAsAScrollViewDoes() {
        // A flick whose glide would run past an end slows down as any glide
        // does until it reaches the end, runs past it by the speed it has
        // left and comes back to rest on it, once, without swinging back
        // and forth. With Reduce Motion it stops at the end.
        let reference = CGPoint(x: 200, y: 500)
        let height = arrangements[3].contentHeight
        let maximum = viewport.offsetRange(contentHeight: height).upperBound
        for spring in [ExploreGallerySpring.standard, .reducedMotion] {
            for (offsetY, speed) in [(maximum - 100, CGFloat(-3_000)), (-viewport.topInset + 60, 2_500)] {
                let label = "speed \(speed), damping \(spring.dampingRatio)"
                let settle = ExploreGallerySettle(
                    releasing: restState(columns: 3, offsetY: offsetY, under: reference),
                    referencePoint: reference,
                    velocity: ExploreGalleryVelocity(logWidth: 0, point: CGVector(dx: 0, dy: speed)),
                    arrangements: arrangements,
                    viewport: viewport,
                    spring: spring,
                    glides: true
                )
                XCTAssertEqual(
                    settle.restOffset.y, speed < 0 ? (maximum * 3).rounded(.down) / 3 : -viewport.topInset, label
                )
                XCTAssertEqual(settle.bounces, spring.dampingRatio < 1, label)
                if settle.bounces {
                    XCTAssertFalse((0...480).contains { settle.glideHasStopped(at: Double($0) / 120) }, label)
                }
                let initial = settle.start.z - settle.target.z
                XCTAssertEqual(settle.components(at: 0).velocity.z, Double(speed), accuracy: 1e-9, label)
                var past = 0.0
                var crossings = 0
                var previous = initial
                for step in 1...480 {
                    let components = settle.components(at: Double(step) / 120)
                    let error = components.value.z - settle.target.z
                    past = max(past, -error * initial.sign.multiplier)
                    if (error < -1e-9 && previous > 1e-9) || (error > 1e-9 && previous < -1e-9) {
                        crossings += 1
                    }
                    if abs(error) > 1e-9 {
                        previous = error
                    }
                }
                if settle.bounces {
                    // Past the end and back, once, by a fraction of a screen.
                    XCTAssertEqual(crossings, 1, label)
                    XCTAssertGreaterThan(past, 10, label)
                    XCTAssertLessThan(past, Double(viewport.size.height) / 3, label)
                } else {
                    XCTAssertLessThanOrEqual(past, 1e-9, label)
                }
                XCTAssertTrue(settle.isSettled(at: 4), label)
                XCTAssertEqual(settle.state(at: 4), settle.restState, label)
            }
        }
        // The glide is continuous where it reaches the end.
        let omega = ExploreGallerySpring.standard.angularFrequency
        let tau = ExploreGallerySettle.glideTimeConstant
        let left = 1 + 300.0 / (-1_500 * tau)
        let reach = -tau * log(left)
        let before = ExploreGallerySettle.glide(x0: 300, v0: -1_500, omega: omega, time: reach - 1e-9)
        let after = ExploreGallerySettle.glide(x0: 300, v0: -1_500, omega: omega, time: reach + 1e-9)
        XCTAssertEqual(before.value, 0, accuracy: 1e-5)
        XCTAssertEqual(after.value, 0, accuracy: 1e-5)
        XCTAssertEqual(before.velocity, after.velocity, accuracy: 1e-3)
        XCTAssertEqual(after.velocity, -1_500 * left, accuracy: 1e-3)
    }

    // MARK: Building ahead

    func testTheArrangementsEitherSideAreBuiltAhead() {
        let center = CGPoint(x: 200, y: 500)
        let start = ExploreGalleryPinchTracker(
            state: restState(columns: 2, offsetY: 1_000, under: center),
            touches: [CGPoint(x: 130, y: 500), CGPoint(x: 270, y: 500)],
            time: 0,
            arrangements: arrangements
        )
        XCTAssertEqual(start.warming, [1, 3], "from the first frame")
        XCTAssertNotNil(start.state.placements[1])
        XCTAssertNotNil(start.state.placements[3])
        for spread: CGFloat in [0.9, 1.1] {
            let moved = pinch(from: 2, offsetY: 1_000, center: center, spread: spread)
            XCTAssertEqual(moved.tracker.warming, [1, 3], "spread \(spread)")
            let frame = arrangements.frame(for: moved.tracker.state, warming: moved.tracker.warming)
            for columns in [1, 3] {
                XCTAssertNotNil(moved.tracker.state.placements[columns])
                XCTAssertEqual(frame.layers.first { $0.columns == columns }?.weight, 0)
                XCTAssertEqual(frame.layers.first { $0.columns == columns }?.opacity, 0)
            }
        }
        // Past the middle of the next crossfade, slowly: the ones either side
        // of it.
        let further = pinch(from: 2, offsetY: 1_000, center: center, spread: 0.62, steps: 160)
        XCTAssertEqual(arrangements.nearestColumns(toLogWidth: arrangements.effectiveLogWidth(further.tracker.state)), 3)
        XCTAssertEqual(further.tracker.warming, [2, 4])
        let edge = pinch(from: 5, offsetY: 1_000, center: center, spread: 0.9, steps: 4)
        XCTAssertEqual(edge.tracker.warming, [4], "nothing past five columns")
    }

    /// A pinch fast enough to settle past the next arrangement builds ahead
    /// the one it would settle in and every one before it, each placed from
    /// its neighbour, so every crossfade on the way shares the card under
    /// the fingers.
    func testAFastPinchBuildsAheadEveryArrangementUpToTheOneItWouldSettleIn() {
        let center = CGPoint(x: 200, y: 500)
        let steps = 6
        let fast = pinch(from: 2, offsetY: 1_000, center: center, spread: 0.75, steps: steps)
        let x = arrangements.effectiveLogWidth(fast.tracker.state)
        let nearest = arrangements.nearestColumns(toLogWidth: x)
        let velocity = fast.tracker.releaseVelocity(at: Double(steps) / 120)
        let target = arrangements.settleColumns(
            logWidth: x + ExploreGalleryArrangements.releaseProjection * velocity.logWidth,
            velocity: velocity.logWidth
        )
        XCTAssertGreaterThan(target, nearest + 1, "fast enough to reach past the next arrangement")
        XCTAssertTrue(Set((nearest + 1)...target).isSubset(of: fast.tracker.warming), "\(fast.tracker.warming)")
        let state = fast.tracker.state
        for columns in (nearest + 2)...target {
            XCTAssertEqual(state.links[columns]?.partner, columns - 1, "\(columns) joins from its neighbour")
        }
        let slow = pinch(from: 2, offsetY: 1_000, center: center, spread: 0.75)
        XCTAssertEqual(slow.tracker.warming, arrangements.neighbours(of: 3), "a slow pinch builds only the neighbours")
    }

    @MainActor
    func testCellsAreBuiltAheadAFewPerFrame() {
        final class Source: ExploreGalleryLayoutMetricsSource {
            let metrics: ExploreGalleryGridMetrics
            init(metrics: ExploreGalleryGridMetrics) {
                self.metrics = metrics
            }

            func galleryLayoutMetrics(for collectionView: UICollectionView) -> ExploreGalleryGridMetrics {
                metrics
            }

            func galleryLayoutRestColumns(for arrangements: ExploreGalleryArrangements) -> Int { 2 }
        }
        let source = Source(metrics: metrics())
        let layout = ExploreGalleryLayout()
        layout.metricsSource = source
        let view = UICollectionView(frame: CGRect(origin: .zero, size: viewport.size), collectionViewLayout: layout)
        view.contentOffset = CGPoint(x: 0, y: 1_000)
        layout.prepareMetricsIfNeeded()
        let state = arrangements.aligned(
            restState(columns: 2, offsetY: 1_000, under: CGPoint(x: 200, y: 500)),
            reference: CGPoint(x: 200, y: 500), warming: [4]
        )
        let rect = view.bounds
        let screen = CGRect(origin: .zero, size: viewport.size)
        let overscan = ExploreGalleryLayout.overscan
        let reach = screen.insetBy(dx: -screen.width * overscan, dy: -screen.height * overscan)
        func items(_ columns: Int, in region: CGRect) -> Set<Int> {
            Set(arrangements[columns].items(in: arrangements.pose(of: columns, in: state).restRect(region)))
        }
        let onScreen = items(4, in: screen)
        let drawnOnScreen = items(2, in: screen)
        // Everything within reach of both, but the cards the drawn one shows.
        let total = items(4, in: reach).count + items(2, in: reach).subtracting(drawnOnScreen).count
        let budget = ExploreGalleryLayout.warmingBudget
        XCTAssertGreaterThan(onScreen.count, budget)
        var counts: [Int] = []
        for _ in 0..<(total / budget + 2) {
            layout.setZoomFrame(arrangements.frame(for: state, warming: [4]))
            _ = layout.layoutAttributesForElements(in: rect)
            counts.append(layout.aheadItems.values.map(\.count).reduce(0, +))
        }
        XCTAssertEqual(counts.first, budget)
        for (previous, next) in zip(counts, counts.dropFirst()) {
            XCTAssertLessThanOrEqual(next - previous, budget)
        }
        XCTAssertEqual(counts.last, total, "every card within reach is built in the end")
        let attributes = layout.layoutAttributesForElements(in: rect) ?? []
        // The arrangement the fingers draw gets every card on screen at once;
        // the ones built ahead wait, transparent, in the middle of the screen.
        let drawn = attributes.filter {
            $0.representedElementCategory == .cell && $0.alpha > 0
        }
        XCTAssertEqual(Set(drawn.map(\.indexPath)), Set(drawnOnScreen.map {
            IndexPath(item: $0, section: ExploreGalleryLayout.section(forColumns: 2))
        }))
        let ahead = attributes.filter { $0.representedElementCategory == .cell && $0.alpha == 0 }
        XCTAssertEqual(ahead.count, total)
        XCTAssertEqual(Set(ahead.map(\.indexPath)).count, ahead.count, "each item once")
        for attributes in ahead {
            XCTAssertEqual(attributes.center.x, rect.midX, accuracy: 1e-6)
            XCTAssertEqual(attributes.center.y, rect.midY, accuracy: 1e-6)
            XCTAssertFalse(attributes.isHidden, "a hidden item gets no cell")
        }

        // A zoom that moves fast toward the arrangement builds the cards it
        // shows a frame before it fades in. (New metrics: nothing built.)
        layout.setZoomFrame(nil)
        layout.invalidateMetrics()
        layout.prepareMetricsIfNeeded()
        XCTAssertTrue(layout.aheadItems.isEmpty)
        let still = arrangements.frame(for: state, warming: [4])
        var fast: [Int] = []
        for lead: CGFloat in [0.03, 0.02, 0.01] {
            let layers = still.layers.map {
                ExploreGalleryZoomLayer(
                    columns: $0.columns, pose: $0.pose, weight: $0.weight, opacity: $0.opacity,
                    lead: $0.weight > 0 ? 0 : lead
                )
            }
            layout.setZoomFrame(ExploreGalleryZoomFrame(
                layers: layers,
                headerViewportY: still.headerViewportY,
                contentHeight: still.contentHeight
            ))
            fast.append(layout.aheadItems[4]?.intersection(onScreen).count ?? 0)
        }
        let limit = ExploreGalleryLayout.warmingLimit
        XCTAssertLessThanOrEqual(onScreen.count, budget + 2 * limit)
        XCTAssertEqual(fast, [budget, min(onScreen.count, budget + limit), onScreen.count])
    }

    /// A layout in a collection view the size of the test viewport,
    /// scrolled to `offsetY`, with the test metrics and 2 columns at rest.
    @MainActor
    private func makeLayout(offsetY: CGFloat) -> (layout: ExploreGalleryLayout, view: UICollectionView, source: AnyObject) {
        final class Source: ExploreGalleryLayoutMetricsSource {
            let metrics: ExploreGalleryGridMetrics
            init(metrics: ExploreGalleryGridMetrics) {
                self.metrics = metrics
            }

            func galleryLayoutMetrics(for collectionView: UICollectionView) -> ExploreGalleryGridMetrics {
                metrics
            }

            func galleryLayoutRestColumns(for arrangements: ExploreGalleryArrangements) -> Int { 2 }
        }
        let source = Source(metrics: metrics())
        let layout = ExploreGalleryLayout()
        layout.metricsSource = source
        let view = UICollectionView(frame: CGRect(origin: .zero, size: viewport.size), collectionViewLayout: layout)
        view.contentOffset = CGPoint(x: 0, y: offsetY)
        layout.prepareMetricsIfNeeded()
        return (layout, view, source)
    }

    @MainActor
    func testCellsBuiltAtRestCarryIntoAPinchAndRetireAFewPerFrameWhenTheyLeaveTheTarget() {
        let (layout, view, source) = makeLayout(offsetY: 1_000)
        defer { withExtendedLifetime(source) {} }
        let state = arrangements.aligned(
            restState(columns: 2, offsetY: 1_000, under: CGPoint(x: 200, y: 500)),
            reference: CGPoint(x: 200, y: 500), warming: [1, 3]
        )
        let screen = CGRect(origin: .zero, size: viewport.size)
        func items(_ columns: Int) -> [Int] {
            arrangements[columns].items(in: arrangements.pose(of: columns, in: state).restRect(screen))
        }
        let one = Array(items(1).prefix(2))
        let three = Array(items(3).prefix(3))
        XCTAssertEqual(one.count + three.count, 5)
        layout.setRestWarmTarget([1: one, 3: three, 2: items(2)])
        let budget = ExploreGalleryLayout.warmingBudget
        XCTAssertEqual(budget, 4)
        XCTAssertTrue(layout.buildRestWarmItems(builds: budget, retires: budget), "one left")
        XCTAssertFalse(layout.buildRestWarmItems(builds: budget, retires: budget), "all built")
        XCTAssertEqual(layout.aheadItems, [1: Set(one), 3: Set(three)], "never the rest arrangement")
        let ahead = (layout.layoutAttributesForElements(in: view.bounds) ?? []).filter {
            $0.indexPath.section != ExploreGalleryLayout.section(forColumns: 2)
        }
        XCTAssertEqual(ahead.count, 5)
        XCTAssertTrue(ahead.allSatisfy { $0.alpha == 0 })

        // A pinch takes them over.
        layout.setZoomFrame(arrangements.frame(for: state, warming: [1, 3]))
        XCTAssertTrue(layout.aheadItems[1, default: []].isSuperset(of: one))
        XCTAssertTrue(layout.aheadItems[3, default: []].isSuperset(of: three))
        for _ in 0..<40 {
            layout.setZoomFrame(arrangements.frame(for: state, warming: [1, 3]))
        }
        let built = layout.aheadItems

        // Coming to rest keeps every cell; the rest arrangement's cards on
        // screen draw it.
        layout.setZoomFrame(nil, restColumns: 2)
        XCTAssertEqual(layout.aheadItems[1], built[1])
        XCTAssertEqual(layout.aheadItems[3], built[3])
        let rest = arrangements[2]
        XCTAssertFalse(layout.aheadItems[2, default: []].contains { rest.frame(ofItem: $0).intersects(view.bounds) })
        XCTAssertFalse(layout.aheadItems[2, default: []].isEmpty, "the cards past the edges stay too")
        let restAttributes = layout.layoutAttributesForElements(in: view.bounds) ?? []
        XCTAssertEqual(Set(restAttributes.map(\.indexPath)).count, restAttributes.count, "each item once")
        for item in layout.aheadItems[2, default: []] {
            let indexPath = IndexPath(item: item, section: ExploreGalleryLayout.section(forColumns: 2))
            XCTAssertEqual(layout.layoutAttributesForItem(at: indexPath)?.alpha, 0)
            XCTAssertEqual(restAttributes.first { $0.indexPath == indexPath }?.alpha, 0)
        }

        // A scroll keeps the neighbours' cells: the gallery moves the
        // target with it, and a pinch from the scroll finds them built.
        let neighbours = layout.aheadItems.filter { $0.key != 2 }
        layout.invalidateLayout(with: layout.invalidationContext(forBoundsChange: view.bounds.offsetBy(dx: 0, dy: 40)))
        XCTAssertEqual(layout.aheadItems.filter { $0.key != 2 }, neighbours)

        // Those the target no longer wants retire, a few per frame.
        layout.setRestWarmTarget([:])
        var count = layout.aheadItems.values.map(\.count).reduce(0, +)
        XCTAssertGreaterThan(count, 2 * ExploreGalleryLayout.retireBudget)
        var frames = 0
        while layout.buildRestWarmItems(builds: 1, retires: ExploreGalleryLayout.retireBudget) {
            let next = layout.aheadItems.values.map(\.count).reduce(0, +)
            XCTAssertEqual(count - next, ExploreGalleryLayout.retireBudget)
            count = next
            frames += 1
            if frames > 200 { break }
        }
        XCTAssertTrue(layout.aheadItems.isEmpty)
        XCTAssertGreaterThan(frames, 2)
    }

    /// The cells the layout keeps in `view`: every item it gives
    /// attributes on screen, and those of them drawn (not transparent).
    @MainActor
    private func cells(
        _ layout: ExploreGalleryLayout,
        in view: UICollectionView
    ) -> (all: Set<IndexPath>, drawn: Set<IndexPath>) {
        let attributes = (layout.layoutAttributesForElements(in: view.bounds) ?? [])
            .filter { $0.representedElementCategory == .cell }
        XCTAssertEqual(Set(attributes.map(\.indexPath)).count, attributes.count, "each item once")
        return (Set(attributes.map(\.indexPath)), Set(attributes.filter { $0.alpha > 0 }.map(\.indexPath)))
    }

    @MainActor
    func testTheReleaseFrameNeitherBuildsNorDropsACell() {
        let (layout, view, source) = makeLayout(offsetY: 1_000)
        defer { withExtendedLifetime(source) {} }
        let center = CGPoint(x: 200, y: 500)
        // A pinch from 2 columns into the 2|3 crossfade, with the
        // arrangements either side built ahead.
        let run = pinch(from: 2, offsetY: 1_000, center: center, spread: 0.8, steps: 12)
        for _ in 0..<30 {
            layout.setZoomFrame(arrangements.frame(for: run.tracker.state, warming: run.tracker.warming))
        }
        var previous = cells(layout, in: view)
        XCTAssertGreaterThan(previous.all.count, previous.drawn.count + 10)
        let settle = ExploreGallerySettle(
            releasing: run.tracker.state,
            referencePoint: run.tracker.referencePoint,
            velocity: .zero,
            arrangements: arrangements,
            viewport: viewport,
            spring: .standard
        )
        // The release frame builds only cells it shows that have none, and
        // drops none.
        layout.setZoomFrame(
            arrangements.frame(for: settle.state(at: 1.0 / 120), warming: [settle.columns]), changes: .hold
        )
        var next = cells(layout, in: view)
        XCTAssertEqual(previous.all.subtracting(next.all), [], "the release frame drops no cell")
        XCTAssertTrue(next.all.subtracting(previous.all).isSubset(of: next.drawn), "nor builds one ahead")
        // Later settle frames keep building the arrangement it settles in,
        // keep the cells of those either side (a pinch that catches the
        // settle draws one of them at once) and retire the others' cells,
        // a few per frame.
        let neighbours = arrangements.neighbours(of: settle.columns)
        let neighbourCells = next.all.filter {
            neighbours.contains(ExploreGalleryLayout.columns(forSection: $0.section))
        }
        XCTAssertFalse(neighbourCells.isEmpty)
        for frame in 2..<60 {
            previous = next
            layout.setZoomFrame(
                arrangements.frame(for: settle.state(at: Double(frame) / 120), warming: [settle.columns]),
                changes: .settle
            )
            next = cells(layout, in: view)
            let dropped = previous.all.subtracting(next.all)
            XCTAssertLessThanOrEqual(dropped.count, ExploreGalleryLayout.settleRetireBudget, "frame \(frame)")
            let built = next.all.subtracting(previous.all).subtracting(next.drawn)
            XCTAssertLessThanOrEqual(built.count, ExploreGalleryLayout.warmingLimit, "frame \(frame)")
        }
        XCTAssertTrue(neighbourCells.isSubset(of: next.all), "the settle keeps the neighbours' cells")
    }

    @MainActor
    func testAPinchRetiresTheCellsItLeavesAFewPerFrame() {
        let (layout, view, source) = makeLayout(offsetY: 1_000)
        defer { withExtendedLifetime(source) {} }
        let center = CGPoint(x: 200, y: 500)
        let start = arrangements.aligned(
            restState(columns: 2, offsetY: 1_000, under: center), reference: center, warming: [1, 3]
        )
        for _ in 0..<40 {
            layout.setZoomFrame(arrangements.frame(for: start, warming: [1, 3]))
        }
        let old = cells(layout, in: view).all
        XCTAssertGreaterThan(old.count, 3 * ExploreGalleryLayout.retireBudget)
        // The fingers drag the grid two screens: every card built so far is
        // out of reach, and the arrangements either side are no longer built.
        var moved = start
        moved.pose.translation.y -= 2 * viewport.size.height
        var previous = old
        var frames = 0
        while !previous.isDisjoint(with: old), frames < 200 {
            layout.setZoomFrame(arrangements.frame(for: moved, warming: []))
            let next = cells(layout, in: view).all
            XCTAssertLessThanOrEqual(previous.subtracting(next).count, ExploreGalleryLayout.retireBudget)
            previous = next
            frames += 1
        }
        XCTAssertTrue(previous.isDisjoint(with: old), "every old cell retired in the end")
        XCTAssertGreaterThan(frames, 3)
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
