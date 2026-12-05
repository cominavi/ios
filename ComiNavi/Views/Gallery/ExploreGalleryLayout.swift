import UIKit

@MainActor
protocol ExploreGalleryLayoutMetricsSource: AnyObject {
    /// The metrics for the collection view's current bounds and traits.
    func galleryLayoutMetrics(for collectionView: UICollectionView) -> ExploreGalleryGridMetrics
    /// The arrangement the grid rests in for these metrics.
    func galleryLayoutRestColumns(for arrangements: ExploreGalleryArrangements) -> Int
}

/// Marks an invalidation that changes the rest arrangements (size, Dynamic
/// Type, header), as opposed to one that only moves the zoom.
final class ExploreGalleryLayoutInvalidationContext: UICollectionViewLayoutInvalidationContext {
    var invalidatesMetrics = false
}

/// The Explore gallery's layout: section `n` holds every circle in the
/// arrangement with `n + 1` columns. At rest only the resting arrangement's
/// section has attributes. During a zoom each arrangement on screen is drawn
/// through its similarity pose: rest-sized cells that only change `center`,
/// `transform` and `alpha`, locked to the viewport, so whoever moves the
/// bounds origin cannot move the picture.
@MainActor
final class ExploreGalleryLayout: UICollectionViewLayout {
    static let headerKind = UICollectionView.elementKindSectionHeader

    weak var metricsSource: ExploreGalleryLayoutMetricsSource?
    private(set) var arrangements: ExploreGalleryArrangements?
    private(set) var restColumns = 2
    /// Non-nil while a pinch or a settle runs.
    private(set) var zoomFrame: ExploreGalleryZoomFrame?
    private var needsMetrics = true
    /// The items of each arrangement drawn at zero weight that have cells.
    /// Such an arrangement is built ahead of its crossfade a few cells per
    /// frame, so no frame builds a screenful of cells at once.
    private(set) var warmItems: [Int: Set<Int>] = [:]
    /// Each warming arrangement's lead in the previous frame.
    private var warmLeads: [Int: CGFloat] = [:]
    /// New cells per frame for arrangements drawn at zero weight, at least.
    static let warmingBudget = 3
    /// New cells per frame for them at most, when the zoom moves so fast
    /// toward one that the minimum would not finish before it fades in.
    static let warmingLimit = 10

    override class var invalidationContextClass: AnyClass {
        ExploreGalleryLayoutInvalidationContext.self
    }

    static func section(forColumns columns: Int) -> Int { columns - 1 }
    static func columns(forSection section: Int) -> Int { section + 1 }

    /// Shows `frame` (a zoom) or, with `nil`, the rest arrangement.
    func setZoomFrame(_ frame: ExploreGalleryZoomFrame?, restColumns: Int? = nil) {
        zoomFrame = frame
        if let restColumns {
            self.restColumns = restColumns
        }
        updateWarmItems()
        invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
    }

    /// Keeps the warm cells that are still on screen and adds a few more,
    /// nearest the middle of the screen first: `warmingBudget`, or as many
    /// as finish a frame before the arrangement fades in at the zoom's
    /// current speed, up to `warmingLimit` in all.
    private func updateWarmItems() {
        guard let zoomFrame, let collectionView, let arrangements else {
            warmItems = [:]
            warmLeads = [:]
            return
        }
        let viewport = CGRect(origin: .zero, size: collectionView.bounds.size)
        let middle = CGPoint(x: viewport.midX, y: viewport.midY)
        var spent = 0
        var next: [Int: Set<Int>] = [:]
        var leads: [Int: CGFloat] = [:]
        for layer in zoomFrame.layers where layer.weight == 0 {
            let arrangement = arrangements[layer.columns]
            let candidates = arrangement.items(in: layer.pose.restRect(viewport))
            var warm = (warmItems[layer.columns] ?? []).intersection(candidates)
            let center = layer.pose.restPoint(middle)
            let missing = candidates.filter { !warm.contains($0) }.sorted {
                Self.distance(arrangement.center(ofItem: $0), center)
                    < Self.distance(arrangement.center(ofItem: $1), center)
            }
            var allowance = Self.warmingBudget
            if let previous = warmLeads[layer.columns], previous - layer.lead > 1e-5 {
                let framesLeft = layer.lead / (previous - layer.lead)
                allowance = max(allowance, Int(ceil(CGFloat(missing.count) / max(framesLeft - 1, 1))))
            }
            allowance = max(min(allowance, Self.warmingLimit - spent), 0)
            for item in missing.prefix(allowance) {
                warm.insert(item)
            }
            spent += min(allowance, missing.count)
            next[layer.columns] = warm
            leads[layer.columns] = layer.lead
        }
        warmItems = next
        warmLeads = leads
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
        if context.invalidateEverything || context.invalidateDataSourceCounts
            || (context as? ExploreGalleryLayoutInvalidationContext)?.invalidatesMetrics == true
        {
            needsMetrics = true
            #if DEBUG
                ExploreGalleryZoomProbe.shared?.count(.fullInvalidation)
            #endif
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
        // places it again.
        return zoomFrame != nil
    }

    override func invalidationContext(
        forBoundsChange newBounds: CGRect
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if let collectionView, newBounds.width != collectionView.bounds.width,
           let context = context as? ExploreGalleryLayoutInvalidationContext
        {
            context.invalidatesMetrics = true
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
                let restRect = layer.pose.restRect(viewportRect)
                let warm = layer.weight == 0 ? warmItems[layer.columns] ?? [] : nil
                for item in arrangement.items(in: restRect) where warm?.contains(item) ?? true {
                    result.append(attributes(item: item, layer: layer, origin: origin))
                }
            }
        } else {
            let arrangement = arrangements[restColumns]
            for item in arrangement.items(in: rect) {
                result.append(restAttributes(item: item, arrangement: arrangement))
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
            if let layer = zoomFrame.layers.first(where: { $0.columns == columns }) {
                return attributes(item: indexPath.item, layer: layer, origin: collectionView.bounds.origin)
            }
        } else if columns == restColumns {
            return restAttributes(item: indexPath.item, arrangement: arrangements[columns])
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
