import UIKit

@MainActor
protocol ExploreGalleryLayoutMetricsSource: AnyObject {
    /// The metrics for the collection view's current bounds and traits.
    func galleryLayoutMetrics(for collectionView: UICollectionView) -> ExploreGalleryGridMetrics
    /// The arrangement the grid rests in for these metrics.
    func galleryLayoutRestColumns(for arrangements: ExploreGalleryArrangements) -> Int
}

/// Marks an invalidation that changes the rest arrangements (size, Dynamic
/// Type, header), as opposed to one that only moves the zoom, and one that
/// scrolls the grid away from where its cells built ahead were built.
final class ExploreGalleryLayoutInvalidationContext: UICollectionViewLayoutInvalidationContext {
    var invalidatesMetrics = false
    var invalidatesRestWarmItems = false
}

/// The Explore gallery's layout: section `n` holds every circle in the
/// arrangement with `n + 1` columns. At rest only the resting arrangement's
/// section is drawn. During a zoom each arrangement on screen is drawn
/// through its similarity pose: rest-sized cells that only change `center`,
/// `transform` and `alpha`, locked to the viewport, so whoever moves the
/// bounds origin cannot move the picture.
///
/// Cells are built ahead, a few per frame, and drawn at zero opacity until
/// they show: during a zoom for the arrangements either side of the one on
/// screen and for the cards just past the screen's edges that a shrinking
/// arrangement brings in; at rest for the cards the arrangements either side
/// show first when a pinch brings them in. No frame then builds a screenful
/// of cells at once. (The collection view makes no cell for a hidden item, so
/// they are transparent instead.)
@MainActor
final class ExploreGalleryLayout: UICollectionViewLayout {
    static let headerKind = UICollectionView.elementKindSectionHeader

    weak var metricsSource: ExploreGalleryLayoutMetricsSource?
    private(set) var arrangements: ExploreGalleryArrangements?
    private(set) var restColumns = 2
    /// Non-nil while a pinch or a settle runs.
    private(set) var zoomFrame: ExploreGalleryZoomFrame?
    private var needsMetrics = true
    /// During a zoom, the items of each arrangement in the frame whose
    /// cells are built ahead: all of its built items for one drawn at zero
    /// weight, those past the screen's edges for one on screen.
    private(set) var warmItems: [Int: Set<Int>] = [:]
    /// The items each arrangement on screen drew in the last frame. An item
    /// that leaves the screen keeps its cell, transparent, while it stays
    /// within reach.
    private var shownItems: [Int: Set<Int>] = [:]
    /// Each warming arrangement's lead in the previous frame.
    private var warmLeads: [Int: CGFloat] = [:]
    /// At rest, the items of the arrangements either side of the rest one
    /// whose cells are built ahead, a few per frame toward
    /// `restWarmTarget` while the grid stays where `restWarmOrigin` is.
    private(set) var restWarmItems: [Int: Set<Int>] = [:]
    private var restWarmTarget: [Int: [Int]] = [:]
    private var restWarmOrigin: CGPoint?
    /// Cells built ahead per frame, shared by every arrangement in the frame.
    static let warmingBudget = 4
    /// Cells built ahead per frame at most, when the zoom moves so fast toward
    /// an arrangement that the budget would not finish it before it fades in.
    static let warmingLimit = 10
    /// How far past each edge of the screen, as a share of its size, a zoom
    /// keeps cells for the arrangements it draws: what an arrangement brings
    /// in as it shrinks by about a quarter.
    static let overscan: CGFloat = 0.15

    override class var invalidationContextClass: AnyClass {
        ExploreGalleryLayoutInvalidationContext.self
    }

    static func section(forColumns columns: Int) -> Int { columns - 1 }
    static func columns(forSection section: Int) -> Int { section + 1 }

    /// Shows `frame` (a zoom) or, with `nil`, the rest arrangement. A zoom
    /// takes over the cells built at rest; the rest takes over the zoom's
    /// cells of the arrangements either side, so neither builds them again.
    func setZoomFrame(_ frame: ExploreGalleryZoomFrame?, restColumns: Int? = nil) {
        if let restColumns {
            self.restColumns = restColumns
        }
        if zoomFrame == nil, frame != nil {
            warmItems = restWarmItems
            shownItems = [:]
            clearRestWarmItems()
        } else if zoomFrame != nil, frame == nil {
            keepZoomCellsAtRest()
        }
        zoomFrame = frame
        updateWarmItems()
        invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
    }

    /// Keeps each frame's cells built ahead within reach and adds a few more,
    /// nearest the middle of the screen first: `warmingBudget` in all, or for
    /// an arrangement about to fade in as many as finish it a frame before it
    /// does at the zoom's current speed, up to `warmingLimit` in all. The
    /// arrangement nearest to fading in goes first, then the cards past the
    /// edges of those on screen.
    private func updateWarmItems() {
        guard let zoomFrame, let collectionView, let arrangements else {
            warmItems = [:]
            shownItems = [:]
            warmLeads = [:]
            return
        }
        let viewport = CGRect(origin: .zero, size: collectionView.bounds.size)
        let reach = viewport.insetBy(dx: -viewport.width * Self.overscan, dy: -viewport.height * Self.overscan)
        let middle = CGPoint(x: viewport.midX, y: viewport.midY)
        // Cards past the edge of an arrangement on screen come in once it
        // shrinks by a few percent: as urgent as an arrangement about that
        // far from fading in.
        let edgeLead = -log(1 - Self.overscan) / 2
        func urgency(_ layer: ExploreGalleryZoomLayer) -> CGFloat {
            layer.weight > 0 ? edgeLead : layer.lead
        }
        var budget = Self.warmingBudget
        var limit = Self.warmingLimit
        var warm: [Int: Set<Int>] = [:]
        var shown: [Int: Set<Int>] = [:]
        var leads: [Int: CGFloat] = [:]
        for layer in zoomFrame.layers.sorted(by: { urgency($0) < urgency($1) }) {
            let arrangement = arrangements[layer.columns]
            let drawn = layer.weight > 0
            let onScreen = Set(arrangement.items(in: layer.pose.restRect(viewport)))
            // An arrangement on screen draws its cells there itself.
            let candidates = arrangement.items(in: layer.pose.restRect(reach))
                .filter { !drawn || !onScreen.contains($0) }
            let built = (warmItems[layer.columns] ?? []).union(shownItems[layer.columns] ?? [])
            var items = built.intersection(candidates)
            // The cards it shows when it fades in first, then those past the
            // edges; nearest the middle first.
            let center = layer.pose.restPoint(middle)
            let missing = candidates.filter { !items.contains($0) }.map { item in
                (item: item, later: onScreen.contains(item) ? 0 : 1,
                 distance: Self.distance(arrangement.center(ofItem: item), center))
            }.sorted { ($0.later, $0.distance) < ($1.later, $1.distance) }.map(\.item)
            var allowance = budget
            if !drawn, let previous = warmLeads[layer.columns], previous - layer.lead > 1e-5 {
                let framesLeft = layer.lead / (previous - layer.lead)
                let needed = onScreen.subtracting(items).count
                allowance = max(allowance, Int(ceil(CGFloat(needed) / max(framesLeft - 1, 1))))
            }
            let count = max(min(allowance, limit, missing.count), 0)
            items.formUnion(missing.prefix(count))
            budget = max(budget - count, 0)
            limit -= count
            warm[layer.columns] = items
            shown[layer.columns] = drawn ? onScreen : []
            if !drawn {
                leads[layer.columns] = layer.lead
            }
        }
        warmItems = warm
        shownItems = shown
        warmLeads = leads
    }

    // MARK: Building ahead at rest

    /// Asks for cells built ahead for `target`'s items (by arrangement, most
    /// wanted first) while the grid stays where it is now. Built ones that
    /// are still wanted stay; `buildRestWarmItems(count:)` adds the rest.
    func setRestWarmTarget(_ target: [Int: [Int]]) {
        guard zoomFrame == nil, let collectionView else { return }
        restWarmTarget = target.filter { $0.key != restColumns }
        restWarmOrigin = collectionView.bounds.origin
        var kept: [Int: Set<Int>] = [:]
        for (columns, items) in restWarmTarget {
            kept[columns] = (restWarmItems[columns] ?? []).intersection(items)
        }
        if kept != restWarmItems {
            restWarmItems = kept
            invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
        }
    }

    /// Builds up to `count` more cells toward the rest target, taking the
    /// arrangements in turn. Returns false once there is nothing left to
    /// build, or the grid has moved or started zooming.
    @discardableResult
    func buildRestWarmItems(count: Int) -> Bool {
        guard zoomFrame == nil, restWarmIsCurrent, !restWarmTarget.isEmpty else { return false }
        var queues = restWarmTarget.sorted { $0.key < $1.key }.map { columns, items in
            (columns: columns, items: items.filter { !(restWarmItems[columns]?.contains($0) ?? false) }[...])
        }
        var added = 0
        while added < count, queues.contains(where: { !$0.items.isEmpty }) {
            for index in queues.indices where added < count {
                guard let item = queues[index].items.popFirst() else { continue }
                restWarmItems[queues[index].columns, default: []].insert(item)
                added += 1
            }
        }
        if added > 0 {
            invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
        }
        return queues.contains { !$0.items.isEmpty }
    }

    private func clearRestWarmItems() {
        restWarmItems = [:]
        restWarmTarget = [:]
        restWarmOrigin = nil
    }

    /// At the end of a zoom: its cells of the arrangements either side of
    /// the rest one stay, transparent, for the next pinch from here.
    private func keepZoomCellsAtRest() {
        clearRestWarmItems()
        guard let collectionView, let arrangements else { return }
        var kept: [Int: Set<Int>] = [:]
        for columns in arrangements.neighbours(of: restColumns) {
            let items = (warmItems[columns] ?? []).union(shownItems[columns] ?? [])
            if !items.isEmpty {
                kept[columns] = items
            }
        }
        restWarmItems = kept
        restWarmOrigin = collectionView.bounds.origin
    }

    /// True while the grid rests where its cells built ahead were built.
    private var restWarmIsCurrent: Bool {
        guard let restWarmOrigin, let collectionView else { return false }
        let origin = collectionView.bounds.origin
        return abs(origin.x - restWarmOrigin.x) < 0.01 && abs(origin.y - restWarmOrigin.y) < 0.01
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    func invalidateMetrics() {
        let context = ExploreGalleryLayoutInvalidationContext()
        context.invalidatesMetrics = true
        invalidateLayout(with: context)
    }

    /// Recomputes the arrangements now, so a caller can read them before the
    /// next layout pass.
    func prepareMetricsIfNeeded() {
        guard needsMetrics || arrangements == nil,
              let collectionView, let metricsSource
        else { return }
        needsMetrics = false
        let arrangements = ExploreGalleryArrangements(
            metrics: metricsSource.galleryLayoutMetrics(for: collectionView)
        )
        self.arrangements = arrangements
        if zoomFrame == nil {
            restColumns = metricsSource.galleryLayoutRestColumns(for: arrangements)
        }
    }

    override func prepare() {
        super.prepare()
        prepareMetricsIfNeeded()
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.layoutPrepare)
        #endif
    }

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        let own = context as? ExploreGalleryLayoutInvalidationContext
        if context.invalidateEverything || context.invalidateDataSourceCounts || own?.invalidatesMetrics == true {
            needsMetrics = true
            // Other arrangements: nothing built ahead fits them.
            clearRestWarmItems()
            warmItems = [:]
            shownItems = [:]
            #if DEBUG
                ExploreGalleryZoomProbe.shared?.count(.fullInvalidation)
            #endif
        } else if own?.invalidatesRestWarmItems == true {
            clearRestWarmItems()
        }
        super.invalidateLayout(with: context)
    }

    override var collectionViewContentSize: CGSize {
        guard let collectionView, let arrangements else { return .zero }
        let insets = collectionView.adjustedContentInset
        let width = max(collectionView.bounds.width - insets.left - insets.right, 0)
        let height = zoomFrame?.contentHeight ?? arrangements[restColumns].contentHeight
        return CGSize(width: width, height: height)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let collectionView else { return false }
        if newBounds.size != collectionView.bounds.size {
            return true
        }
        // A zoom is locked to the viewport, so every bounds origin change
        // places it again. At rest, a scroll drops the cells built ahead
        // for a pinch where the grid was.
        return zoomFrame != nil || restWarmOrigin != nil
    }

    override func invalidationContext(
        forBoundsChange newBounds: CGRect
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if let collectionView, let context = context as? ExploreGalleryLayoutInvalidationContext {
            if newBounds.width != collectionView.bounds.width {
                context.invalidatesMetrics = true
            }
            if zoomFrame == nil, restWarmOrigin != nil {
                context.invalidatesRestWarmItems = true
            }
        }
        return context
    }

    override func layoutAttributesForElements(
        in rect: CGRect
    ) -> [UICollectionViewLayoutAttributes]? {
        guard let collectionView, let arrangements else { return nil }
        var result: [UICollectionViewLayoutAttributes] = []
        if let header = headerAttributes(), header.frame.intersects(rect) {
            result.append(header)
        }
        let origin = collectionView.bounds.origin
        if let zoomFrame {
            let viewportRect = rect.offsetBy(dx: -origin.x, dy: -origin.y)
            for layer in zoomFrame.layers {
                let arrangement = arrangements[layer.columns]
                let warm = warmItems[layer.columns] ?? []
                if layer.weight > 0 {
                    for item in arrangement.items(in: layer.pose.restRect(viewportRect)) where !warm.contains(item) {
                        result.append(attributes(item: item, layer: layer, origin: origin))
                    }
                }
                for item in warm {
                    result.append(aheadAttributes(item: item, columns: layer.columns))
                }
            }
        } else {
            let arrangement = arrangements[restColumns]
            for item in arrangement.items(in: rect) {
                result.append(restAttributes(item: item, arrangement: arrangement))
            }
            if restWarmIsCurrent {
                for (columns, items) in restWarmItems where columns != restColumns {
                    for item in items {
                        result.append(aheadAttributes(item: item, columns: columns))
                    }
                }
            }
        }
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.attributesQuery)
        #endif
        return result
    }

    override func layoutAttributesForItem(
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        guard let collectionView, let arrangements else { return nil }
        let columns = Self.columns(forSection: indexPath.section)
        guard arrangements.columnRange.contains(columns),
              indexPath.item < arrangements[columns].itemCount
        else { return nil }
        if let zoomFrame {
            if warmItems[columns]?.contains(indexPath.item) == true {
                return aheadAttributes(item: indexPath.item, columns: columns)
            }
            if let layer = zoomFrame.layers.first(where: { $0.columns == columns }) {
                return attributes(item: indexPath.item, layer: layer, origin: collectionView.bounds.origin)
            }
        } else if columns == restColumns {
            return restAttributes(item: indexPath.item, arrangement: arrangements[columns])
        } else if restWarmIsCurrent, restWarmItems[columns]?.contains(indexPath.item) == true {
            return aheadAttributes(item: indexPath.item, columns: columns)
        }
        // An arrangement that is not on screen.
        let attributes = restAttributes(item: indexPath.item, arrangement: arrangements[columns])
        attributes.isHidden = true
        attributes.alpha = 0
        return attributes
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: String,
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        guard elementKind == Self.headerKind, indexPath.section == 0 else { return nil }
        return headerAttributes()
    }

    override func initialLayoutAttributesForAppearingItem(
        at itemIndexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        layoutAttributesForItem(at: itemIndexPath)
    }

    override func finalLayoutAttributesForDisappearingItem(
        at itemIndexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        layoutAttributesForItem(at: itemIndexPath)
    }

    // MARK: Attributes

    private func restAttributes(
        item: Int,
        arrangement: ExploreGalleryArrangement
    ) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(
            forCellWith: IndexPath(item: item, section: Self.section(forColumns: arrangement.columns))
        )
        attributes.size = arrangement.itemSize
        attributes.center = arrangement.center(ofItem: item)
        attributes.zIndex = arrangement.columns
        return attributes
    }

    private func attributes(
        item: Int,
        layer: ExploreGalleryZoomLayer,
        origin: CGPoint
    ) -> UICollectionViewLayoutAttributes {
        guard let arrangements else { fatalError("attributes before prepare") }
        let arrangement = arrangements[layer.columns]
        let attributes = UICollectionViewLayoutAttributes(
            forCellWith: IndexPath(item: item, section: Self.section(forColumns: layer.columns))
        )
        attributes.size = arrangement.itemSize
        attributes.center = layer.pose.contentPoint(arrangement.center(ofItem: item), boundsOrigin: origin)
        if layer.pose.scale != 1 {
            attributes.transform = CGAffineTransform(scaleX: layer.pose.scale, y: layer.pose.scale)
        }
        attributes.alpha = layer.opacity
        attributes.zIndex = layer.columns
        return attributes
    }

    /// A cell built ahead: transparent, at its rest size, in the middle of
    /// the screen, where it stays however the zoom moves. The cell keeps
    /// itself out of accessibility while it is transparent.
    private func aheadAttributes(item: Int, columns: Int) -> UICollectionViewLayoutAttributes {
        guard let arrangements, let collectionView else { fatalError("attributes before prepare") }
        let attributes = UICollectionViewLayoutAttributes(
            forCellWith: IndexPath(item: item, section: Self.section(forColumns: columns))
        )
        attributes.size = arrangements[columns].itemSize
        let bounds = collectionView.bounds
        attributes.center = CGPoint(x: bounds.midX, y: bounds.midY)
        attributes.alpha = 0
        attributes.zIndex = -1
        return attributes
    }

    private func headerAttributes() -> UICollectionViewLayoutAttributes? {
        guard let collectionView, let arrangements else { return nil }
        let attributes = UICollectionViewLayoutAttributes(
            forSupplementaryViewOfKind: Self.headerKind,
            with: IndexPath(item: 0, section: 0)
        )
        let height = arrangements.metrics.headerHeight
        let y = zoomFrame.map { collectionView.bounds.origin.y + $0.headerViewportY } ?? 0
        attributes.frame = CGRect(x: 0, y: y, width: arrangements.metrics.contentWidth, height: height)
        attributes.zIndex = 0
        return attributes
    }
}
