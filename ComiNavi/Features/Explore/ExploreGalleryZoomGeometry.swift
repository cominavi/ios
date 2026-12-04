import CoreGraphics
import Foundation

// The Explore gallery's pinch zoom as pure arithmetic.
//
// The grid has one rest arrangement per column count (1...5). What the screen
// shows is always one or two of them, each drawn at its rest size and moved by
// a similarity transform (`ExploreGalleryPose`): uniform scale about the pinch
// plus a translation. Every gesture frame, every settle frame and the resting
// grid come from the same functions here, so the last gesture frame and the
// first settle frame differ only by one step of the spring, and the end of the
// settle is the rest layout itself.

/// How much text a gallery card shows under its artwork.
enum ExploreGalleryCardDetail: Equatable, Sendable {
    case full
    case title
    case artworkOnly
}

/// The heights of the text block under a card's artwork. The UIKit card
/// (`ExploreGalleryCardView`) places its labels with the same numbers.
struct ExploreGalleryCardTextMetrics: Equatable, Sendable {
    var penNameHeight: CGFloat
    var titleHeight: CGFloat
    var locationHeight: CGFloat
    var artworkToTextSpacing: CGFloat = 8
    var lineSpacing: CGFloat = 2

    func height(for detail: ExploreGalleryCardDetail) -> CGFloat {
        switch detail {
        case .artworkOnly:
            0
        case .title:
            artworkToTextSpacing + titleHeight + lineSpacing + locationHeight
        case .full:
            artworkToTextSpacing + penNameHeight + lineSpacing + titleHeight
                + lineSpacing + locationHeight
        }
    }
}

/// Everything that fixes the rest arrangements. Changes only on a resize, a
/// Dynamic Type change, a header change or new data, never during a zoom.
struct ExploreGalleryGridMetrics: Equatable, Sendable {
    /// The collection view width minus its adjusted left and right insets.
    var contentWidth: CGFloat
    var horizontalInset: CGFloat
    var interitemSpacing: CGFloat
    var lineSpacing: CGFloat
    var headerHeight: CGFloat
    /// Artwork width divided by artwork height.
    var artworkAspectRatio: CGFloat
    var displayScale: CGFloat
    var text: ExploreGalleryCardTextMetrics
    var itemCount: Int
}

/// The rest layout of one column count: plain arithmetic, no per-item state.
struct ExploreGalleryArrangement: Equatable, Sendable {
    let columns: Int
    let itemCount: Int
    let itemSize: CGSize
    let artworkHeight: CGFloat
    let detail: ExploreGalleryCardDetail
    /// The top-left corner of the first item.
    let gridOrigin: CGPoint
    let columnPitch: CGFloat
    let rowPitch: CGFloat
    let lineSpacing: CGFloat

    init(columns: Int, metrics: ExploreGalleryGridMetrics) {
        let scale = max(metrics.displayScale, 1)
        let columnCount = max(columns, 1)
        let available = metrics.contentWidth
            - 2 * metrics.horizontalInset
            - metrics.interitemSpacing * CGFloat(columnCount - 1)
        // Pixel-aligned widths and heights, so every rest frame lands on the
        // pixel grid and text and covers stay sharp at rest.
        let width = max(floor(available / CGFloat(columnCount) * scale) / scale, 1 / scale)
        let artworkHeight = max(
            (width / max(metrics.artworkAspectRatio, 0.01) * scale).rounded() / scale,
            1 / scale
        )
        let detail = ExploreGalleryZoomGeometry.cardDetail(forItemWidth: width)
        let textHeight = ceil(metrics.text.height(for: detail) * scale) / scale

        self.columns = columnCount
        itemCount = max(metrics.itemCount, 0)
        itemSize = CGSize(width: width, height: artworkHeight + textHeight)
        self.artworkHeight = artworkHeight
        self.detail = detail
        gridOrigin = CGPoint(x: metrics.horizontalInset, y: metrics.headerHeight)
        columnPitch = width + metrics.interitemSpacing
        rowPitch = artworkHeight + textHeight + metrics.lineSpacing
        lineSpacing = metrics.lineSpacing
    }

    var rowCount: Int {
        itemCount == 0 ? 0 : (itemCount + columns - 1) / columns
    }

    /// The bottom of the last row (the header alone when there are no items).
    var contentHeight: CGFloat {
        guard rowCount > 0 else { return gridOrigin.y }
        return gridOrigin.y + CGFloat(rowCount) * rowPitch - lineSpacing
    }

    func frame(ofItem index: Int) -> CGRect {
        let row = index / columns
        let column = index % columns
        return CGRect(
            x: gridOrigin.x + CGFloat(column) * columnPitch,
            y: gridOrigin.y + CGFloat(row) * rowPitch,
            width: itemSize.width,
            height: itemSize.height
        )
    }

    func center(ofItem index: Int) -> CGPoint {
        let frame = frame(ofItem: index)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func artworkFrame(ofItem index: Int) -> CGRect {
        var frame = frame(ofItem: index)
        frame.size.height = artworkHeight
        return frame
    }

    /// The items whose rest frames intersect `rect`, in index order. The cost
    /// is the number of rows and columns `rect` spans, not the item count.
    func items(in rect: CGRect) -> [Int] {
        guard itemCount > 0, !rect.isNull, !rect.isEmpty, rect.minY.isFinite, rect.maxY.isFinite
        else { return [] }
        let firstRow = max(Int(floor((rect.minY - gridOrigin.y) / rowPitch)), 0)
        let lastRow = min(Int(floor((rect.maxY - gridOrigin.y) / rowPitch)), rowCount - 1)
        let firstColumn = max(Int(floor((rect.minX - gridOrigin.x) / columnPitch)), 0)
        let lastColumn = min(Int(floor((rect.maxX - gridOrigin.x) / columnPitch)), columns - 1)
        guard firstRow <= lastRow, firstColumn <= lastColumn else { return [] }
        var result: [Int] = []
        result.reserveCapacity((lastRow - firstRow + 1) * (lastColumn - firstColumn + 1))
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let index = row * columns + column
                guard index < itemCount else { break }
                if frame(ofItem: index).intersects(rect) {
                    result.append(index)
                }
            }
        }
        return result
    }

    /// The item in the grid cell around `point`, clamped into the grid. Used
    /// to pick the item whose artwork every arrangement shares during a zoom.
    func nearestItem(to point: CGPoint) -> Int? {
        guard itemCount > 0 else { return nil }
        let row = min(max(Int(floor((point.y - gridOrigin.y) / rowPitch)), 0), rowCount - 1)
        let column = min(max(Int(floor((point.x - gridOrigin.x) / columnPitch)), 0), columns - 1)
        return min(row * columns + column, itemCount - 1)
    }
}

/// A similarity transform from rest content coordinates to viewport
/// coordinates (points relative to the collection view's bounds origin):
/// `viewport = scale * rest + translation`.
struct ExploreGalleryPose: Equatable, Sendable {
    var scale: CGFloat
    var translation: CGPoint

    /// The resting grid scrolled to `boundsOrigin`.
    static func rest(boundsOrigin: CGPoint) -> ExploreGalleryPose {
        ExploreGalleryPose(scale: 1, translation: CGPoint(x: -boundsOrigin.x, y: -boundsOrigin.y))
    }

    /// The pose that shows `restPoint` at `viewportPoint` with `scale`.
    static func anchoring(
        _ restPoint: CGPoint,
        at viewportPoint: CGPoint,
        scale: CGFloat
    ) -> ExploreGalleryPose {
        ExploreGalleryPose(
            scale: scale,
            translation: CGPoint(
                x: viewportPoint.x - scale * restPoint.x,
                y: viewportPoint.y - scale * restPoint.y
            )
        )
    }

    func viewportPoint(_ restPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: scale * restPoint.x + translation.x,
            y: scale * restPoint.y + translation.y
        )
    }

    func restPoint(_ viewportPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: (viewportPoint.x - translation.x) / scale,
            y: (viewportPoint.y - translation.y) / scale
        )
    }

    func viewportRect(_ restRect: CGRect) -> CGRect {
        CGRect(
            x: scale * restRect.minX + translation.x,
            y: scale * restRect.minY + translation.y,
            width: scale * restRect.width,
            height: scale * restRect.height
        )
    }

    func restRect(_ viewportRect: CGRect) -> CGRect {
        CGRect(
            x: (viewportRect.minX - translation.x) / scale,
            y: (viewportRect.minY - translation.y) / scale,
            width: viewportRect.width / scale,
            height: viewportRect.height / scale
        )
    }

    /// The content-space center of a rest point when the collection view's
    /// bounds origin is `boundsOrigin`. With the rest pose for that same
    /// origin this returns `restPoint` bit for bit: `1 * q + 0 == q`.
    func contentPoint(_ restPoint: CGPoint, boundsOrigin: CGPoint) -> CGPoint {
        let offset = CGPoint(x: boundsOrigin.x + translation.x, y: boundsOrigin.y + translation.y)
        return CGPoint(x: scale * restPoint.x + offset.x, y: scale * restPoint.y + offset.y)
    }

    var isRest: Bool { scale == 1 }
}

/// The zoom state: one arrangement and its pose. Every other arrangement's
/// pose follows from it (`ExploreGalleryArrangements.pose(of:in:)`).
struct ExploreGalleryZoomState: Equatable, Sendable {
    var columns: Int
    var pose: ExploreGalleryPose
    /// The item whose artwork rectangle is identical in every arrangement on
    /// screen, so the card under the fingers never moves during a crossfade.
    var anchorItem: Int
}

/// One arrangement as it is drawn in a frame.
struct ExploreGalleryZoomLayer: Equatable, Sendable {
    let columns: Int
    let pose: ExploreGalleryPose
    /// The arrangement's share of the crossfade. Weights of one frame sum to 1.
    let weight: CGFloat
    /// The drawn opacity. Arrangements with more columns draw on top.
    let opacity: CGFloat
}

/// Everything the layout needs for one frame.
struct ExploreGalleryZoomFrame: Equatable, Sendable {
    /// Ascending column counts. A layer with zero weight is a pre-warmed
    /// arrangement whose cells exist at zero opacity.
    let layers: [ExploreGalleryZoomLayer]
    /// The header's top edge in viewport coordinates. It follows the grid's
    /// top edge and keeps its rest size.
    let headerViewportY: CGFloat
    /// The vertical content offset that keeps the content at the viewport
    /// center where it is if the zoom stopped here. Written to the scroll view
    /// every frame so the scroll indicator and the navigation bar follow.
    let scrollOffsetY: CGFloat
    let contentHeight: CGFloat
}

/// The five arrangements for one set of metrics, and the zoom math between them.
struct ExploreGalleryArrangements: Equatable, Sendable {
    let metrics: ExploreGalleryGridMetrics
    private let levels: [ExploreGalleryArrangement]

    init(metrics: ExploreGalleryGridMetrics) {
        self.metrics = metrics
        levels = ExploreGalleryZoomGeometry.columnLevels.map {
            ExploreGalleryArrangement(columns: $0, metrics: metrics)
        }
    }

    var columnRange: ClosedRange<Int> { ExploreGalleryZoomGeometry.columnLevels }

    subscript(columns: Int) -> ExploreGalleryArrangement {
        levels[clamped(columns) - columnRange.lowerBound]
    }

    func clamped(_ columns: Int) -> Int {
        min(max(columns, columnRange.lowerBound), columnRange.upperBound)
    }

    /// The natural log of an arrangement's item width: the zoom axis.
    func logWidth(columns: Int) -> CGFloat {
        log(self[columns].itemSize.width)
    }

    /// The log of the on-screen item width; equal for every arrangement in a frame.
    func effectiveLogWidth(_ state: ExploreGalleryZoomState) -> CGFloat {
        log(state.pose.scale) + logWidth(columns: state.columns)
    }

    var logWidthRange: ClosedRange<CGFloat> {
        logWidth(columns: columnRange.upperBound)...logWidth(columns: columnRange.lowerBound)
    }

    // MARK: Poses

    /// The pose of `columns` that draws the anchor item's artwork exactly
    /// where `state` draws it, at the same on-screen size.
    func pose(of columns: Int, in state: ExploreGalleryZoomState) -> ExploreGalleryPose {
        guard columns != state.columns else { return state.pose }
        let item = max(state.anchorItem, 0)
        let base = self[state.columns].artworkFrame(ofItem: item)
        let target = self[columns].artworkFrame(ofItem: item)
        let scale = state.pose.scale * base.width / target.width
        return .anchoring(
            CGPoint(x: target.midX, y: target.midY),
            at: state.pose.viewportPoint(CGPoint(x: base.midX, y: base.midY)),
            scale: scale
        )
    }

    /// The same frame expressed with `columns` as the base arrangement.
    func rebased(_ state: ExploreGalleryZoomState, to columns: Int) -> ExploreGalleryZoomState {
        ExploreGalleryZoomState(
            columns: columns,
            pose: pose(of: columns, in: state),
            anchorItem: state.anchorItem
        )
    }

    // MARK: Crossfade

    /// Half the width, in log item width, of the band in which two adjacent
    /// arrangements crossfade. About ±6 % of scale around the log-midpoint.
    static let crossfadeHalfWidth: CGFloat = 0.06
    /// How far outside a band the next arrangement's cells are created at
    /// zero opacity, so the first crossfade frame does not build them.
    static let prewarmMargin: CGFloat = 0.06

    /// Each arrangement's crossfade weight at a log item width. The weights
    /// are non-negative, sum to 1, move monotonically toward more columns as
    /// the width shrinks, and at most two adjacent ones are non-zero.
    func weights(forLogWidth logWidth: CGFloat) -> [CGFloat] {
        weights(forLogWidth: logWidth, margin: 0)
    }

    private func weights(forLogWidth x: CGFloat, margin: CGFloat) -> [CGFloat] {
        // s[k] is the share of the frame that has moved past the boundary
        // between k and k + 1 columns (index 0 is "always", the last "never").
        var shares: [CGFloat] = [1]
        for columns in columnRange.lowerBound..<columnRange.upperBound {
            let wide = logWidth(columns: columns)
            let narrow = logWidth(columns: columns + 1)
            let midpoint = (wide + narrow) / 2
            let halfWidth = min(Self.crossfadeHalfWidth, max(wide - narrow, 0) / 4) + margin
            let share: CGFloat
            if halfWidth <= 0 {
                share = x < midpoint ? 1 : 0
            } else {
                share = Self.smoothstep((midpoint + halfWidth - x) / (2 * halfWidth))
            }
            shares.append(min(share, shares.last ?? 1))
        }
        shares.append(0)
        return (0..<columnRange.count).map { max(shares[$0] - shares[$0 + 1], 0) }
    }

    static func smoothstep(_ t: CGFloat) -> CGFloat {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The drawn opacity of a layer with `weight`. The layer on top reaches
    /// full opacity at half weight and the one below stays opaque until then,
    /// so the overlap never shows the background through both.
    static func opacity(forWeight weight: CGFloat) -> CGFloat {
        min(max(2 * weight, 0), 1)
    }

    // MARK: Rubber band

    /// The furthest the zoom goes past 1 or 5 columns, in log item width.
    static let rubberBandLimit: CGFloat = log(1.3)
    /// The slope of the rubber band at the limit, as in `UIScrollView`.
    static let rubberBandStiffness: CGFloat = 0.55

    /// Maps a raw log item width (fingers) to the drawn one: identity inside
    /// the range, and a resisting curve beyond 1 and 5 columns.
    func rubberBanded(_ x: CGFloat) -> CGFloat {
        let range = logWidthRange
        if x > range.upperBound {
            return range.upperBound + Self.rubberBand(x - range.upperBound)
        }
        if x < range.lowerBound {
            return range.lowerBound - Self.rubberBand(range.lowerBound - x)
        }
        return x
    }

    /// The inverse of `rubberBanded(_:)`.
    func unrubberBanded(_ x: CGFloat) -> CGFloat {
        let range = logWidthRange
        if x > range.upperBound {
            return range.upperBound + Self.inverseRubberBand(x - range.upperBound)
        }
        if x < range.lowerBound {
            return range.lowerBound - Self.inverseRubberBand(range.lowerBound - x)
        }
        return x
    }

    static func rubberBand(_ overshoot: CGFloat) -> CGFloat {
        let c = rubberBandLimit
        let k = rubberBandStiffness
        return c * (1 - 1 / (k * overshoot / c + 1))
    }

    static func inverseRubberBand(_ banded: CGFloat) -> CGFloat {
        let c = rubberBandLimit
        let k = rubberBandStiffness
        let r = min(banded, c * 0.999)
        return c / k * r / (c - r)
    }

    // MARK: Frame

    /// The frame for `state`. `viewportSize` locates the viewport center for
    /// the live scroll offset.
    func frame(
        for state: ExploreGalleryZoomState,
        viewportSize: CGSize
    ) -> ExploreGalleryZoomFrame {
        let x = effectiveLogWidth(state)
        let shares = self.weights(forLogWidth: x)
        let presence = self.weights(forLogWidth: x, margin: Self.prewarmMargin)
        var layers: [ExploreGalleryZoomLayer] = []
        var headerY: CGFloat = 0
        var offsetY: CGFloat = 0
        var contentHeight: CGFloat = 0
        var heaviest: CGFloat = -1
        let center = CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
        for (index, columns) in columnRange.enumerated() {
            let weight = shares[index]
            guard weight > 0 || presence[index] > 0 else { continue }
            let pose = pose(of: columns, in: state)
            layers.append(ExploreGalleryZoomLayer(
                columns: columns,
                pose: pose,
                weight: weight,
                opacity: Self.opacity(forWeight: weight)
            ))
            guard weight > 0 else { continue }
            let arrangement = self[columns]
            headerY += weight
                * (pose.scale * arrangement.gridOrigin.y + pose.translation.y - metrics.headerHeight)
            offsetY += weight * (pose.restPoint(center).y - center.y)
            if weight > heaviest {
                heaviest = weight
                contentHeight = arrangement.contentHeight
            }
        }
        return ExploreGalleryZoomFrame(
            layers: layers,
            headerViewportY: headerY,
            scrollOffsetY: offsetY,
            contentHeight: contentHeight
        )
    }

    // MARK: Release

    /// How far ahead the release velocity is projected, in seconds, when
    /// choosing the arrangement to settle in.
    static let releaseProjection: CGFloat = 0.2

    /// The arrangement a released zoom settles in: the one nearest the
    /// projected width, at most one step from the one nearest the drawn width.
    func settleColumns(logWidth: CGFloat, velocity: CGFloat) -> Int {
        let nearest = nearestColumns(toLogWidth: logWidth)
        let projected = nearestColumns(toLogWidth: logWidth + Self.releaseProjection * velocity)
        return min(max(projected, nearest - 1), nearest + 1)
    }

    func nearestColumns(toLogWidth x: CGFloat) -> Int {
        columnRange.min { abs(logWidth(columns: $0) - x) < abs(logWidth(columns: $1) - x) }
            ?? columnRange.lowerBound
    }
}

/// The scroll view geometry a settle needs to find its rest offset.
struct ExploreGalleryViewport: Equatable, Sendable {
    var size: CGSize
    /// The top, left and bottom of the collection view's `adjustedContentInset`.
    var topInset: CGFloat
    var leftInset: CGFloat
    var bottomInset: CGFloat

    /// The valid content offset closest to `offsetY` for `contentHeight`,
    /// on the pixel grid.
    func restOffset(y offsetY: CGFloat, contentHeight: CGFloat, displayScale: CGFloat) -> CGPoint {
        let minimum = -topInset
        let maximum = max(minimum, contentHeight - size.height + bottomInset)
        let scale = max(displayScale, 1)
        let clamped = min(max(offsetY, minimum), maximum)
        var rounded = (clamped * scale).rounded() / scale
        if rounded > maximum {
            rounded = floor(clamped * scale) / scale
        }
        if rounded < minimum {
            rounded = ceil(clamped * scale) / scale
        }
        return CGPoint(x: -leftInset, y: rounded)
    }
}

/// A damped spring evaluated in closed form, so a settle frame depends only
/// on the time since release, never on the frame rate.
struct ExploreGallerySpring: Equatable, Sendable {
    /// Seconds for one undamped oscillation.
    var response: Double
    /// 1 is critically damped: no overshoot.
    var dampingRatio: Double

    static let standard = ExploreGallerySpring(response: 0.42, dampingRatio: 0.86)
    /// Reduce Motion: the fingers still drive every frame, but the settle
    /// does not overshoot.
    static let reducedMotion = ExploreGallerySpring(response: 0.36, dampingRatio: 1)

    /// The displacement from the target and its velocity at `time`, for an
    /// initial displacement `x0` and velocity `v0`.
    func evaluate(x0: Double, v0: Double, time t: Double) -> (value: Double, velocity: Double) {
        let omega = 2 * Double.pi / max(response, 0.01)
        let zeta = min(max(dampingRatio, 0), 1)
        if zeta >= 1 {
            let c = v0 + omega * x0
            let decay = exp(-omega * t)
            return ((x0 + c * t) * decay, (c - omega * (x0 + c * t)) * decay)
        }
        let sigma = zeta * omega
        let omegaD = omega * (1 - zeta * zeta).squareRoot()
        let a = x0
        let b = (v0 + sigma * a) / omegaD
        let decay = exp(-sigma * t)
        let cosine = cos(omegaD * t)
        let sine = sin(omegaD * t)
        return (
            decay * (a * cosine + b * sine),
            decay * ((-sigma * a + b * omegaD) * cosine + (-sigma * b - a * omegaD) * sine)
        )
    }

    var angularFrequency: Double { 2 * Double.pi / max(response, 0.01) }
}

/// A released zoom springing to the rest pose of `columns`: the log scale
/// goes to 0 and the anchor's viewport point to its rest position, both from
/// the release state with the release velocity.
struct ExploreGallerySettle: Equatable, Sendable {
    let columns: Int
    let anchorItem: Int
    /// A rest point of `columns`; the spring moves its viewport position.
    let anchor: CGPoint
    /// (log scale, anchor viewport x, anchor viewport y) at release.
    private(set) var start: SIMD3<Double>
    private(set) var velocity: SIMD3<Double>
    private(set) var target: SIMD3<Double>
    /// The content offset of the rest pose this settle ends in.
    private(set) var restOffset: CGPoint
    /// The content offset that would hold the anchor where it was released,
    /// before it is clamped to the scrollable range.
    let releaseOffsetY: CGFloat
    let contentHeight: CGFloat
    let spring: ExploreGallerySpring
    let displayScale: CGFloat

    init(
        releasing state: ExploreGalleryZoomState,
        referencePoint: CGPoint,
        velocity: ExploreGalleryVelocity,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport,
        spring: ExploreGallerySpring,
        columns requestedColumns: Int? = nil
    ) {
        let logWidth = arrangements.effectiveLogWidth(state)
        let columns = requestedColumns.map(arrangements.clamped)
            ?? arrangements.settleColumns(logWidth: logWidth, velocity: velocity.logWidth)
        let rebased = arrangements.rebased(state, to: columns)
        let anchor = rebased.pose.restPoint(referencePoint)
        releaseOffsetY = anchor.y - referencePoint.y
        contentHeight = arrangements[columns].contentHeight
        let restOffset = viewport.restOffset(
            y: releaseOffsetY,
            contentHeight: contentHeight,
            displayScale: arrangements.metrics.displayScale
        )
        self.columns = columns
        anchorItem = state.anchorItem
        self.anchor = anchor
        let start = SIMD3(Double(log(rebased.pose.scale)), Double(referencePoint.x), Double(referencePoint.y))
        let target = SIMD3(0, Double(anchor.x - restOffset.x), Double(anchor.y - restOffset.y))
        self.start = start
        self.velocity = Self.initialVelocity(
            SIMD3(Double(velocity.logWidth), Double(velocity.point.dx), Double(velocity.point.dy)),
            from: start,
            to: target,
            spring: spring
        )
        self.target = target
        self.restOffset = restOffset
        self.spring = spring
        displayScale = arrangements.metrics.displayScale
    }

    /// This settle continued from `time` toward the rest offset `viewport`
    /// allows, or nil when that offset is the one it already ends at. The
    /// returned settle starts (time 0) at this one's position and velocity
    /// at `time`, so switching to it moves nothing on screen. Used when the
    /// insets change during a settle, as when the search field collapses.
    func retargeted(to viewport: ExploreGalleryViewport, at time: Double) -> ExploreGallerySettle? {
        let restOffset = viewport.restOffset(
            y: releaseOffsetY,
            contentHeight: contentHeight,
            displayScale: displayScale
        )
        guard restOffset != self.restOffset else { return nil }
        let (value, rate) = components(at: time)
        var settle = self
        settle.start = value
        settle.restOffset = restOffset
        settle.target = SIMD3(0, Double(anchor.x - restOffset.x), Double(anchor.y - restOffset.y))
        settle.velocity = Self.initialVelocity(rate, from: value, to: settle.target, spring: spring)
        return settle
    }

    /// The velocity a settle starts with. A critically damped spring (Reduce
    /// Motion) still passes its target once when it starts toward it faster
    /// than omega times the distance; Reduce Motion promises no overshoot, so
    /// such a start is slowed to that speed. Other springs keep the velocity.
    static func initialVelocity(
        _ velocity: SIMD3<Double>,
        from start: SIMD3<Double>,
        to target: SIMD3<Double>,
        spring: ExploreGallerySpring
    ) -> SIMD3<Double> {
        guard spring.dampingRatio >= 1 else { return velocity }
        let omega = spring.angularFrequency
        var result = velocity
        for index in 0..<3 {
            let distance = start[index] - target[index]
            if distance * result[index] < 0, abs(result[index]) > omega * abs(distance) {
                result[index] = -omega * distance
            }
        }
        return result
    }

    /// (log scale, anchor viewport x, anchor viewport y) and their velocities.
    func components(at time: Double) -> (value: SIMD3<Double>, velocity: SIMD3<Double>) {
        var value = SIMD3<Double>()
        var rate = SIMD3<Double>()
        for index in 0..<3 {
            let result = spring.evaluate(
                x0: start[index] - target[index],
                v0: velocity[index],
                time: max(time, 0)
            )
            value[index] = target[index] + result.value
            rate[index] = result.velocity
        }
        return (value, rate)
    }

    /// The zoom state `time` seconds after release. Once settled it is the
    /// rest pose exactly.
    func state(at time: Double) -> ExploreGalleryZoomState {
        if isSettled(at: time) {
            return restState
        }
        let value = components(at: time).value
        return ExploreGalleryZoomState(
            columns: columns,
            pose: .anchoring(
                anchor,
                at: CGPoint(x: value.y, y: value.z),
                scale: CGFloat(exp(value.x))
            ),
            anchorItem: anchorItem
        )
    }

    var restState: ExploreGalleryZoomState {
        ExploreGalleryZoomState(
            columns: columns,
            pose: .rest(boundsOrigin: restOffset),
            anchorItem: anchorItem
        )
    }

    /// True once every component is within a quarter pixel of its target
    /// and too slow to move another quarter pixel.
    func isSettled(at time: Double) -> Bool {
        let (value, rate) = components(at: time)
        let pixel = 1 / Double(max(displayScale, 1))
        let pointTolerance = pixel / 4
        // A log-scale error of e moves a point d away from the anchor by
        // about d * e; 1,000 pt covers any on-screen distance.
        let scaleTolerance = pointTolerance / 1_000
        let omega = spring.angularFrequency
        let error = value - target
        return abs(error.x) < scaleTolerance
            && abs(error.y) < pointTolerance
            && abs(error.z) < pointTolerance
            && abs(rate.x) < scaleTolerance * omega
            && abs(rate.y) < pointTolerance * omega
            && abs(rate.z) < pointTolerance * omega
    }
}

/// The release velocity of a pinch.
struct ExploreGalleryVelocity: Equatable, Sendable {
    /// d(log item width)/dt.
    var logWidth: CGFloat
    /// The viewport velocity of the reference point (centroid or single touch).
    var point: CGVector

    static let zero = ExploreGalleryVelocity(logWidth: 0, point: .zero)
}

/// Turns touch positions into zoom states. Two touches set the scale from
/// their distance and the position from their centroid; one touch pans at a
/// fixed scale. A change in the number of touches re-anchors without moving
/// anything on screen.
struct ExploreGalleryPinchTracker: Equatable, Sendable {
    private(set) var state: ExploreGalleryZoomState
    /// The rest point (in `state.columns`) held under `referencePoint`.
    private(set) var anchor: CGPoint
    /// The centroid of two touches, or the single touch.
    private(set) var referencePoint: CGPoint
    private(set) var touches: [CGPoint]
    /// The log item width the fingers ask for, before the rubber band.
    private(set) var rawLogWidth: CGFloat
    /// The finger distance and raw log width when the current pair of
    /// touches was first seen.
    private(set) var startDistance: CGFloat
    private(set) var startRawLogWidth: CGFloat
    private var samples: [Sample] = []

    private struct Sample: Equatable, Sendable {
        let time: Double
        let logWidth: CGFloat
        let point: CGPoint
    }

    /// How far back the release velocity looks.
    static let velocityWindow: Double = 0.1

    init(
        state: ExploreGalleryZoomState,
        touches: [CGPoint],
        time: Double,
        arrangements: ExploreGalleryArrangements
    ) {
        let touches = Array(touches.prefix(2))
        self.state = state
        self.touches = touches
        referencePoint = Self.reference(of: touches)
        anchor = state.pose.restPoint(referencePoint)
        rawLogWidth = arrangements.unrubberBanded(arrangements.effectiveLogWidth(state))
        startRawLogWidth = rawLogWidth
        startDistance = Self.distance(of: touches)
        samples = [Sample(
            time: time,
            logWidth: arrangements.effectiveLogWidth(state),
            point: referencePoint
        )]
    }

    /// The state for new touch positions. `replacingTouches` says the
    /// touches are not the ones of the last update although there are as
    /// many (a finger lifted as another landed in the same event): the grid
    /// then holds still and the new touches take over from where they are.
    @discardableResult
    mutating func update(
        touches newTouches: [CGPoint],
        time: Double,
        arrangements: ExploreGalleryArrangements,
        replacingTouches: Bool = false
    ) -> ExploreGalleryZoomState {
        let current = Array(newTouches.prefix(2))
        guard !current.isEmpty else { return state }
        if current.count == touches.count, !replacingTouches {
            move(to: current, time: time, arrangements: arrangements)
        } else if touches.count == 2, current.count == 1 {
            // A finger lifted: hold the content under the remaining finger's
            // last position, then follow it.
            let remaining = Self.nearest(of: touches, to: current[0])
            rebase(on: [remaining], arrangements: arrangements, time: time)
            move(to: current, time: time, arrangements: arrangements)
        } else if touches.count == 1, current.count == 2 {
            // A finger landed: first follow the finger that stayed down, then
            // measure the new pair from here.
            let staying = Self.nearest(of: current, to: touches[0])
            move(to: [staying], time: time, arrangements: arrangements)
            rebase(on: current, arrangements: arrangements, time: time)
        } else {
            rebase(on: current, arrangements: arrangements, time: time)
        }
        return state
    }

    /// The velocity over the last `velocityWindow` seconds before `time`,
    /// by least squares; zero when the touches were still.
    func releaseVelocity(at time: Double) -> ExploreGalleryVelocity {
        let recent = samples.filter { time - $0.time <= Self.velocityWindow }
        guard recent.count >= 2,
              let first = recent.first, let last = recent.last,
              last.time - first.time >= 0.008
        else { return .zero }
        let meanTime = recent.map(\.time).reduce(0, +) / Double(recent.count)
        let denominator = recent.map { ($0.time - meanTime) * ($0.time - meanTime) }.reduce(0, +)
        guard denominator > 0 else { return .zero }
        func slope(_ value: (Sample) -> CGFloat) -> CGFloat {
            let mean = recent.map(value).reduce(0, +) / CGFloat(recent.count)
            let numerator = recent.map { CGFloat($0.time - meanTime) * (value($0) - mean) }
                .reduce(0, +)
            return numerator / CGFloat(denominator)
        }
        let maximumLogRate: CGFloat = 8
        let maximumPointRate: CGFloat = 8_000
        func clamp(_ value: CGFloat, _ limit: CGFloat) -> CGFloat {
            min(max(value, -limit), limit)
        }
        return ExploreGalleryVelocity(
            logWidth: clamp(slope(\.logWidth), maximumLogRate),
            point: CGVector(
                dx: clamp(slope { $0.point.x }, maximumPointRate),
                dy: clamp(slope { $0.point.y }, maximumPointRate)
            )
        )
    }

    private mutating func move(
        to current: [CGPoint],
        time: Double,
        arrangements: ExploreGalleryArrangements
    ) {
        touches = current
        referencePoint = Self.reference(of: current)
        if current.count == 2, startDistance > 0 {
            let distance = max(Self.distance(of: current), 1)
            rawLogWidth = startRawLogWidth + log(distance / startDistance)
        }
        let drawnLogWidth = arrangements.rubberBanded(rawLogWidth)
        let scale = exp(drawnLogWidth - arrangements.logWidth(columns: state.columns))
        state.pose = .anchoring(anchor, at: referencePoint, scale: scale)
        samples.append(Sample(time: time, logWidth: drawnLogWidth, point: referencePoint))
        if samples.count > 32 {
            samples.removeFirst(samples.count - 32)
        }
    }

    private mutating func rebase(
        on current: [CGPoint],
        arrangements: ExploreGalleryArrangements,
        time: Double
    ) {
        touches = current
        referencePoint = Self.reference(of: current)
        anchor = state.pose.restPoint(referencePoint)
        startDistance = Self.distance(of: current)
        startRawLogWidth = rawLogWidth
        samples = [Sample(
            time: time,
            logWidth: arrangements.effectiveLogWidth(state),
            point: referencePoint
        )]
    }

    static func reference(of touches: [CGPoint]) -> CGPoint {
        guard touches.count >= 2 else { return touches.first ?? .zero }
        return CGPoint(
            x: (touches[0].x + touches[1].x) / 2,
            y: (touches[0].y + touches[1].y) / 2
        )
    }

    static func distance(of touches: [CGPoint]) -> CGFloat {
        guard touches.count >= 2 else { return 0 }
        return hypot(touches[1].x - touches[0].x, touches[1].y - touches[0].y)
    }

    private static func nearest(of points: [CGPoint], to point: CGPoint) -> CGPoint {
        points.min {
            hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y)
        } ?? point
    }
}

enum ExploreGalleryZoomGeometry {
    static let columnLevels: ClosedRange<Int> = 1...5

    static func preferredInitialColumnCount(
        for width: CGFloat,
        isAccessibilityCategory: Bool = false
    ) -> Int {
        if isAccessibilityCategory {
            return width >= 900 ? 2 : 1
        }
        if width >= 1_100 {
            return 5
        }
        if width >= 700 {
            return 4
        }
        return 2
    }

    /// Cards at least this wide show the pen name, circle name and space.
    static let fullCardDetailMinimumWidth: CGFloat = 150
    /// Cards at least this wide keep the circle name and space code.
    static let titleCardDetailMinimumWidth: CGFloat = 76

    static func cardDetail(forItemWidth width: CGFloat) -> ExploreGalleryCardDetail {
        if width >= fullCardDetailMinimumWidth {
            return .full
        }
        if width >= titleCardDetailMinimumWidth {
            return .title
        }
        return .artworkOnly
    }

    static func availableWidth(_ width: CGFloat, left: CGFloat, right: CGFloat) -> CGFloat {
        max(width - left - right, 1)
    }
}
