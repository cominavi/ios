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
//
// Explore never scrolls sideways, as the Photos grid does not, and a pinch
// only changes the column count. Only a pinch with two fingers moves the
// grid across, to keep the content under the fingers; the settle then
// carries it back to the rest pose, whose content offset is the scroll
// view's own (x = -left inset), with a content width that never exceeds
// the viewport. An arrangement that joins a pinch spans the screen as the
// one it joins does, scaled about the fingers, and shares its row (see
// `ExploreGalleryArrangements.placement`), so a crossfade reflows the grid
// in place instead of shifting it by columns.
//
// One finger scrolls up and down only: one that lands while a settle or a
// glide still moves (and takes the grid), and the one left when the other
// finger of a pinch lifts (`ExploreGalleryFingerScroll`). It takes the
// grid's height, against a rubber band past the ends of the scroll range,
// while the scale and the position across go on springing to rest under
// it, and its flick glides vertically and bounces off an end as a scroll
// does. (A finger that took the grid used to drag it both ways, and a
// one-finger flick glided for seconds, during which every new touch took
// the grid again: after a zoom the whole gallery could be dragged freely in
// every direction for seconds.)
//
// The chrome around the grid does not zoom. While two fingers pinch the
// content offset holds, so the navigation bar, the search field, the scroll
// edge effects, the scroll indicator and the gallery's header stay where
// they were, and the grid passes under the header; after the release they
// spring to the rest offset (`ExploreGalleryBarsMotion`). One finger
// scrolls, so while it moves the grid they move as far as the scroll offset
// it sets, never further (`ExploreGalleryBarsMotion.followingScroll`), and
// through its glide they follow it.

/// How much text a gallery card shows under its artwork.
enum ExploreGalleryCardDetail: Equatable, Sendable {
    case full
    case title
    case artworkOnly

    /// A short name for cache keys: a plain string, so building a key costs
    /// no runtime type lookup (see `ExploreGalleryCardTextImage.Spec`).
    var keyPart: String {
        switch self {
        case .full: "full"
        case .title: "title"
        case .artworkOnly: "artwork"
        }
    }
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

    /// From the left edge of the first column to the right edge of the last.
    var gridWidth: CGFloat {
        CGFloat(columns) * columnPitch - (columnPitch - itemSize.width)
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

    /// The item in the grid cell around `point`, clamped into the grid.
    func nearestItem(to point: CGPoint) -> Int? {
        guard itemCount > 0 else { return nil }
        let row = min(max(Int(floor((point.y - gridOrigin.y) / rowPitch)), 0), rowCount - 1)
        let column = min(max(Int(floor((point.x - gridOrigin.x) / columnPitch)), 0), columns - 1)
        return min(row * columns + column, itemCount - 1)
    }

    /// The card under `point`: the one whose frame (artwork and text)
    /// holds it, or else the one whose frame is closest, closest artwork
    /// center first on a tie. Over a gap, the card beside the fingers; over
    /// the header, one in the first row.
    func item(under point: CGPoint) -> Int? {
        guard itemCount > 0 else { return nil }
        // The grid cell under the point, even an empty one past the last
        // card, so the cards around it are the ones searched.
        let row = min(max(Int(floor((point.y - gridOrigin.y) / rowPitch)), 0), rowCount - 1)
        let column = min(max(Int(floor((point.x - gridOrigin.x) / columnPitch)), 0), columns - 1)
        var best: (item: Int, distance: CGFloat, center: CGFloat)?
        for candidateRow in max(row - 1, 0)...min(row + 1, rowCount - 1) {
            for candidateColumn in max(column - 1, 0)...min(column + 1, columns - 1) {
                let item = candidateRow * columns + candidateColumn
                guard item < itemCount else { continue }
                let frame = frame(ofItem: item)
                let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
                let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
                let distance = hypot(dx, dy)
                let artwork = artworkFrame(ofItem: item)
                let center = hypot(artwork.midX - point.x, artwork.midY - point.y)
                if let current = best,
                   (current.distance, current.center) <= (distance, center)
                {
                    continue
                }
                best = (item, distance, center)
            }
        }
        return best?.item
    }

    func artworkCenter(ofItem index: Int) -> CGPoint {
        let frame = artworkFrame(ofItem: index)
        return CGPoint(x: frame.midX, y: frame.midY)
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

/// How an arrangement joined a zoom: it draws `item`'s artwork at the height
/// at which the arrangement with `partner` columns draws it, so the two
/// grids share that card's row while they crossfade (see
/// `ExploreGalleryArrangements.placement`). Across, the grids do not share
/// a card: each spans the screen as the other does, scaled about the
/// fingers.
struct ExploreGalleryZoomLink: Equatable, Sendable {
    let item: Int
    let partner: Int
}

/// The zoom state: one arrangement, its pose, and where every other
/// arrangement drawn in the same zoom sits relative to it.
struct ExploreGalleryZoomState: Equatable, Sendable {
    var columns: Int
    var pose: ExploreGalleryPose
    /// For each other arrangement in this zoom: the rest point of `columns`
    /// on which that arrangement's rest origin is drawn. Every arrangement is
    /// drawn at the same on-screen item width, so this one point fixes its
    /// pose, and the pose follows the fingers exactly as `pose` does.
    var placements: [Int: CGPoint] = [:]
    /// For each arrangement that joined this zoom: the card it shares with
    /// the arrangement it was placed from.
    var links: [Int: ExploreGalleryZoomLink] = [:]
    /// The arrangements (the base among them) that were on screen when the
    /// fingers last changed. Their shared rows were under the old fingers;
    /// each joins again from the new fingers once it is off screen.
    var placedBeforeFingers: Set<Int> = []
}

/// One arrangement as it is drawn in a frame.
struct ExploreGalleryZoomLayer: Equatable, Sendable {
    let columns: Int
    let pose: ExploreGalleryPose
    /// The arrangement's share of the crossfade. Weights of one frame sum to 1.
    let weight: CGFloat
    /// The drawn opacity. Arrangements with more columns draw on top.
    let opacity: CGFloat
    /// For a layer with zero weight: how far, in log item width, the zoom
    /// is from giving it weight. Its cells are built ahead by then.
    var lead: CGFloat = 0
    /// Where the arrangement comes to rest if the zoom settles in it from
    /// this frame, when it may: the cards it shows there are built ahead
    /// with the ones it shows as it fades in, so a settle into it builds
    /// none on screen.
    var restPose: ExploreGalleryPose?
}

/// Everything the layout needs for one frame.
struct ExploreGalleryZoomFrame: Equatable, Sendable {
    /// Ascending column counts. A layer with zero weight is a pre-warmed
    /// arrangement whose cells exist at zero opacity.
    var layers: [ExploreGalleryZoomLayer]
    /// Where the picture itself puts the header's top edge, in viewport
    /// coordinates: on the grid's top edge (between the arrangements' top
    /// edges, weighted, in a crossfade), at its rest size.
    let pictureHeaderViewportY: CGFloat
    /// Where the frame draws the header's top edge, in viewport
    /// coordinates: the picture's, unless the gallery holds the header
    /// with the bars (see `ExploreGalleryBarsMotion`). The header is drawn
    /// over the cards, opaque, so the grid passes under it.
    var headerViewportY: CGFloat
    /// The content height of the arrangement with the most weight; the
    /// gallery raises it to keep the content offset it sets valid.
    var contentHeight: CGFloat

    init(layers: [ExploreGalleryZoomLayer], headerViewportY: CGFloat, contentHeight: CGFloat) {
        self.layers = layers
        pictureHeaderViewportY = headerViewportY
        self.headerViewportY = headerViewportY
        self.contentHeight = contentHeight
    }

    /// The content offset at which the rest layout draws the header where
    /// this frame draws it. The gallery sets it in every zoom frame, so the
    /// bars, their scroll edge effects and the scroll indicator show what a
    /// scroll at that offset shows.
    var scrollOffsetY: CGFloat { -headerViewportY }

    /// The content offset of the scroll that shows this picture's top: where
    /// the bars come to rest when the zoom does. At a rest pose it is that
    /// pose's offset.
    var pictureOffsetY: CGFloat { -pictureHeaderViewportY }
}

/// The content offset through a zoom, and with it everything that follows
/// it: the navigation bar, the search field that collapses into it, the
/// scroll edge effects, the scroll indicator and the gallery's header.
///
/// While two fingers pinch it holds where it was when they landed, as
/// Photos holds its bars through a pinch: a pinch moves the grid, not the
/// chrome around it. (Following the picture's offset instead moved the
/// search field and the whole header by 50 to 134 pt in the first frame of
/// a pinch near the top, and each frame that moved the bars cost UIKit 5 to
/// 11 ms of main-thread time on top of the zoom's own 2 to 5 ms.) Once they
/// lift, it springs from there to the settle's rest offset, critically
/// damped, so the bars and the header pass no point twice: a search field
/// that starts to open or close goes on until it is done. The offset ends
/// at the rest offset, so the rest layout takes over without moving. The
/// release frame holds them too (the spring's first frame would move them
/// a few hundredths of the way), so the zoom's heaviest settle frame does
/// not also pay for the bars' first move.
///
/// Only part of the way shows. Past `hidden` (see `hiddenOffset`) the
/// search field is collapsed and the header is off the screen, so the
/// offset changes nothing there. A motion with `hidden` springs over the
/// part that shows, as if it ended (or started) at `hidden`, and takes the
/// rest of the way in one step where it leaves (or before it reaches) that
/// part. A zoom at the top of the list can rest 2,000 pt down: one spring
/// over the whole way closed the search field in a single frame (54 pt,
/// 10 to 14 ms of UIKit's time, a dropped frame at 120 Hz) and threw the
/// header off the screen in the next. Over the part that shows, the field
/// closes a few points per frame over four or more frames, as in a scroll.
///
/// A motion with `hidden` that ends where the offset shows takes its last
/// `arrivalStep` in one step too. A critically damped spring creeps over
/// its last points: a search field opening after a zoom out at the top
/// grew its last 4 pt over 10 or more frames, a third of a point each, and
/// UIKit laid the bar out again in every one of them: 26 such frames in six
/// landscape runs, a median of 5.2 ms of main-thread time and up to 8.7, as
/// much as a step of 13 pt.
struct ExploreGalleryBarsMotion: Equatable, Sendable {
    /// Seconds for one undamped oscillation of the follow spring: about a
    /// quarter of a second to reach the rest offset, as fast as UIKit
    /// snaps a search field open or closed after a scroll.
    static let response: Double = 0.25

    /// How close the spring comes to `hidden` before the offset takes the
    /// rest of the way in one step: a quarter pixel at 3x, where nothing
    /// that shows moves any more.
    static let hiddenStepTolerance: CGFloat = 1.0 / 12

    /// How close a motion with `hidden` comes to a rest offset that shows
    /// before it takes the rest of the way in one step: 4.5 pixels at 3x,
    /// the last 3 % of a landscape search field, where the spring would
    /// spend another 0.1 s at a quarter of a point per 120 Hz frame.
    static let arrivalStep: CGFloat = 1.5

    /// A time this short is the frame the motion starts in: half a 120 Hz
    /// display frame. The gallery measures a motion's time between two
    /// readings of the display clock (when its start reaches the screen,
    /// and when the frame being drawn does), which can differ by a hair in
    /// the frame it starts in. Read as a later time, that hair took the
    /// step over the hidden part of the way one frame early, in the frame
    /// after a release, which must not move the bars.
    static let startTolerance: Double = 1.0 / 240

    let from: CGFloat
    let velocity: CGFloat
    let to: CGFloat
    let spring: ExploreGallerySpring
    /// The offset past which nothing on screen follows it; nil when every
    /// offset shows.
    let hidden: CGFloat?
    /// Where the spring starts and ends: `from` and `to`, each brought back
    /// to `hidden` when past it, unless both are.
    private let start: CGFloat
    private let stop: CGFloat

    /// `spring`: one whose pace to take instead of `response` (a glide's),
    /// always critically damped. `hidden`: see `hiddenOffset`.
    init(
        from: CGFloat,
        velocity: CGFloat = 0,
        to: CGFloat,
        spring pace: ExploreGallerySpring? = nil,
        hidden: CGFloat? = nil
    ) {
        let spring = ExploreGallerySpring.critical(
            omega: pace?.angularFrequency ?? 2 * Double.pi / Self.response
        )
        var start = from
        var stop = to
        if let hidden, min(from, to) < hidden {
            start = min(from, hidden)
            stop = min(to, hidden)
        }
        // A critically damped spring still passes its target once when it
        // starts toward it faster than omega times the distance (a motion
        // retargeted while it runs): such a start is slowed to that speed.
        let omega = CGFloat(spring.angularFrequency)
        var speed = start == stop ? 0 : velocity
        if (start - stop) * speed < 0, abs(speed) > omega * abs(start - stop) {
            speed = -omega * (start - stop)
        }
        self.from = from
        self.velocity = speed
        self.to = to
        self.spring = spring
        self.hidden = hidden
        self.start = start
        self.stop = stop
    }

    /// Held where it is: the offset of a pinch.
    static func held(at offset: CGFloat) -> ExploreGalleryBarsMotion {
        ExploreGalleryBarsMotion(from: offset, to: offset)
    }

    /// Where one finger's scroll takes the bars from `bars` when it moves
    /// the grid's offset from `scrollFrom` to `scrollTo`: as far as the grid
    /// moves, never further (a scroll's bars move with its offset). The
    /// bars can be far from the grid (a finger that took a settle); pulled
    /// toward the top they then stop at `top`, the top of the scroll range
    /// (the search field open), and pass it only as far as the grid's own
    /// offset does, in its rubber band.
    static func followingScroll(
        bars: CGFloat, scrollFrom: CGFloat, scrollTo: CGFloat, top: CGFloat
    ) -> CGFloat {
        let moved = bars + (scrollTo - scrollFrom)
        guard scrollTo < scrollFrom else { return moved }
        return max(moved, min(scrollTo, top, bars))
    }

    /// The offset past which the bars and the header show the same: the
    /// search field collapsed (with one that collapses), and the gallery's
    /// header, `headerHeight` tall at the top of the content, above the
    /// screen (the bars are translucent: content under them shows).
    static func hiddenOffset(viewport: ExploreGalleryViewport, headerHeight: CGFloat) -> CGFloat {
        max(-(viewport.collapsedTopInset ?? viewport.topInset), headerHeight)
    }

    private func springState(at time: Double) -> (value: CGFloat, velocity: CGFloat) {
        let result = spring.evaluate(x0: Double(start - stop), v0: Double(velocity), time: max(time, 0))
        return (stop + CGFloat(result.value), CGFloat(result.velocity))
    }

    /// True when the spring is so close to `stop` that the offset is `to`:
    /// it has taken the step over the part that does not show, or (ending
    /// where the offset shows) the last `arrivalStep`.
    private func hasStepped(_ state: (value: CGFloat, velocity: CGFloat)) -> Bool {
        if stop != to {
            return abs(state.value - stop) < Self.hiddenStepTolerance
        }
        guard let hidden, to < hidden, from != to else { return false }
        return abs(state.value - to) < Self.arrivalStep
    }

    func offset(at time: Double) -> CGFloat {
        guard time >= Self.startTolerance else { return from }
        let state = springState(at: time)
        return hasStepped(state) ? to : state.value
    }

    func speed(at time: Double) -> CGFloat {
        guard time >= Self.startTolerance else { return velocity }
        let state = springState(at: time)
        return hasStepped(state) ? 0 : state.velocity
    }

    /// True once the offset is within a quarter pixel of the rest offset
    /// and too slow to move another quarter pixel in a frame.
    func isSettled(at time: Double, displayScale: CGFloat) -> Bool {
        let tolerance = 1 / max(displayScale, 1) / 4
        return abs(offset(at: time) - to) < tolerance
            && abs(speed(at: time)) < tolerance * CGFloat(spring.angularFrequency)
    }

    /// This motion from `time` on, toward `offset`: it starts where this
    /// one is then, as fast, so switching to it moves nothing.
    func retargeted(to offset: CGFloat, at time: Double) -> ExploreGalleryBarsMotion {
        ExploreGalleryBarsMotion(
            from: self.offset(at: time), velocity: speed(at: time), to: offset, spring: spring, hidden: hidden
        )
    }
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

    /// How many rest points of `base` one rest point of `columns` spans on
    /// screen: the ratio of their item widths.
    func restRatio(of columns: Int, to base: Int) -> CGFloat {
        self[base].itemSize.width / self[columns].itemSize.width
    }

    // MARK: Poses

    /// The pose of `columns` in `state`: drawn at the on-screen item width of
    /// `state`, with its rest origin on its placement.
    func pose(of columns: Int, in state: ExploreGalleryZoomState) -> ExploreGalleryPose {
        guard columns != state.columns else { return state.pose }
        let placement = state.placements[columns] ?? fallbackPlacement(of: columns, base: state.columns)
        return ExploreGalleryPose(
            scale: state.pose.scale * restRatio(of: columns, to: state.columns),
            translation: state.pose.viewportPoint(placement)
        )
    }

    /// The grid origins on top of each other; used only for an arrangement
    /// that `aligned(_:reference:warming:)` has not placed.
    private func fallbackPlacement(of columns: Int, base: Int) -> CGPoint {
        let origin = self[base].gridOrigin
        let ratio = restRatio(of: columns, to: base)
        let other = self[columns].gridOrigin
        return CGPoint(x: origin.x - ratio * other.x, y: origin.y - ratio * other.y)
    }

    /// The same frame expressed with `columns` as the base arrangement.
    func rebased(_ state: ExploreGalleryZoomState, to columns: Int) -> ExploreGalleryZoomState {
        guard columns != state.columns else { return state }
        let target = state.placements[columns] ?? fallbackPlacement(of: columns, base: state.columns)
        let ratio = restRatio(of: columns, to: state.columns)
        // The rest point q of the old base is the rest point
        // (q - target) / ratio of the new one.
        func convert(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - target.x) / ratio, y: (point.y - target.y) / ratio)
        }
        var placements: [Int: CGPoint] = [state.columns: convert(.zero)]
        for (other, placement) in state.placements where other != columns {
            placements[other] = convert(placement)
        }
        return ExploreGalleryZoomState(
            columns: columns,
            pose: pose(of: columns, in: state),
            placements: placements,
            links: state.links,
            placedBeforeFingers: state.placedBeforeFingers
        )
    }

    // MARK: Placement

    /// Where `columns` goes in `state` when it joins the zoom from `source`,
    /// drawn at the same on-screen item width. A pinch changes the column
    /// count, as in the Photos grid; it does not move the grid sideways or
    /// down:
    ///
    /// - Across, the incoming grid sits where `source` sits, scaled about
    ///   the fingers: the point under them is as far across the incoming
    ///   grid, as a share of its width, as it is across `source`. Both grids
    ///   end at the screen's edges at rest, so a grid wider than the screen
    ///   (more columns) reaches past both edges, never leaves one blank, and
    ///   the settle only shrinks it to fit. (Putting the card under the
    ///   fingers in the same place instead moved the incoming grid by up to
    ///   two columns, left most of the screen blank on one side, and the
    ///   settle then slid it 160 to 190 pt sideways.)
    /// - Down, the card under the fingers keeps its height: the incoming
    ///   grid shares its row with `source`, so the screen still shows the
    ///   same part of the list. Near the top of the list that would start
    ///   an incoming grid with more columns lower on screen than `source`
    ///   (the card sits in an earlier row), with a blank band above it; its
    ///   top is then drawn where `source` draws its own top, and the two
    ///   grids share their first card's row instead: the grid reflows from
    ///   the top of the list, as the Photos grid does.
    ///
    /// Fixed from then on, so the arrangement follows the fingers like
    /// every other, and the content under them stays under them.
    func placement(
        of columns: Int,
        in state: ExploreGalleryZoomState,
        from source: Int,
        reference: CGPoint
    ) -> (placement: CGPoint, link: ExploreGalleryZoomLink)? {
        let sourcePose = pose(of: source, in: state)
        let sourceArrangement = self[source]
        let incoming = self[columns]
        guard let item = sourceArrangement.item(under: sourcePose.restPoint(reference)) else { return nil }
        let scale = state.pose.scale * restRatio(of: columns, to: state.columns)
        // Across: the same share of the grid's width under the fingers.
        let sourceLeft = sourcePose.viewportPoint(sourceArrangement.gridOrigin).x
        let sourceWidth = sourcePose.scale * sourceArrangement.gridWidth
        let share = sourceWidth > 0 ? (reference.x - sourceLeft) / sourceWidth : 0
        let left = reference.x - share * scale * incoming.gridWidth
        // Down: the card under the fingers keeps the height of its artwork,
        // unless that starts the grid lower on screen than `source`.
        let sourceTop = sourcePose.viewportPoint(sourceArrangement.gridOrigin).y
        var linked = item
        var top = sourcePose.viewportPoint(sourceArrangement.artworkFrame(ofItem: item).origin).y
            - scale * (incoming.artworkFrame(ofItem: item).minY - incoming.gridOrigin.y)
        if top > max(sourceTop, 0) + Self.placementTolerance {
            top = sourceTop
            linked = 0
        }
        // Where the arrangement's rest origin is drawn, as a rest point of
        // the base arrangement.
        let origin = CGPoint(
            x: left - scale * incoming.gridOrigin.x,
            y: top - scale * incoming.gridOrigin.y
        )
        return (state.pose.restPoint(origin), ExploreGalleryZoomLink(item: linked, partner: source))
    }

    /// How far below `source`'s top (or the top of the screen) an incoming
    /// grid may start before it is drawn from the top instead: rounding.
    static let placementTolerance: CGFloat = 0.01

    /// The arrangements a frame of `state` draws: those with crossfade weight
    /// or in the pre-warm margin, and `warming`.
    func drawnColumns(_ state: ExploreGalleryZoomState, warming: Set<Int> = []) -> [Int] {
        let presence = weights(forLogWidth: effectiveLogWidth(state), margin: Self.prewarmMargin)
        return columnRange.enumerated().compactMap { index, columns in
            presence[index] > 0 || warming.contains(columns) ? columns : nil
        }
    }

    /// `state` with a placement for every arrangement its frame draws.
    /// Arrangements no longer drawn lose theirs. A new one is placed from its
    /// neighbour on the side of the arrangement with the most weight, at
    /// `reference`, so the two arrangements of any crossfade share the row
    /// under the fingers.
    ///
    /// The base arrangement is no exception: once it has no weight, the
    /// frame is expressed on the arrangement with the most weight instead,
    /// so the old base loses its placement when it is no longer drawn and,
    /// like any other, joins again from its neighbour. A pinch that goes out
    /// and comes back in the same gesture therefore crossfades back into it
    /// with the row under the fingers shared. Re-expressing the frame does
    /// not move anything on screen.
    ///
    /// An arrangement that was on screen when the fingers changed keeps its
    /// placement while it stays on screen (moving it would move the
    /// picture), so it shares the row that was under the old fingers. Once
    /// it has no weight it loses that placement and joins again from the
    /// fingers, so the next crossfade into it shares the row under them.
    func aligned(
        _ state: ExploreGalleryZoomState,
        reference: CGPoint,
        warming: Set<Int> = []
    ) -> ExploreGalleryZoomState {
        let drawn = drawnColumns(state, warming: warming)
        let shares = weights(forLogWidth: effectiveLogWidth(state))
        func weight(_ columns: Int) -> CGFloat { shares[clamped(columns) - columnRange.lowerBound] }
        let heaviest = columnRange.max { weight($0) < weight($1) } ?? state.columns
        var result = state
        if weight(state.columns) == 0, state.placedBeforeFingers.contains(state.columns),
           state.placements[heaviest] != nil
        {
            // The base itself goes off screen: the frame moves to the
            // heaviest arrangement first, so the base can join again.
            result = rebased(state, to: heaviest)
        }
        let stale = result.placedBeforeFingers.filter { $0 != result.columns && weight($0) == 0 }
        result.placedBeforeFingers.subtract(stale)
        result.placements = result.placements.filter {
            drawn.contains($0.key) && $0.key != result.columns && !stale.contains($0.key)
        }
        func isPlaced(_ columns: Int) -> Bool {
            columns == result.columns || result.placements[columns] != nil
        }
        result.links = result.links.filter { isPlaced($0.key) && isPlaced($0.value.partner) }
        result.placedBeforeFingers = result.placedBeforeFingers.filter(isPlaced)
        let missing = drawn.filter { !isPlaced($0) }
        // Nearest the heaviest first, so each one's neighbour toward it is
        // already placed.
        for columns in missing.sorted(by: { abs($0 - heaviest) < abs($1 - heaviest) }) {
            let neighbour = columns + (columns > heaviest ? -1 : 1)
            let placed = [result.columns] + result.placements.keys.sorted()
            let source = isPlaced(neighbour)
                ? neighbour
                : placed.min { abs($0 - columns) < abs($1 - columns) } ?? result.columns
            guard let joined = placement(of: columns, in: result, from: source, reference: reference) else {
                continue
            }
            result.placements[columns] = joined.placement
            result.links[columns] = joined.link
        }
        guard weight(result.columns) == 0, isPlaced(heaviest) else { return result }
        let base = result.columns
        result = rebased(result, to: heaviest)
        if !drawn.contains(base) {
            result.placements[base] = nil
        }
        result.links = result.links.filter { isPlaced($0.key) && isPlaced($0.value.partner) }
        result.placedBeforeFingers = result.placedBeforeFingers.filter(isPlaced)
        return result
    }

    /// `state` with only the arrangements on screen placed: the base moves
    /// to the arrangement with the most weight if it has none, and every
    /// arrangement drawn at zero opacity loses its placement, so it joins
    /// again from where the fingers are now. Used when the fingers change
    /// (a finger lands or lifts, or a touch grabs a settle): the row under
    /// the new fingers is then the one the next crossfade shares, while
    /// nothing visible moves. The ones on screen are marked as placed
    /// before the fingers (see `aligned`).
    func keepingVisiblePlacements(_ state: ExploreGalleryZoomState) -> ExploreGalleryZoomState {
        let shares = weights(forLogWidth: effectiveLogWidth(state))
        func weight(_ columns: Int) -> CGFloat { shares[clamped(columns) - columnRange.lowerBound] }
        var result = state
        let heaviest = columnRange.max { weight($0) < weight($1) } ?? state.columns
        if weight(state.columns) == 0, state.placements[heaviest] != nil {
            result = rebased(state, to: heaviest)
        }
        result.placements = result.placements.filter { weight($0.key) > 0 && $0.key != result.columns }
        func isPlaced(_ columns: Int) -> Bool {
            columns == result.columns || result.placements[columns] != nil
        }
        result.links = result.links.filter { isPlaced($0.key) && isPlaced($0.value.partner) }
        result.placedBeforeFingers = Set([result.columns] + result.placements.keys)
        return result
    }

    /// The arrangements either side of `columns`, whose cells are built
    /// ahead: a pinch either way brings one of them in next, and the one it
    /// just left stays built for a pinch that turns back.
    func neighbours(of columns: Int) -> Set<Int> {
        Set([columns - 1, columns + 1].filter(columnRange.contains))
    }

    /// The arrangements either side of the one nearest `x`.
    func neighbours(ofLogWidth x: CGFloat) -> Set<Int> {
        neighbours(of: nearestColumns(toLogWidth: x))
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

    /// How far `x` is from the log widths at which `columns` has weight.
    func lead(of columns: Int, fromLogWidth x: CGFloat) -> CGFloat {
        func band(_ wide: Int) -> (midpoint: CGFloat, halfWidth: CGFloat) {
            let a = logWidth(columns: wide)
            let b = logWidth(columns: wide + 1)
            return ((a + b) / 2, min(Self.crossfadeHalfWidth, max(a - b, 0) / 4))
        }
        // Wider items than `upper` belong to fewer columns; narrower than
        // `lower`, to more.
        var upper = CGFloat.infinity
        var lower = -CGFloat.infinity
        if columns > columnRange.lowerBound {
            let edge = band(columns - 1)
            upper = edge.midpoint + edge.halfWidth
        }
        if columns < columnRange.upperBound {
            let edge = band(columns)
            lower = edge.midpoint - edge.halfWidth
        }
        return max(x - upper, lower - x, 0)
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

    /// The frame for `state`. `warming` adds arrangements at zero weight so
    /// their cells exist before they fade in.
    func frame(
        for state: ExploreGalleryZoomState,
        warming: Set<Int> = []
    ) -> ExploreGalleryZoomFrame {
        let x = effectiveLogWidth(state)
        let shares = self.weights(forLogWidth: x)
        let presence = self.weights(forLogWidth: x, margin: Self.prewarmMargin)
        var layers: [ExploreGalleryZoomLayer] = []
        var headerY: CGFloat = 0
        var contentHeight: CGFloat = 0
        var heaviest: CGFloat = -1
        for (index, columns) in columnRange.enumerated() {
            let weight = shares[index]
            guard weight > 0 || presence[index] > 0 || warming.contains(columns) else { continue }
            let pose = pose(of: columns, in: state)
            layers.append(ExploreGalleryZoomLayer(
                columns: columns,
                pose: pose,
                weight: weight,
                opacity: Self.opacity(forWeight: weight),
                lead: weight > 0 ? 0 : lead(of: columns, fromLogWidth: x)
            ))
            guard weight > 0 else { continue }
            let arrangement = self[columns]
            headerY += weight
                * (pose.scale * arrangement.gridOrigin.y + pose.translation.y - metrics.headerHeight)
            if weight > heaviest {
                heaviest = weight
                contentHeight = arrangement.contentHeight
            }
        }
        return ExploreGalleryZoomFrame(
            layers: layers,
            headerViewportY: headerY,
            contentHeight: contentHeight
        )
    }

    /// Where a zoom frame's picture is cut off at the top, in viewport
    /// points, or nil when nothing on screen is cut. A scroll draws nothing
    /// above the header, nor above the bars while the header has not passed
    /// under them (`topInset`); in a crossfade near the top of the list one
    /// arrangement's grid can reach above the header the frame draws
    /// between them. The line is only returned when it is on screen and an
    /// arrangement drawn draws above it: a line above the screen cuts
    /// nothing anyone sees.
    func clipLine(of frame: ExploreGalleryZoomFrame, topInset: CGFloat) -> CGFloat? {
        let line = min(topInset, frame.headerViewportY)
        guard line > 0 else { return nil }
        let top = frame.layers.filter { $0.opacity > 0 }
            .map { $0.pose.viewportPoint(self[$0.columns].gridOrigin).y }
            .min() ?? .infinity
        return top < line - 0.25 ? line : nil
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
    /// The top, left and bottom of the collection view's `adjustedContentInset`,
    /// the top with the search field open: the top of the scroll range.
    var topInset: CGFloat
    var leftInset: CGFloat
    var bottomInset: CGFloat
    /// The top inset with the search field collapsed into the navigation
    /// bar; nil without a search field that collapses. Between the two the
    /// field's height follows the offset, and a scroll never rests there.
    var collapsedTopInset: CGFloat?

    init(
        size: CGSize,
        topInset: CGFloat,
        leftInset: CGFloat,
        bottomInset: CGFloat,
        collapsedTopInset: CGFloat? = nil
    ) {
        self.size = size
        self.topInset = topInset
        self.leftInset = leftInset
        self.bottomInset = bottomInset
        self.collapsedTopInset = collapsedTopInset
    }

    /// The content offsets at which content `contentHeight` tall rests.
    func offsetRange(contentHeight: CGFloat) -> ClosedRange<CGFloat> {
        let minimum = -topInset
        return minimum...max(minimum, contentHeight - size.height + bottomInset)
    }

    /// The valid content offset closest to `offsetY` for `contentHeight`,
    /// on the pixel grid. An offset at which the search field would be part
    /// open goes to the nearer of open and collapsed, as a scroll that ends
    /// there does.
    ///
    /// The top of the range, open and collapsed, are taken on the pixel
    /// grid, where UIKit rests a scroll's offset: the insets come from
    /// frames converted between views and can be a hair off it (131.99999
    /// for 132). Read as they come, that hair put the top a pixel lower
    /// (-131.667), and a search field that opened after a zoom stopped a
    /// pixel short and moved again when the next reading said 132.
    func restOffset(y offsetY: CGFloat, contentHeight: CGFloat, displayScale: CGFloat) -> CGPoint {
        let scale = max(displayScale, 1)
        func onPixel(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let open = -onPixel(topInset)
        let collapsed = -onPixel(collapsedTopInset ?? topInset)
        let range = open...max(open, offsetRange(contentHeight: contentHeight).upperBound)
        var clamped = min(max(offsetY, range.lowerBound), range.upperBound)
        if clamped > open, clamped < collapsed {
            clamped = min(clamped - open < collapsed - clamped ? open : collapsed, range.upperBound)
        }
        var rounded = (clamped * scale).rounded() / scale
        if rounded > range.upperBound {
            rounded = floor(clamped * scale) / scale
        }
        if rounded < range.lowerBound {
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

    /// A critically damped spring with angular frequency `omega`.
    static func critical(omega: Double) -> ExploreGallerySpring {
        ExploreGallerySpring(response: 2 * Double.pi / max(omega, 0.01), dampingRatio: 1)
    }

    /// The displacement from the target and its velocity at `time`, for an
    /// initial displacement `x0` and velocity `v0`.
    func evaluate(x0: Double, v0: Double, time t: Double) -> (value: Double, velocity: Double) {
        let omega = angularFrequency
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
///
/// Near the top of the scroll range the height follows the grid's top edge
/// instead of the anchor (see `holdsTop`): the top edge drives the
/// search field and the bars, which a scroll that springs back to its top
/// never carries past it and back.
struct ExploreGallerySettle: Equatable, Sendable {
    let columns: Int
    /// A rest point of `columns`; the spring moves its viewport position.
    let anchor: CGPoint
    /// Where the other arrangements sit, relative to `columns`.
    let placements: [Int: CGPoint]
    let links: [Int: ExploreGalleryZoomLink]
    /// (log scale, anchor viewport x, anchor viewport y) at release.
    private(set) var start: SIMD3<Double>
    private(set) var velocity: SIMD3<Double>
    private(set) var target: SIMD3<Double>
    /// The content offset of the rest pose this settle ends in.
    private(set) var restOffset: CGPoint
    /// The content offset the settle aims for before it is clamped to the
    /// scrollable range: the one that holds the anchor where it was
    /// released, moved on by a one-finger fling's glide.
    let releaseOffsetY: CGFloat
    let contentHeight: CGFloat
    let spring: ExploreGallerySpring
    /// The motion of the anchor's height: `spring`, or for a one-finger
    /// fling a critically damped glide that slows down like a scroll view.
    private(set) var verticalSpring: ExploreGallerySpring
    /// True for the release of a one-finger drag: its vertical speed carries
    /// the grid on as a scroll view's deceleration would.
    private(set) var glides: Bool
    /// True for a glide that runs into an end of the scroll range: it slows
    /// down as a scroll view's deceleration does until it reaches the end,
    /// carries on past it at the speed it has left, and springs back, as a
    /// scroll view bounces (see `glide(x0:v0:omega:time:)`). Not with Reduce
    /// Motion, whose settle never overshoots: the glide then slows down
    /// faster and stops at the end.
    private(set) var bounces = false
    let displayScale: CGFloat
    /// True when the settle rests near the top of the scroll range (see
    /// `holdsTop(restOffset:viewport:spring:)`). The vertical spring then
    /// moves the top edge of the arrangement it rests in (`topReach`),
    /// where a frame draws the header once the crossfade is over, which
    /// sets the offset the bars follow; the anchor's height follows from it
    /// and the scale. That spring is critically damped: the top edge comes
    /// to rest without passing it, as a scroll view springing back to its
    /// top does, so the bars never move away from their rest once the grid
    /// has reached its rest offset. The scale keeps its own spring.
    private(set) var holdsTop: Bool
    /// The rest height of the top edge of the arrangement it rests in.
    let gridTop: CGFloat

    /// `UIScrollView.DecelerationRate.normal` (0.998 per millisecond) as a
    /// time constant: a fling travels its speed times this far.
    static let glideTimeConstant: Double = 1 / (1_000 * log(1 / 0.998))
    /// Slower than this, a one-finger release does not glide.
    static let minimumGlideSpeed: CGFloat = 60
    /// A glide slower than this, in points per second, stops where it is,
    /// as a scroll view's deceleration does, instead of creeping on toward
    /// its projected end for seconds.
    static let glideStopSpeed: Double = 10

    init(
        releasing state: ExploreGalleryZoomState,
        referencePoint: CGPoint,
        velocity: ExploreGalleryVelocity,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport,
        spring: ExploreGallerySpring,
        columns requestedColumns: Int? = nil,
        glides: Bool = false
    ) {
        let logWidth = arrangements.effectiveLogWidth(state)
        let columns = requestedColumns.map(arrangements.clamped)
            ?? arrangements.settleColumns(logWidth: logWidth, velocity: velocity.logWidth)
        // The arrangement it settles in, and the ones the spring may carry it
        // toward, are placed now from the frame at release.
        let warming = Set([columns - 1, columns, columns + 1].map(arrangements.clamped))
        let aligned = arrangements.aligned(state, reference: referencePoint, warming: warming)
        let rebased = arrangements.rebased(aligned, to: columns)
        let anchor = rebased.pose.restPoint(referencePoint)
        let glides = glides && abs(velocity.point.dy) >= Self.minimumGlideSpeed
        let glide = glides ? velocity.point.dy * CGFloat(Self.glideTimeConstant) : 0
        releaseOffsetY = anchor.y - referencePoint.y - glide
        contentHeight = arrangements[columns].contentHeight
        let restOffset = viewport.restOffset(
            y: releaseOffsetY,
            contentHeight: contentHeight,
            displayScale: arrangements.metrics.displayScale
        )
        self.columns = columns
        self.anchor = anchor
        placements = rebased.placements
        links = rebased.links
        let start = SIMD3(Double(log(rebased.pose.scale)), Double(referencePoint.x), Double(referencePoint.y))
        let target = SIMD3(0, Double(anchor.x - restOffset.x), Double(anchor.y - restOffset.y))
        let releaseVelocity = SIMD3(
            Double(velocity.logWidth), Double(velocity.point.dx), Double(velocity.point.dy)
        )
        self.glides = glides
        // A glide from inside the scroll range whose projection ends past it.
        let range = viewport.offsetRange(contentHeight: contentHeight)
        let unprojected = anchor.y - referencePoint.y
        bounces = glides && spring.dampingRatio < 1
            && range.contains(unprojected)
            && !range.contains(releaseOffsetY)
        gridTop = arrangements[columns].gridOrigin.y
        holdsTop = Self.holdsTop(restOffset: restOffset, viewport: viewport, spring: spring)
        self.start = start
        self.target = target
        self.restOffset = restOffset
        self.spring = spring
        self.velocity = releaseVelocity
        verticalSpring = spring
        displayScale = arrangements.metrics.displayScale
        let vertical = verticalMotion(start: start, velocity: releaseVelocity)
        verticalSpring = Self.verticalSpring(
            glides: glides,
            displacement: vertical.displacement,
            velocity: vertical.velocity,
            spring: spring,
            holdsTop: holdsTop
        )
        self.velocity = startVelocity(releaseVelocity, from: start)
    }

    /// The spring of each component.
    private var springs: [ExploreGallerySpring] { [spring, spring, verticalSpring] }

    /// A glide toward the target that starts at the release speed and slows
    /// down exponentially, like a scroll view, reaching the target without
    /// passing it. When the scrollable range ends before the glide would,
    /// it slows down faster. Without a glide, the settle's own spring, or
    /// near the top of the scroll range (`holdsTop`) one as fast that does
    /// not overshoot.
    static func verticalSpring(
        glides: Bool,
        displacement x0: Double,
        velocity v0: Double,
        spring: ExploreGallerySpring,
        holdsTop: Bool = false
    ) -> ExploreGallerySpring {
        guard glides, x0 * v0 < 0 else {
            return holdsTop && spring.dampingRatio < 1 ? .critical(omega: spring.angularFrequency) : spring
        }
        return .critical(omega: max(1 / glideTimeConstant, abs(v0 / x0)))
    }

    /// How far below the bars' collapsed rest offset a settle may rest and
    /// still move the grid's top edge rather than the anchor, as a share of
    /// the viewport's height: the top edge is then at most this far above
    /// the screen, and the anchor's overshoot could still reach the bars.
    static let topReach: CGFloat = 0.25

    /// True when a settle that rests at `restOffset` moves the grid's top
    /// edge (see `holdsTop`): at the top of the scroll range, with the
    /// search field collapsed, or a little further down. A spring that does
    /// not overshoot (Reduce Motion) keeps the anchor: it carries nothing
    /// far past its rest.
    static func holdsTop(
        restOffset: CGPoint,
        viewport: ExploreGalleryViewport,
        spring: ExploreGallerySpring
    ) -> Bool {
        guard spring.dampingRatio < 1 else { return false }
        let collapsed = -(viewport.collapsedTopInset ?? viewport.topInset)
        return restOffset.y <= collapsed + viewport.size.height * topReach
    }

    /// How far below the anchor a frame at log scale `logScale` draws the
    /// top edge of the arrangement the settle rests in. Once the crossfade
    /// is over that is where the frame draws the header. (During it the
    /// header lies between the arrangements' top edges, weighted; moving
    /// that line instead would jerk the content as the weights change.)
    func topReach(_ logScale: Double) -> Double {
        exp(logScale) * Double(gridTop - anchor.y)
    }

    /// The derivative of `topReach` by the log scale.
    func topReachSlope(_ logScale: Double) -> Double {
        topReach(logScale)
    }

    /// The vertical spring's displacement from its target and its velocity:
    /// the anchor's, or with `holdsTop` the grid's top edge's.
    func verticalMotion(
        start: SIMD3<Double>,
        velocity: SIMD3<Double>
    ) -> (displacement: Double, velocity: Double) {
        guard holdsTop else { return (start.z - target.z, velocity.z) }
        return (
            start.z + topReach(start.x) - (target.z + topReach(0)),
            velocity.z + velocity.x * topReachSlope(start.x)
        )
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
        settle.holdsTop = Self.holdsTop(restOffset: restOffset, viewport: viewport, spring: spring)
        settle.bounces = false
        let vertical = settle.verticalMotion(start: value, velocity: rate)
        settle.verticalSpring = Self.verticalSpring(
            glides: glides,
            displacement: vertical.displacement,
            velocity: vertical.velocity,
            spring: spring,
            holdsTop: settle.holdsTop
        )
        settle.velocity = settle.startVelocity(rate, from: value)
        return settle
    }

    /// The velocity a settle starts with from `start`. A critically damped
    /// spring (Reduce Motion, and the top edge's near the top) still passes
    /// its target once when it starts toward it faster than omega times the
    /// distance; those promise no overshoot, so such a start is slowed to
    /// that speed. Other springs keep the velocity. With `holdsTop` the
    /// vertical spring moves the grid's top edge, so the speed it limits is
    /// the top edge's.
    func startVelocity(_ velocity: SIMD3<Double>, from start: SIMD3<Double>) -> SIMD3<Double> {
        func slowed(_ speed: Double, distance: Double, spring: ExploreGallerySpring) -> Double {
            let omega = spring.angularFrequency
            guard spring.dampingRatio >= 1, distance * speed < 0, abs(speed) > omega * abs(distance) else {
                return speed
            }
            return -omega * distance
        }
        let springs = springs
        var result = velocity
        for index in 0..<2 {
            result[index] = slowed(result[index], distance: start[index] - target[index], spring: springs[index])
        }
        let vertical = verticalMotion(start: start, velocity: result)
        result.z += slowed(vertical.velocity, distance: vertical.displacement, spring: springs[2]) - vertical.velocity
        return result
    }

    /// The vertical motion's displacement from its target and velocity at
    /// `time`: the vertical spring's, or a glide that bounces off an end.
    private func verticalEvaluate(x0: Double, v0: Double, time: Double) -> (value: Double, velocity: Double) {
        if bounces {
            return Self.glide(x0: x0, v0: v0, omega: spring.angularFrequency, time: time)
        }
        return verticalSpring.evaluate(x0: x0, v0: v0, time: time)
    }

    /// A scroll view's deceleration that runs into the end of its range: the
    /// displacement `x0` from the end and the speed `v0` toward it decay
    /// with `glideTimeConstant` until the end is reached; from there a
    /// critically damped spring of `omega` carries it past by the speed it
    /// has left and back, as a scroll view bounces. A glide that does not
    /// reach the end only slows down.
    static func glide(x0: Double, v0: Double, omega: Double, time t: Double) -> (value: Double, velocity: Double) {
        let tau = glideTimeConstant
        // The share of the speed left when the end is reached.
        let left = v0 == 0 ? 0 : 1 + x0 / (v0 * tau)
        guard left > 0, left < 1 else {
            let decay = exp(-t / tau)
            return (x0 + v0 * tau * (1 - decay), v0 * decay)
        }
        let reach = -tau * log(left)
        if t <= reach {
            let decay = exp(-t / tau)
            return (x0 + v0 * tau * (1 - decay), v0 * decay)
        }
        let speed = v0 * left
        let s = t - reach
        let decay = exp(-omega * s)
        return (speed * s * decay, speed * (1 - omega * s) * decay)
    }

    /// (log scale, anchor viewport x, anchor viewport y) and their velocities.
    func components(at time: Double) -> (value: SIMD3<Double>, velocity: SIMD3<Double>) {
        var value = SIMD3<Double>()
        var rate = SIMD3<Double>()
        let springs = springs
        for index in 0..<2 {
            let result = springs[index].evaluate(
                x0: start[index] - target[index],
                v0: velocity[index],
                time: max(time, 0)
            )
            value[index] = target[index] + result.value
            rate[index] = result.velocity
        }
        let vertical = verticalMotion(start: start, velocity: velocity)
        let result = verticalEvaluate(x0: vertical.displacement, v0: vertical.velocity, time: max(time, 0))
        if holdsTop {
            // The top edge rests `topReach(0)` below the anchor's target;
            // the anchor is drawn `topReach(log scale)` above the edge.
            value.z = target.z + topReach(0) + result.value - topReach(value.x)
            rate.z = result.velocity - rate.x * topReachSlope(value.x)
        } else {
            value.z = target.z + result.value
            rate.z = result.velocity
        }
        return (value, rate)
    }

    /// Where the anchor is drawn `time` seconds after release.
    func anchorPoint(at time: Double) -> CGPoint {
        let value = components(at: time).value
        return CGPoint(x: value.y, y: value.z)
    }

    /// How far the settle has come at `time`: 0 at its start, 1 at rest.
    /// One minus the largest share of a component's starting distance that
    /// is still to go; a spring that passes its target counts as there.
    func progress(at time: Double) -> Double {
        let value = components(at: time).value
        let tolerance = SIMD3(1e-6, 1e-3, 1e-3)
        var remaining = 0.0
        for index in 0..<3 {
            let distance = abs(start[index] - target[index])
            guard distance > tolerance[index] else { continue }
            let left = (value[index] - target[index]) * (start[index] - target[index]) / distance
            remaining = max(remaining, left / distance)
        }
        return min(max(1 - remaining, 0), 1)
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
            placements: placements,
            links: links
        )
    }

    var restState: ExploreGalleryZoomState {
        ExploreGalleryZoomState(
            columns: columns,
            pose: .rest(boundsOrigin: restOffset),
            placements: placements,
            links: links
        )
    }

    /// True for a glide that has slowed below `glideStopSpeed` once the
    /// scale and the sideways motion have settled: it then ends where it is
    /// (`stopped(at:)`). Never for one that bounces: it comes to rest at
    /// the end of the range.
    func glideHasStopped(at time: Double) -> Bool {
        guard glides, !bounces else { return false }
        let (value, rate) = components(at: time)
        let pixel = 1 / Double(max(displayScale, 1))
        let pointTolerance = pixel / 4
        let scaleTolerance = pointTolerance / 1_000
        let error = value - target
        return abs(rate.z) < Self.glideStopSpeed
            && abs(error.x) < scaleTolerance
            && abs(error.y) < pointTolerance
            && abs(rate.x) < scaleTolerance * spring.angularFrequency
            && abs(rate.y) < pointTolerance * spring.angularFrequency
    }

    /// This settle ending at `time` where it is: its rest offset is the
    /// whole pixel nearest the offset drawn at `time`, inside the
    /// scrollable range of `viewport`. The rest pose is then within half a
    /// pixel of the frame drawn at `time`, unless the search field would be
    /// part open there: the returned settle then starts at rest from
    /// `time`'s position and springs to the nearer of open and collapsed,
    /// as a scroll that stops there does.
    func stopped(at time: Double, viewport: ExploreGalleryViewport) -> ExploreGallerySettle {
        let value = components(at: time).value
        var settle = self
        settle.restOffset = viewport.restOffset(
            y: anchor.y - CGFloat(value.z),
            contentHeight: contentHeight,
            displayScale: displayScale
        )
        settle.start = value
        settle.velocity = .zero
        settle.target = SIMD3(0, Double(anchor.x - settle.restOffset.x), Double(anchor.y - settle.restOffset.y))
        settle.glides = false
        settle.bounces = false
        settle.holdsTop = Self.holdsTop(restOffset: settle.restOffset, viewport: viewport, spring: spring)
        settle.verticalSpring = Self.verticalSpring(
            glides: false, displacement: 0, velocity: 0, spring: spring, holdsTop: settle.holdsTop
        )
        return settle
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
        let error = value - target
        return abs(error.x) < scaleTolerance
            && abs(error.y) < pointTolerance
            && abs(error.z) < pointTolerance
            && abs(rate.x) < scaleTolerance * spring.angularFrequency
            && abs(rate.y) < pointTolerance * spring.angularFrequency
            && abs(rate.z) < pointTolerance * verticalSpring.angularFrequency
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

/// One finger on a zoom that has not come to rest: one that landed while a
/// settle or a glide still moved the grid, or the one left when the other
/// finger of a pinch lifted. One finger scrolls, as in the Photos grid: it
/// takes only the grid's height. The scale and the position across go on
/// springing to the rest pose of `settle`'s arrangement, as the settle
/// moves them, so the finger always ends up scrolling a grid at rest and
/// nothing slides across when it lifts. (A finger that took the grid used
/// to stop the zoom where it was: it then scrolled a magnified grid, off
/// centre and cut off at both sides, which shrank and slid sideways once it
/// lifted.)
///
/// Up and down the finger moves the grid as a scroll view does: one to one
/// inside the scroll range of the arrangement it rests in, and past either
/// end against `UIScrollView`'s rubber band.
struct ExploreGalleryFingerScroll: Equatable, Sendable {
    /// Carries the scale (its first component) and the position across (its
    /// second) to rest; its time 0 is `origin` on the gallery's clock. Its
    /// height is the finger's.
    let settle: ExploreGallerySettle
    let origin: Double
    /// The rest point of `settle.columns` the finger holds.
    let held: CGPoint
    /// The finger's height when it took the grid.
    let fingerStart: CGFloat
    /// The content offset at rest scale that draws `held` where it was when
    /// the finger took the grid (`held.y` less its height on screen), before
    /// the rubber band: the finger's travel moves it.
    let rawOffsetStart: CGFloat
    /// The rest offsets of `settle.columns`; nil without a viewport to rest
    /// in (no rubber band).
    let range: ClosedRange<CGFloat>?
    /// The viewport's height: the rubber band's dimension.
    let dimension: CGFloat

    /// `drawn`: the state on screen when the finger takes the grid; the
    /// finger holds the content under `finger` there.
    init(
        settle: ExploreGallerySettle,
        origin: Double,
        drawn: ExploreGalleryZoomState,
        finger: CGPoint,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport?
    ) {
        self.settle = settle
        self.origin = origin
        let pose = arrangements.pose(of: settle.columns, in: drawn)
        held = pose.restPoint(finger)
        fingerStart = finger.y
        if let viewport, viewport.size.height > 0 {
            range = viewport.offsetRange(contentHeight: settle.contentHeight)
            dimension = viewport.size.height
        } else {
            range = nil
            dimension = 0
        }
        // The rubber band's own position for the offset on screen, so taking
        // the grid while it is past an end moves nothing.
        rawOffsetStart = Self.unbanded(held.y - finger.y, range: range, dimension: dimension)
    }

    /// The same settle, taken over by another finger at `finger`: it holds
    /// the content under that finger in `drawn`.
    func retaken(
        by finger: CGPoint,
        drawn: ExploreGalleryZoomState,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport?
    ) -> ExploreGalleryFingerScroll {
        ExploreGalleryFingerScroll(
            settle: settle, origin: origin, drawn: drawn, finger: finger,
            arrangements: arrangements, viewport: viewport
        )
    }

    /// The content offset at rest scale that draws `held` at the height it
    /// is drawn for a finger at `fingerY`: the finger's travel, with the
    /// rubber band past the ends of the scroll range. Where the bars go.
    func offset(fingerY: CGFloat) -> CGFloat {
        Self.banded(rawOffsetStart - (fingerY - fingerStart), range: range, dimension: dimension)
    }

    /// The scale (log) and the position across of `settle`'s anchor at
    /// `clock`, with their rates. Within a quarter pixel of rest they are
    /// rest exactly, so the scroll ends on the rest pose.
    func lateral(at clock: Double) -> (value: SIMD2<Double>, velocity: SIMD2<Double>) {
        let time = clock - origin
        if isLateralSettled(at: clock) {
            return (SIMD2(settle.target.x, settle.target.y), .zero)
        }
        let (value, rate) = settle.components(at: max(time, 0))
        return (SIMD2(value.x, value.y), SIMD2(rate.x, rate.y))
    }

    /// True once the scale and the position across are within a quarter
    /// pixel of rest and too slow to leave it.
    func isLateralSettled(at clock: Double) -> Bool {
        let (value, rate) = settle.components(at: max(clock - origin, 0))
        let pointTolerance = 1 / Double(max(settle.displayScale, 1)) / 4
        let scaleTolerance = pointTolerance / 1_000
        let omega = settle.spring.angularFrequency
        return abs(value.x - settle.target.x) < scaleTolerance
            && abs(value.y - settle.target.y) < pointTolerance
            && abs(rate.x) < scaleTolerance * omega
            && abs(rate.y) < pointTolerance * omega
    }

    /// The state for a finger at `fingerY` at `clock`.
    func state(fingerY: CGFloat, clock: Double) -> ExploreGalleryZoomState {
        let lateral = lateral(at: clock).value
        let scale = CGFloat(exp(lateral.x))
        let heldY = held.y - offset(fingerY: fingerY)
        return ExploreGalleryZoomState(
            columns: settle.columns,
            pose: ExploreGalleryPose(
                scale: scale,
                translation: CGPoint(x: CGFloat(lateral.y) - scale * settle.anchor.x, y: heldY - scale * held.y)
            ),
            placements: settle.placements,
            links: settle.links
        )
    }

    /// Where `held` is drawn for a finger at `fingerY`: under it, less the
    /// rubber band.
    func heldViewportY(fingerY: CGFloat) -> CGFloat {
        held.y - offset(fingerY: fingerY)
    }

    /// `UIScrollView`'s rubber band: past the end of the scroll range an
    /// offset moves `(1 - 1 / (x * 0.55 / d + 1)) * d` for the finger's `x`.
    static let rubberBandStiffness: CGFloat = 0.55

    static func banded(_ raw: CGFloat, range: ClosedRange<CGFloat>?, dimension d: CGFloat) -> CGFloat {
        guard let range, d > 0 else { return raw }
        func band(_ x: CGFloat) -> CGFloat { (1 - 1 / (x * rubberBandStiffness / d + 1)) * d }
        if raw < range.lowerBound {
            return range.lowerBound - band(range.lowerBound - raw)
        }
        if raw > range.upperBound {
            return range.upperBound + band(raw - range.upperBound)
        }
        return raw
    }

    static func unbanded(_ offset: CGFloat, range: ClosedRange<CGFloat>?, dimension d: CGFloat) -> CGFloat {
        guard let range, d > 0 else { return offset }
        func inverse(_ y: CGFloat) -> CGFloat {
            let y = min(y, d * 0.999)
            return d / rubberBandStiffness * y / (d - y)
        }
        if offset < range.lowerBound {
            return range.lowerBound - inverse(range.lowerBound - offset)
        }
        if offset > range.upperBound {
            return range.upperBound + inverse(offset - range.upperBound)
        }
        return offset
    }
}

/// Turns touch positions into zoom states. Two touches set the scale from
/// their distance and the position from their centroid. One touch scrolls
/// (`ExploreGalleryFingerScroll`): it moves the grid up and down with it and
/// never across, while the zoom settles to rest under it (see "Explore never
/// scrolls sideways" at the top of this file). A change in the number of
/// touches re-anchors without moving anything on screen.
struct ExploreGalleryPinchTracker: Equatable, Sendable {
    private(set) var state: ExploreGalleryZoomState
    /// The rest point (in `state.columns`) held under `referencePoint`.
    private(set) var anchor: CGPoint
    /// The centroid of two touches. With one touch, where the content the
    /// finger holds is drawn: at the finger's height (less the rubber band),
    /// and across where the settle under it has carried that content.
    private(set) var referencePoint: CGPoint
    /// While one finger is down.
    private(set) var scroll: ExploreGalleryFingerScroll?
    /// Where a settle under one finger rests, and how it springs.
    let viewport: ExploreGalleryViewport?
    let spring: ExploreGallerySpring
    /// The gallery's clock at the last update: when its picture reaches the
    /// screen. One finger's settle runs on it.
    private(set) var clock: Double
    private(set) var touches: [CGPoint]
    /// The log item width the fingers ask for, before the rubber band.
    private(set) var rawLogWidth: CGFloat
    /// The finger distance and raw log width when the current pair of
    /// touches was first seen.
    private(set) var startDistance: CGFloat
    private(set) var startRawLogWidth: CGFloat
    /// The arrangements either side of the one nearest the drawn width;
    /// their cells are built ahead, a few per frame.
    private(set) var warming: Set<Int>
    private var samples: [Sample] = []

    private struct Sample: Equatable, Sendable {
        let time: Double
        let logWidth: CGFloat
        let point: CGPoint
    }

    /// How far back the release velocity looks at most.
    static let velocityWindow: Double = 0.1
    /// The release velocity's span in touch intervals: the last few, so
    /// fingers that slow before they lift release at the speed they lifted
    /// with, as UIKit's gesture velocities do, and the release frame does
    /// not lurch ahead of their last step.
    static let velocityIntervals: Double = 2.5

    /// `settle`: the settle the touches grab and its time 0 on the clock,
    /// which one finger lets run on under it. `clock`: the gallery's clock
    /// now (`time` when nil). `viewport`: where a settle rests, for the
    /// rubber band under one finger (none without it).
    init(
        state: ExploreGalleryZoomState,
        touches: [CGPoint],
        time: Double,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport? = nil,
        spring: ExploreGallerySpring = .standard,
        settle: (settle: ExploreGallerySettle, origin: Double)? = nil,
        clock: Double? = nil
    ) {
        let touches = Array(touches.prefix(2))
        self.touches = touches
        self.viewport = viewport
        self.spring = spring
        self.clock = clock ?? time
        let referencePoint = Self.reference(of: touches)
        self.referencePoint = referencePoint
        rawLogWidth = arrangements.unrubberBanded(arrangements.effectiveLogWidth(state))
        startRawLogWidth = rawLogWidth
        startDistance = Self.distance(of: touches)
        let warming = arrangements.neighbours(ofLogWidth: arrangements.effectiveLogWidth(state))
        self.warming = warming
        let aligned = arrangements.aligned(state, reference: referencePoint, warming: warming)
        self.state = aligned
        anchor = aligned.pose.restPoint(referencePoint)
        samples = [Sample(
            time: time,
            logWidth: arrangements.effectiveLogWidth(state),
            point: referencePoint
        )]
        if touches.count == 1 {
            // One finger: the settle it grabbed runs on under it, or one
            // from here to rest.
            let grabbed = settle ?? (
                Self.settle(from: state, reference: referencePoint, velocity: .zero, arrangements: arrangements,
                            viewport: viewport, spring: spring),
                self.clock
            )
            // The picture on screen is the settle's at `clock`.
            let drawn = grabbed.settle.state(at: max(self.clock - grabbed.origin, 0))
            startScroll(grabbed, drawn: drawn, finger: touches[0], arrangements: arrangements)
            self.warming = [grabbed.settle.columns]
            samples = [Sample(time: time, logWidth: arrangements.effectiveLogWidth(self.state), point: self.referencePoint)]
        }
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
        replacingTouches: Bool = false,
        clock: Double? = nil
    ) -> ExploreGalleryZoomState {
        let current = Array(newTouches.prefix(2))
        guard !current.isEmpty else { return state }
        self.clock = clock ?? time
        if current.count == touches.count, !replacingTouches {
            move(to: current, time: time, arrangements: arrangements)
        } else if touches.count == 2, current.count == 1 {
            // A finger lifted: the pinch is released under the remaining
            // finger, which holds the content under its last position, then
            // scrolls.
            let remaining = Self.nearest(of: touches, to: current[0])
            let settle = Self.settle(
                from: state, reference: referencePoint, velocity: releaseVelocity(at: time),
                arrangements: arrangements, viewport: viewport, spring: spring
            )
            rebase(on: [remaining], arrangements: arrangements, time: time)
            // The settle's first picture is the pinch's last, expressed on
            // the arrangement it rests in.
            startScroll((settle, self.clock), drawn: settle.state(at: 0), finger: remaining, arrangements: arrangements)
            move(to: current, time: time, arrangements: arrangements)
        } else if touches.count == 1, current.count == 2 {
            // A finger landed: first follow the finger that stayed down, then
            // measure the new pair from here.
            let staying = Self.nearest(of: current, to: touches[0])
            move(to: [staying], time: time, arrangements: arrangements)
            scroll = nil
            rebase(on: current, arrangements: arrangements, time: time)
        } else if current.count == 1, let scroll {
            // Another finger took over from the one that lifted: the settle
            // runs on under it, from the picture on screen.
            let drawn = state
            rebase(on: current, arrangements: arrangements, time: time)
            startScroll((scroll.settle, scroll.origin), drawn: drawn, finger: current[0], arrangements: arrangements)
        } else {
            rebase(on: current, arrangements: arrangements, time: time)
        }
        if let scroll {
            // Under one finger the zoom settles: its own arrangement is the
            // one to have built, as in a settle.
            warming = [scroll.settle.columns]
            return state
        }
        warming = Self.warming(for: arrangements.effectiveLogWidth(state), velocity: releaseVelocity(at: time),
                               arrangements: arrangements)
        let base = state.columns
        state = arrangements.aligned(state, reference: referencePoint, warming: warming)
        if state.columns != base {
            // The frame moved to another base arrangement: hold the same
            // content, as a rest point of the new base.
            anchor = state.pose.restPoint(referencePoint)
        }
        return state
    }

    /// The arrangements to build ahead at log width `x`: the ones either
    /// side of the nearest, and every one up to the arrangement a release
    /// would settle in if the fingers went on at `velocity` for another
    /// `releaseProjection`. A fast pinch reaches that one, or releases into
    /// it, a few frames after it becomes a neighbour, too soon to build a
    /// screenful of cells in. The ones in between are built too, so each
    /// joins from its neighbour and every crossfade on the way shares the
    /// row under the fingers.
    static func warming(
        for x: CGFloat,
        velocity: ExploreGalleryVelocity,
        arrangements: ExploreGalleryArrangements
    ) -> Set<Int> {
        var warming = arrangements.neighbours(ofLogWidth: x)
        let nearest = arrangements.nearestColumns(toLogWidth: x)
        let ahead = x + ExploreGalleryArrangements.releaseProjection * velocity.logWidth
        let target = arrangements.settleColumns(logWidth: ahead, velocity: velocity.logWidth)
        if target != nearest {
            warming.formUnion(min(nearest, target)...max(nearest, target))
            warming.remove(nearest)
        }
        return warming
    }

    /// The state under one finger at `clock` with the finger where it last
    /// was: the settle under it moves on between touches. Takes no velocity
    /// sample (no touch moved).
    @discardableResult
    mutating func advance(clock: Double, arrangements: ExploreGalleryArrangements) -> ExploreGalleryZoomState {
        guard let scroll, let finger = touches.first else { return state }
        self.clock = clock
        apply(scroll, fingerY: finger.y, arrangements: arrangements)
        return state
    }

    /// The content offset at rest scale for the finger's height (with the
    /// rubber band): where the bars go under one finger. Nil with two.
    var scrollOffset: CGFloat? {
        guard let scroll, let finger = touches.first else { return nil }
        return scroll.offset(fingerY: finger.y)
    }

    /// How far the content the finger holds lags it, in points: the rubber
    /// band past an end of the scroll range. Zero with two fingers.
    var scrollBand: CGFloat {
        guard let scroll, let finger = touches.first else { return 0 }
        return finger.y - scroll.heldViewportY(fingerY: finger.y)
    }

    /// Under one finger past an end of the scroll range: how far the finger
    /// pulls past it (the offset it asks for less the end, negative past
    /// the top), how far the offset moves past it (the rubber band), and
    /// the band's dimension. Nil with two fingers or no scroll range.
    var scrollPull: (raw: CGFloat, banded: CGFloat, dimension: CGFloat)? {
        guard let scroll, let finger = touches.first, let range = scroll.range else { return nil }
        let raw = scroll.rawOffsetStart - (finger.y - scroll.fingerStart)
        let end = min(max(raw, range.lowerBound), range.upperBound)
        return (raw - end, scroll.offset(fingerY: finger.y) - end, scroll.dimension)
    }

    /// True while one finger is down and the settle under it is not yet at
    /// rest at `clock`: its frames move without a touch.
    func scrollSettles(at clock: Double) -> Bool {
        guard let scroll else { return false }
        return !scroll.isLateralSettled(at: clock)
    }

    /// What a release at `time` (the touches' clock) hands the settle, its
    /// picture at `clock` (the gallery's): with two fingers the pinch as it
    /// is; with one, the settle under it carried on to `clock`, the finger's
    /// vertical speed for its glide, and the arrangement it rests in.
    func release(
        at time: Double,
        clock: Double,
        arrangements: ExploreGalleryArrangements
    ) -> (state: ExploreGalleryZoomState, referencePoint: CGPoint, velocity: ExploreGalleryVelocity, columns: Int?) {
        let velocity = releaseVelocity(at: time)
        guard let scroll, let finger = touches.first else {
            return (state, referencePoint, velocity, nil)
        }
        let lateral = scroll.lateral(at: clock)
        let state = scroll.state(fingerY: finger.y, clock: clock)
        let reference = CGPoint(x: CGFloat(lateral.value.y), y: scroll.heldViewportY(fingerY: finger.y))
        return (
            state,
            reference,
            ExploreGalleryVelocity(
                logWidth: CGFloat(lateral.velocity.x),
                point: CGVector(dx: CGFloat(lateral.velocity.y), dy: velocity.point.dy)
            ),
            scroll.settle.columns
        )
    }

    /// A settle released from `state` with the touches at `reference`.
    static func settle(
        from state: ExploreGalleryZoomState,
        reference: CGPoint,
        velocity: ExploreGalleryVelocity,
        arrangements: ExploreGalleryArrangements,
        viewport: ExploreGalleryViewport?,
        spring: ExploreGallerySpring
    ) -> ExploreGallerySettle {
        ExploreGallerySettle(
            releasing: state,
            referencePoint: reference,
            velocity: velocity,
            arrangements: arrangements,
            viewport: viewport ?? ExploreGalleryViewport(
                size: CGSize(width: arrangements.metrics.contentWidth, height: 0),
                topInset: 0, leftInset: 0, bottomInset: 0
            ),
            spring: spring
        )
    }

    private mutating func startScroll(
        _ grabbed: (settle: ExploreGallerySettle, origin: Double),
        drawn: ExploreGalleryZoomState,
        finger: CGPoint,
        arrangements: ExploreGalleryArrangements
    ) {
        let scroll = ExploreGalleryFingerScroll(
            settle: grabbed.settle, origin: grabbed.origin, drawn: drawn, finger: finger,
            arrangements: arrangements, viewport: viewport
        )
        self.scroll = scroll
        touches = [finger]
        apply(scroll, fingerY: finger.y, arrangements: arrangements)
    }

    /// Draws the state of `scroll` for a finger at `fingerY` at `clock`.
    private mutating func apply(
        _ scroll: ExploreGalleryFingerScroll,
        fingerY: CGFloat,
        arrangements: ExploreGalleryArrangements
    ) {
        state = scroll.state(fingerY: fingerY, clock: clock)
        anchor = scroll.held
        referencePoint = CGPoint(
            x: state.pose.viewportPoint(scroll.held).x,
            y: scroll.heldViewportY(fingerY: fingerY)
        )
        rawLogWidth = arrangements.unrubberBanded(arrangements.effectiveLogWidth(state))
        startRawLogWidth = rawLogWidth
    }

    /// The velocity over the last `velocityIntervals` touch intervals
    /// (within `velocityWindow` of `time`), by least squares; zero when the
    /// touches were still. A finger that stops sends no touches, so the
    /// velocity also fades out once the fingers have been still for longer
    /// than about two touch intervals.
    func releaseVelocity(at time: Double) -> ExploreGalleryVelocity {
        guard let newest = samples.last else { return .zero }
        let span = min(Self.velocityWindow, Self.velocityIntervals * typicalInterval)
        let recent = samples.filter {
            newest.time - $0.time <= span + 1e-6 && time - $0.time <= Self.velocityWindow
        }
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
        let hold = CGFloat(holdFactor(at: time))
        return ExploreGalleryVelocity(
            logWidth: clamp(slope(\.logWidth), maximumLogRate) * hold,
            point: CGVector(
                dx: clamp(slope { $0.point.x }, maximumPointRate) * hold,
                dy: clamp(slope { $0.point.y }, maximumPointRate) * hold
            )
        )
    }

    /// 1 while the touches keep arriving at their usual interval, falling to
    /// 0 once no touch has moved for 3.5 intervals.
    private func holdFactor(at time: Double) -> Double {
        guard let last = samples.last else { return 0 }
        let typical = typicalInterval
        let still = time - last.time
        return min(max(1 - (still - 1.5 * typical) / (2 * typical), 0), 1)
    }

    /// The usual time between touch events: the median interval.
    private var typicalInterval: Double {
        let intervals = zip(samples, samples.dropFirst())
            .map { $1.time - $0.time }
            .filter { $0 > 0.001 }
            .sorted()
        return intervals.isEmpty ? 1.0 / 60 : intervals[intervals.count / 2]
    }

    private mutating func move(
        to current: [CGPoint],
        time: Double,
        arrangements: ExploreGalleryArrangements
    ) {
        touches = current
        if current.count == 1, let scroll {
            // One finger scrolls: it moves the grid up and down only, and the
            // settle under it carries the scale and the position across.
            apply(scroll, fingerY: current[0].y, arrangements: arrangements)
            samples.append(Sample(time: time, logWidth: arrangements.effectiveLogWidth(state), point: referencePoint))
            if samples.count > 32 {
                samples.removeFirst(samples.count - 32)
            }
            return
        }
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
        // Arrangements not on screen join again from the new fingers.
        state = arrangements.keepingVisiblePlacements(state)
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
