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
/// scrolls the grid at rest, which retires the cells built ahead.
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
/// Cells are built ahead and drawn at zero opacity until they show: during a
/// zoom for the arrangements either side of the one on screen and for the
/// cards just past the screen's edges that a shrinking arrangement brings
/// in; at rest for the cards the arrangements either side show first when a
/// pinch brings them in. (The collection view makes no cell for a hidden
/// item, so they are transparent instead.)
///
/// Which cells exist changes a few per frame, both ways: each frame builds
/// at most `warmingBudget` cells ahead and retires at most `retireBudget`
/// that it no longer needs, which stay transparent until then. Adding or
/// removing a cell costs a frame far more than moving one, so no frame (the
/// first rest frame, a scroll's first frame) adds or drops a screenful at
/// once. The release frame's own draw builds only the cells of cards it
/// shows that have none (normally none), and retires none.
@MainActor
final class ExploreGalleryLayout: UICollectionViewLayout {
    static let headerKind = UICollectionView.elementKindSectionHeader
    /// Above the cards of every arrangement (their z index is their column count).
    static let headerZIndex = ExploreGalleryZoomGeometry.columnLevels.upperBound + 1

    /// How a zoom frame may change which cells exist.
    enum CellChanges {
        /// A pinch: build ahead and retire, a few each.
        case pinch
        /// A settle: build ahead for the arrangement it settles in, and
        /// retire fewer.
        case settle
        /// Only the cells the frame shows that have none (normally none):
        /// the release frame and a pinch's first frame.
        case hold
    }

    weak var metricsSource: ExploreGalleryLayoutMetricsSource?
    private(set) var arrangements: ExploreGalleryArrangements?
    private(set) var restColumns = 2
    /// Non-nil while a pinch or a settle runs.
    private(set) var zoomFrame: ExploreGalleryZoomFrame?
    private var needsMetrics = true
    /// The items, by arrangement, whose cells exist but are drawn
    /// transparent in the middle of the screen: built ahead, or retiring.
    /// During a zoom none of them is on screen in its arrangement; at rest
    /// none of the rest arrangement's is.
    private(set) var aheadItems: [Int: Set<Int>] = [:]
    /// The items each arrangement on screen drew in the last zoom frame.
    private var shownItems: [Int: Set<Int>] = [:]
    /// Each warming arrangement's lead in the previous frame.
    private var warmLeads: [Int: CGFloat] = [:]
    /// At rest, the cells wanted ahead, by arrangement, most wanted first,
    /// for the grid where it rests now. `buildRestWarmItems(builds:retires:)` moves
    /// `aheadItems` toward it.
    private var restWarmTarget: [Int: [Int]] = [:]
    /// The cards the next frames build ahead, by arrangement, first wanted
    /// first: the gallery draws their text off the main thread meanwhile.
    private(set) var upcomingItems: [(columns: Int, item: Int)] = []
    /// How many cards of each arrangement `upcomingItems` names.
    static let upcomingCount = 12
    /// Cells built ahead per frame, shared by every arrangement in the frame.
    static let warmingBudget = 4
    /// Cells built ahead per frame at most, when the zoom moves so fast toward
    /// an arrangement that the budget would not finish it before it fades in,
    /// and fewer when they cost more (`buildTimeBudget`).
    /// A cell built ahead in a pinch or settle frame costs about 0.11 ms of
    /// main-thread time when the collection view reuses one (median of 790
    /// frames, 0.2 ms at the 90th percentile; its card's layers configured
    /// and laid out, its text drawn off the main thread) and about 0.7 ms
    /// when it makes a new one, as in the first pinches after launch, so
    /// this keeps a pinch frame that builds them inside a 120 Hz frame. A
    /// pinch's first frame, where a cell costs about twice as much, builds
    /// none ahead.
    static let warmingLimit = 10
    /// The main-thread time the cells one zoom frame builds ahead may take
    /// together, in seconds. A cell's cost is measured as the gallery builds
    /// them (`noteCellBuild(seconds:)`), because it differs by device and
    /// state: about 0.11 ms in portrait on an iPhone 17 Pro simulator, but
    /// 0.8 to 1.2 ms for the first cells built after a rotation, so ten of
    /// those would take a whole 120 Hz frame by themselves.
    static let buildTimeBudget: CFTimeInterval = 0.003
    /// What building one cell costs now, in seconds: an average of the
    /// recent builds that rises fast and falls slowly. Nil before the first.
    private(set) var cellBuildCost: CFTimeInterval?
    /// Cells retired per frame during a pinch, at rest and in a scroll.
    static let retireBudget = 4
    /// Cells retired per frame during a settle.
    static let settleRetireBudget = 2
    /// How far past each edge of the screen, as a share of its size, a zoom
    /// keeps cells for the arrangements it draws: what an arrangement brings
    /// in as it shrinks by about a quarter.
    static let overscan: CGFloat = 0.15

    override class var invalidationContextClass: AnyClass {
        ExploreGalleryLayoutInvalidationContext.self
    }

    /// Takes the main-thread time of one cell build into `cellBuildCost`.
    func noteCellBuild(seconds: CFTimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        cellBuildCost = Self.updatedCellBuildCost(cellBuildCost, adding: seconds)
    }

    /// The average cost after one more build: half way toward a build that
    /// cost more, a fifth of the way toward one that cost less, so a slow
    /// spell caps the next frames at once and a fast one lifts the cap over
    /// a few builds.
    static func updatedCellBuildCost(_ cost: CFTimeInterval?, adding seconds: CFTimeInterval) -> CFTimeInterval {
        guard let cost else { return seconds }
        return cost + (seconds - cost) * (seconds > cost ? 0.5 : 0.2)
    }

    /// How many cells one zoom frame may build ahead at most, when one
    /// costs `cellCost` seconds: as many as fit `buildTimeBudget`, at least
    /// one, and no more than `warmingLimit`.
    static func buildLimit(cellCost: CFTimeInterval?) -> Int {
        guard let cellCost, cellCost > 0 else { return warmingLimit }
        // A whole number of cells exactly fits: 0.003 / 0.001 is a hair
        // under 3 in floating point.
        return min(warmingLimit, max(1, Int(buildTimeBudget / cellCost + 1e-9)))
    }

    static func section(forColumns columns: Int) -> Int { columns - 1 }
    static func columns(forSection section: Int) -> Int { section + 1 }

    /// Shows `frame` (a zoom) or, with `nil`, the rest arrangement. Neither
    /// change drops a cell: a zoom takes over the cells built at rest, and
    /// the rest takes over every cell of the zoom, to retire later the ones
    /// it does not want.
    func setZoomFrame(
        _ frame: ExploreGalleryZoomFrame?,
        restColumns: Int? = nil,
        changes: CellChanges = .pinch
    ) {
        if let restColumns {
            self.restColumns = restColumns
        }
        if zoomFrame == nil, frame != nil {
            // Every cell the rest layout has carries into the zoom, the ones
            // UIKit keeps past the screen's edges too: the first zoom frame
            // retires those it no longer wants a few at a time, as any other.
            shownItems = [:]
            for indexPath in collectionView?.indexPathsForVisibleItems ?? [] {
                shownItems[Self.columns(forSection: indexPath.section), default: []].insert(indexPath.item)
            }
            restWarmTarget = [:]
        } else if zoomFrame != nil, frame == nil {
            keepZoomCellsAtRest()
        }
        zoomFrame = frame
        if frame != nil {
            updateWarmItems(changes: changes)
        }
        invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
    }

    /// Keeps each frame's cells built ahead within reach and adds a few more,
    /// nearest the middle of the screen first: `warmingBudget` in all, or for
    /// an arrangement about to fade in as many as finish it a frame before it
    /// does at the zoom's current speed, up to `warmingLimit` in all. The
    /// arrangement nearest to fading in goes first, then the cards past the
    /// edges of those on screen. Cells no longer wanted stay, transparent,
    /// until the frame's retire budget takes them: those of arrangements the
    /// frame no longer draws first, then the farthest from the screen.
    private func updateWarmItems(changes: CellChanges) {
        guard let zoomFrame, let collectionView, let arrangements else {
            aheadItems = [:]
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
        let holds = changes == .hold
        var limit = holds ? 0 : Self.buildLimit(cellCost: cellBuildCost)
        var budget = min(Self.warmingBudget, limit)
        var ahead: [Int: Set<Int>] = [:]
        var shown: [Int: Set<Int>] = [:]
        var leads: [Int: CGFloat] = [:]
        // Built cells no longer wanted, with how far off they are.
        var retiring: [(columns: Int, item: Int, distance: CGFloat)] = []
        var framed: Set<Int> = []
        var upcoming: [(columns: Int, item: Int)] = []
        for layer in zoomFrame.layers.sorted(by: { urgency($0) < urgency($1) }) {
            framed.insert(layer.columns)
            let arrangement = arrangements[layer.columns]
            let drawn = layer.weight > 0
            let inView = Set(arrangement.items(in: layer.pose.restRect(viewport)))
            // Where a settle into it would bring it to rest.
            let atRest = layer.restPose.map { Set(arrangement.items(in: $0.restRect(viewport))) } ?? []
            // An arrangement on screen draws its cells there itself.
            let onScreen = drawn ? inView : []
            let candidates = Set(arrangement.items(in: layer.pose.restRect(reach)))
                .union(atRest)
                .subtracting(onScreen)
            let built = (aheadItems[layer.columns] ?? []).union(shownItems[layer.columns] ?? [])
            #if DEBUG
                let unbuilt = onScreen.subtracting(built).count
                ExploreGalleryZoomProbe.shared?.count(.shownBuild, by: unbuilt)
                if holds {
                    ExploreGalleryZoomProbe.shared?.count(.holdBuild, by: unbuilt)
                }
            #endif
            var items = built.intersection(candidates)
            // The cards it shows when it fades in, or when a settle brings it
            // to rest, first, then those past the edges; nearest the middle
            // first.
            let center = layer.pose.restPoint(middle)
            let showsFirst = (drawn ? atRest : inView.union(atRest)).subtracting(onScreen)
            let missing = candidates.filter { !items.contains($0) }.map { item in
                (item: item, later: showsFirst.contains(item) ? 0 : 1,
                 distance: Self.distance(arrangement.center(ofItem: item), center))
            }.sorted { ($0.later, $0.distance) < ($1.later, $1.distance) }.map(\.item)
            var allowance = budget
            if !drawn, !holds, let previous = warmLeads[layer.columns], previous - layer.lead > 1e-5 {
                let framesLeft = layer.lead / (previous - layer.lead)
                let needed = showsFirst.subtracting(items).count
                allowance = max(allowance, Int(ceil(CGFloat(needed) / max(framesLeft - 1, 1))))
            }
            let count = max(min(allowance, limit, missing.count), 0)
            items.formUnion(missing.prefix(count))
            upcoming += missing.dropFirst(count).prefix(Self.upcomingCount).map { (layer.columns, $0) }
            budget = max(budget - count, 0)
            limit -= count
            ahead[layer.columns] = items
            shown[layer.columns] = onScreen
            if !drawn {
                leads[layer.columns] = layer.lead
            }
            for item in built.subtracting(items).subtracting(onScreen) {
                let distance = Self.distance(arrangement.center(ofItem: item), center) * layer.pose.scale
                retiring.append((layer.columns, item, distance))
            }
        }
        // A settle keeps the cells of the arrangements next to the one it
        // settles in, which it no longer draws: the rest builds them ahead
        // anyway, and a pinch that catches the settle draws them at once.
        var kept: Set<Int> = []
        if changes == .settle, let heaviest = zoomFrame.layers.max(by: { $0.weight < $1.weight }) {
            kept = arrangements.neighbours(of: heaviest.columns)
        }
        for (columns, items) in aheadItems.merging(shownItems, uniquingKeysWith: { $0.union($1) })
            where !framed.contains(columns)
        {
            if kept.contains(columns) {
                ahead[columns, default: []].formUnion(items)
                continue
            }
            for item in items {
                retiring.append((columns, item, .infinity))
            }
        }
        let retire: Int
        switch changes {
        case .pinch: retire = Self.retireBudget
        case .settle: retire = Self.settleRetireBudget
        case .hold: retire = 0
        }
        // Arrangements no longer drawn first, then the farthest cards.
        retiring.sort { ($0.distance, $0.columns, $0.item) > ($1.distance, $1.columns, $1.item) }
        for entry in retiring.dropFirst(retire) {
            ahead[entry.columns, default: []].insert(entry.item)
        }
        aheadItems = ahead.filter { !$0.value.isEmpty }
        shownItems = shown
        warmLeads = leads
        upcomingItems = upcoming
    }

    // MARK: Building ahead at rest

    /// Asks for cells built ahead for `target`'s items (by arrangement, most
    /// wanted first) while the grid stays where it is now.
    /// `buildRestWarmItems(builds:retires:)` builds them and retires the others.
    func setRestWarmTarget(_ target: [Int: [Int]]) {
        guard zoomFrame == nil else { return }
        restWarmTarget = target.filter { $0.key != restColumns }
    }

    /// Builds up to `builds` more cells toward the rest target, taking the
    /// arrangements in turn, and retires up to `retires` that it does not
    /// want. Returns false once there is nothing left to do, or the grid
    /// has started zooming.
    @discardableResult
    func buildRestWarmItems(builds count: Int, retires: Int) -> Bool {
        guard zoomFrame == nil else { return false }
        var queues = restWarmTarget.sorted { $0.key < $1.key }.map { columns, items in
            (columns: columns, items: items.filter { !(aheadItems[columns]?.contains($0) ?? false) }[...])
        }
        var added = 0
        while added < count, queues.contains(where: { !$0.items.isEmpty }) {
            for index in queues.indices where added < count {
                guard let item = queues[index].items.popFirst() else { continue }
                aheadItems[queues[index].columns, default: []].insert(item)
                added += 1
            }
        }
        upcomingItems = queues.flatMap { queue in
            queue.items.prefix(Self.upcomingCount).map { (queue.columns, $0) }
        }
        let unwanted = unwantedRestItems()
        for (columns, item) in unwanted.prefix(retires) {
            aheadItems[columns]?.remove(item)
        }
        aheadItems = aheadItems.filter { !$0.value.isEmpty }
        if added > 0 || !unwanted.isEmpty {
            invalidateLayout(with: ExploreGalleryLayoutInvalidationContext())
        }
        return queues.contains { !$0.items.isEmpty } || unwanted.count > retires
    }

    /// The cells kept at rest that the rest target does not want: first
    /// those of arrangements it does not build at all.
    private func unwantedRestItems() -> [(columns: Int, item: Int)] {
        var first: [(columns: Int, item: Int)] = []
        var later: [(columns: Int, item: Int)] = []
        for (columns, items) in aheadItems.sorted(by: { $0.key < $1.key }) {
            let wanted = Set(restWarmTarget[columns] ?? [])
            let unwanted = items.subtracting(wanted).sorted().map { (columns: columns, item: $0) }
            if wanted.isEmpty {
                first.append(contentsOf: unwanted)
            } else {
                later.append(contentsOf: unwanted)
            }
        }
        return first + later
    }

    /// At the end of a zoom: every cell of the zoom stays. The rest
    /// arrangement's cells on screen draw it; every other one is drawn
    /// transparent until the rest target retires it.
    private func keepZoomCellsAtRest() {
        restWarmTarget = [:]
        var kept = aheadItems.merging(shownItems, uniquingKeysWith: { $0.union($1) })
        if let rest = kept[restColumns] {
            kept[restColumns] = rest.filter { !restItemIsOnScreen($0) }
        }
        aheadItems = kept.filter { !$0.value.isEmpty }
        shownItems = [:]
        warmLeads = [:]
    }

    /// True for an item of the rest arrangement whose frame is on screen.
    private func restItemIsOnScreen(_ item: Int) -> Bool {
        guard let collectionView, let arrangements else { return false }
        return arrangements[restColumns].frame(ofItem: item).intersects(collectionView.bounds)
    }

    /// True for an item of the rest arrangement drawn at rest as a
    /// transparent cell: kept, and off screen.
    private func isAheadAtRest(_ item: Int) -> Bool {
        aheadItems[restColumns]?.contains(item) == true && !restItemIsOnScreen(item)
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
            restWarmTarget = [:]
            aheadItems = [:]
            shownItems = [:]
            #if DEBUG
                ExploreGalleryZoomProbe.shared?.count(.fullInvalidation)
            #endif
        } else if own?.invalidatesRestWarmItems == true {
            retireRestItemsForScroll()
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
        // places it again. At rest, the transparent cells stay in the
        // middle of the screen while a scroll retires them.
        return zoomFrame != nil || !aheadItems.isEmpty
    }

    /// A scroll at rest: the rest arrangement's cards built ahead that
    /// come on screen draw it. The others stay; the gallery moves the rest
    /// target with the scroll, and the cells it no longer wants retire a
    /// few per frame (`buildRestWarmItems(builds:retires:)`).
    private func retireRestItemsForScroll() {
        if let rest = aheadItems[restColumns] {
            aheadItems[restColumns] = rest.filter { !restItemIsOnScreen($0) }
        }
        aheadItems = aheadItems.filter { !$0.value.isEmpty }
    }

    override func invalidationContext(
        forBoundsChange newBounds: CGRect
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if let collectionView, let context = context as? ExploreGalleryLayoutInvalidationContext {
            if newBounds.width != collectionView.bounds.width {
                context.invalidatesMetrics = true
            }
            if zoomFrame == nil, !aheadItems.isEmpty {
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
            for layer in zoomFrame.layers where layer.weight > 0 {
                let arrangement = arrangements[layer.columns]
                let ahead = aheadItems[layer.columns] ?? []
                for item in arrangement.items(in: layer.pose.restRect(viewportRect)) where !ahead.contains(item) {
                    result.append(attributes(item: item, layer: layer, origin: origin))
                }
            }
            for (columns, items) in aheadItems {
                for item in items {
                    result.append(aheadAttributes(item: item, columns: columns))
                }
            }
        } else {
            let arrangement = arrangements[restColumns]
            for item in arrangement.items(in: rect) where !isAheadAtRest(item) {
                result.append(restAttributes(item: item, arrangement: arrangement))
            }
            for (columns, items) in aheadItems {
                for item in items where columns != restColumns || isAheadAtRest(item) {
                    result.append(aheadAttributes(item: item, columns: columns))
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
            if aheadItems[columns]?.contains(indexPath.item) == true {
                return aheadAttributes(item: indexPath.item, columns: columns)
            }
            if let layer = zoomFrame.layers.first(where: { $0.columns == columns }) {
                return attributes(item: indexPath.item, layer: layer, origin: collectionView.bounds.origin)
            }
        } else if columns == restColumns, !isAheadAtRest(indexPath.item) {
            return restAttributes(item: indexPath.item, arrangement: arrangements[columns])
        } else if aheadItems[columns]?.contains(indexPath.item) == true {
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
        // Over every card: a zoom near the top of the list holds the header
        // with the bars (see `ExploreGalleryBarsMotion`), and the grid then
        // passes under it, as it passes under the bars.
        attributes.zIndex = Self.headerZIndex
        return attributes
    }
}
