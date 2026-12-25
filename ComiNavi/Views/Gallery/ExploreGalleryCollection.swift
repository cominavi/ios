import MachO
import Observation
import SwiftUI
import Synchronization
import UIKit

/// The Explore gallery: a collection view whose pinch zoom keeps the content
/// under the fingers on every frame and settles without a re-layout.
///
/// `ExploreGalleryLayout` draws whatever `ExploreGalleryZoomState` the
/// coordinator gives it. The pinch writes that state from the touches; on
/// release a spring writes it from the release state and velocity; at the end
/// of the spring the state is the rest pose, which the layout draws as the
/// plain rest arrangement. Nothing is reloaded, reconfigured or re-requested
/// along the way.
struct ExploreGalleryCollection<Header: View>: UIViewRepresentable {
    let circles: [ExploreCircle]
    let model: ExploreModel
    let favoriteColorLabels: [BookmarkColor: String]
    let onSelect: (Int) -> Void
    let onLongPress: (Int) -> Void
    let zoomSource: ExploreCardZoomSource?
    let headerLayoutVersion: Int
    let header: Header

    init(
        circles: [ExploreCircle],
        model: ExploreModel,
        favoriteColorLabels: [BookmarkColor: String],
        onSelect: @escaping (Int) -> Void,
        onLongPress: @escaping (Int) -> Void,
        zoomSource: ExploreCardZoomSource? = nil,
        headerLayoutVersion: Int,
        @ViewBuilder header: () -> Header
    ) {
        self.circles = circles
        self.model = model
        self.favoriteColorLabels = favoriteColorLabels
        self.onSelect = onSelect
        self.onLongPress = onLongPress
        self.zoomSource = zoomSource
        self.headerLayoutVersion = headerLayoutVersion
        self.header = header()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = ExploreGalleryLayout()
        layout.metricsSource = context.coordinator
        let collectionView = ExploreTouchCancellingCollectionView(
            frame: .zero,
            collectionViewLayout: layout
        )
        collectionView.backgroundColor = .systemBackground
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: Spacing.xxxLarge, right: 0)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: 0, left: 0, bottom: Spacing.xxxLarge, right: Spacing.xxSmall
        )
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.alwaysBounceVertical = true
        // The layout builds its cells ahead a few per frame. UIKit's own
        // prefetching would build and drop cells on its schedule, all at
        // once when a settle or the first rest frame moves the offset.
        collectionView.isPrefetchingEnabled = false
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.register(
            ExploreGalleryCardCell.self,
            forCellWithReuseIdentifier: ExploreGalleryCardCell.reuseIdentifier
        )
        collectionView.register(
            ExploreGalleryHeaderReusableView.self,
            forSupplementaryViewOfKind: ExploreGalleryLayout.headerKind,
            withReuseIdentifier: Coordinator.headerIdentifier
        )
        collectionView.accessibilityIdentifier = "explore-gallery"
        collectionView.accessibilityLabel = String(localized: "Circle gallery")

        let pinch = ExploreGalleryPinchGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePinch(_:))
        )
        pinch.delegate = context.coordinator
        collectionView.addGestureRecognizer(pinch)

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.45
        longPress.cancelsTouchesInView = true
        longPress.delaysTouchesEnded = true
        longPress.delegate = context.coordinator
        collectionView.addGestureRecognizer(longPress)

        context.coordinator.install(
            on: collectionView,
            pinch: pinch,
            longPress: longPress,
            horizontalSizeClass: context.environment.horizontalSizeClass
        )
        return collectionView
    }

    func updateUIView(_ collectionView: UICollectionView, context: Context) {
        context.coordinator.update(
            parent: self,
            horizontalSizeClass: context.environment.horizontalSizeClass
        )
    }

    @MainActor
    final class Coordinator: NSObject,
        UICollectionViewDataSource,
        UICollectionViewDelegate,
        UIGestureRecognizerDelegate,
        ExploreGalleryLayoutMetricsSource,
        ExploreCardZoomGallery,
        ExploreTouchCancellingCollectionViewResizeDelegate
    {
        static var headerIdentifier: String { "ExploreGalleryHeader" }

        fileprivate enum Phase {
            case rest
            case pinching(ExploreGalleryPinchTracker)
            /// `startTime` is when the picture the spring starts from reached
            /// the screen: the spring's time 0. Nil without a pinch picture
            /// before it (an accessibility step); the first settle frame
            /// then fixes it one display frame before itself.
            case settling(ExploreGallerySettle, startTime: CFTimeInterval?)
        }

        private var parent: ExploreGalleryCollection
        fileprivate weak var collectionView: ExploreTouchCancellingCollectionView?
        private weak var pinch: ExploreGalleryPinchGestureRecognizer?
        /// The touches the pinch followed at its last update.
        private var pinchTouchIDs: [ObjectIdentifier] = []
        private weak var longPress: UILongPressGestureRecognizer?
        /// The circles the collection view shows. A data change that arrives
        /// during a zoom waits here until the zoom ends.
        private var circles: [ExploreCircle]
        private var favoriteColorLabels: [BookmarkColor: String]
        private var needsDataReload = false
        private var needsVisibleReconfigure = false
        private var needsMetricsUpdate = false
        private var horizontalInset: CGFloat
        private var artworkAspectRatio: CGFloat
        private var cachedFonts: (
            category: UIContentSizeCategory, scale: CGFloat, weight: UILegibilityWeight, fonts: ExploreGalleryCardFonts
        )?
        /// The header height the arrangements use. A header change during a
        /// zoom clears it only once the zoom ends, with the metrics.
        private var measuredHeader: (width: CGFloat, version: Int, height: CGFloat)?
        /// The header version the arrangements are built for.
        private var headerVersion: Int
        /// True for a touch sequence that began while the grid was zooming:
        /// its touches move the zoom and never open a card.
        private var touchesBeganDuringZoom = false
        private var artworkPixelSizes: [ExploreArtworkPixelSize] = []
        private var artworkPixelSizesMetrics: ExploreGalleryGridMetrics?

        fileprivate var phase: Phase = .rest
        private var bookmarkObserver: ExploreGalleryBookmarkObserver?
        private var displayLink: CADisplayLink?
        /// The display's frame grid, from the zoom's display link: the start
        /// of the last display frame it saw and the usual frame length.
        private var frameClock: (timestamp: CFTimeInterval, duration: CFTimeInterval)?
        /// The display frame (its clock timestamp) whose draw last built or
        /// retired cells ahead: the budgets are per display frame, and the
        /// touches can come more than once in one.
        private var cellChangeFrame: CFTimeInterval?
        /// The lengths of the last few display frames. The clock takes their
        /// median, so one odd link callback (a frame the link reports far
        /// longer than the display's) does not move the frame grid.
        private var frameDurations: [CFTimeInterval] = []
        /// The last pinch pictures that moved, one per frame, oldest first:
        /// when each reaches the screen and when its touches were made. The
        /// release starts the spring from the newest at its touch time.
        private var pinchPictures: [PinchPicture] = []
        /// A settle at its rest pose whose bars moved to the rest offset in
        /// the last frame; the next frame hands the grid over to the rest
        /// layout (see `handOff`).
        private var handingOff: ExploreGallerySettle?
        /// The cards whose covers this zoom has already loaded or asked for.
        private var prefetchedItems: Set<ExploreGalleryLayoutItem> = []
        /// The coming at-rest prefetch of the neighbouring arrangements'
        /// covers (see `prefetchNeighbourCovers`).
        private var neighbourPrefetch: Task<Void, Never>?
        /// Every cell this collection view has made. A cell lives as long as
        /// the collection view, in use or waiting for reuse.
        private var madeCells: Set<ObjectIdentifier> = []
        /// Builds the layout's cells ahead at rest (see `startRestWarming`).
        private var restWarmLink: CADisplayLink?
        /// The state drawn by the last zoom frame.
        fileprivate var drawnState: ExploreGalleryZoomState?
        /// The content offset through the zoom (see `ExploreGalleryBarsMotion`),
        /// and when its motion started on the screen's clock: nil while it
        /// holds, and for a settle until its first tick starts it.
        private var bars: (motion: ExploreGalleryBarsMotion, origin: CFTimeInterval?) = (.held(at: 0), nil)
        /// While one finger scrolls the grid the bars move as a scroll moves
        /// them: by as much as the scroll offset the finger sets
        /// (`ExploreGalleryPinchTracker.scrollOffset`), from where they were
        /// when the finger took over. `bars` is the offset the last frame
        /// gave them, `scroll` the finger's offset then, and `finger` the
        /// scroll it came from (`ExploreGalleryFingerScroll.origin`,
        /// `fingerStart`): another finger that takes over starts again from
        /// where the bars are. Nil while the bars hold or spring to a rest
        /// offset (`bars`). See `pinchBarsOffset`.
        private var barsFollow: (bars: CGFloat, scroll: CGFloat, finger: SIMD2<Double>)?
        /// The content offset the last zoom frame set, and its picture's.
        private var drawnBars: (offsetY: CGFloat, pictureOffsetY: CGFloat) = (0, 0)
        /// When the last pinch frame drawn reaches the screen: a display
        /// link tick under one finger draws only in a frame no touch drew.
        private var lastPinchDraw: CFTimeInterval?

        /// The spring of a settle: Reduce Motion's does not overshoot.
        private var settleSpring: ExploreGallerySpring {
            UIAccessibility.isReduceMotionEnabled ? .reducedMotion : .standard
        }
        private var drawnWarming: Set<Int> = []
        private var resizeAnchor: (item: Int, viewportY: CGFloat)?

        #if DEBUG
            var probeWorkMilliseconds: Double = 0
            var probeEvents: [String] = []
            /// For each arrangement drawn: its rest points under each
            /// finger when the current touches were first seen, or when it
            /// joined the zoom after that.
            var probeFingerContent: [Int: [CGPoint]] = [:]
            var probeReleaseVelocity: ExploreGalleryVelocity?
            var probeSettleTime: Double?
            /// The touch time of the pinch picture drawn in this frame.
            var probeTouchTime: CFTimeInterval?
            /// At a release: the newest pinch picture's touch time, and the
            /// presentation and touch time of the last one drawn in an
            /// earlier frame.
            var probeReleaseClock: [CFTimeInterval]?
            /// When the picture drawn in this frame was expected to reach
            /// the screen; nil when the frame drew nothing.
            var probePresented: CFTimeInterval?
            /// The touches before and after each update in this frame that
            /// changed which fingers are down.
            var probeRebases: [(before: [CGPoint], after: [CGPoint])] = []
            var probeStartTouches: [CGPoint]?
        #endif

        init(parent: ExploreGalleryCollection) {
            self.parent = parent
            circles = parent.circles
            favoriteColorLabels = parent.favoriteColorLabels
            headerVersion = parent.headerLayoutVersion
            horizontalInset = ExploreLayoutMetrics.horizontalContentInset(for: nil)
            artworkAspectRatio = ExploreLayoutMetrics.galleryArtworkAspectRatio(for: nil)
        }

        private var layout: ExploreGalleryLayout? {
            collectionView?.collectionViewLayout as? ExploreGalleryLayout
        }

        private var isZooming: Bool {
            if case .rest = phase { return false }
            return true
        }

        private var isSettling: Bool {
            if case .settling = phase { return true }
            return false
        }

        // MARK: Setup and updates

        func install(
            on collectionView: ExploreTouchCancellingCollectionView,
            pinch: ExploreGalleryPinchGestureRecognizer,
            longPress: UILongPressGestureRecognizer,
            horizontalSizeClass: UserInterfaceSizeClass?
        ) {
            self.collectionView = collectionView
            parent.zoomSource?.gallery = self
            self.pinch = pinch
            // A finger that lands or lifts re-anchors in that same event.
            pinch.onTouchesChanged = { [weak self, weak pinch] in
                guard let self, let pinch else { return }
                self.updatePinch(pinch)
            }
            // A finger that lands while a settle runs takes the grid.
            pinch.beginsAtTouchDown = { [weak self] in
                self?.isSettling ?? false
            }
            pinch.onSequenceBegan = { [weak self] in
                guard let self else { return }
                self.touchesBeganDuringZoom = self.isZooming
            }
            self.longPress = longPress
            collectionView.resizeDelegate = self
            applySizeClass(horizontalSizeClass)
            // Bold Text changes the card fonts as a text size does.
            collectionView.registerForTraitChanges([
                UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self,
            ]) {
                [weak self] (_: ExploreTouchCancellingCollectionView, _: UITraitCollection) in
                self?.contentSizeCategoryDidChange()
            }
            // The cards draw their text and resolve their colors for one
            // appearance (see `ExploreGalleryCardTextImage`).
            collectionView.registerForTraitChanges([
                UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self,
            ]) { [weak self] (_: ExploreTouchCancellingCollectionView, _: UITraitCollection) in
                guard let self else { return }
                self.needsVisibleReconfigure = true
                self.applyPendingUpdatesIfResting()
            }
            collectionView.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: String(localized: "Zoom in")) { [weak self] _ in
                    self?.stepZoom(towardFewerColumns: true) ?? false
                },
                UIAccessibilityCustomAction(name: String(localized: "Zoom out")) { [weak self] _ in
                    self?.stepZoom(towardFewerColumns: false) ?? false
                },
            ]
            observeBookmarks()
            ExploreGalleryTraitWarmer.observeLoadedCode()
            // Posted on the main queue; a selector observer goes with the
            // coordinator.
            NotificationCenter.default.addObserver(
                self, selector: #selector(codeDidLoad), name: ExploreGalleryTraitWarmer.didLoadCode, object: nil
            )
            #if DEBUG
                ExploreGalleryZoomProbe.attachIfRequested(to: collectionView, source: self)
            #endif
        }

        func update(parent: ExploreGalleryCollection, horizontalSizeClass: UserInterfaceSizeClass?) {
            let headerChanged = parent.headerLayoutVersion != self.parent.headerLayoutVersion
            let labelsChanged = parent.favoriteColorLabels != favoriteColorLabels
            let circlesChanged = parent.circles.map(\.id) != circles.map(\.id)
            self.parent = parent
            if headerChanged {
                needsMetricsUpdate = true
            }
            if labelsChanged {
                needsVisibleReconfigure = true
            }
            if circlesChanged {
                needsDataReload = true
            }
            applySizeClass(horizontalSizeClass)
            applyPendingUpdatesIfResting()
        }

        private func applySizeClass(_ sizeClass: UserInterfaceSizeClass?) {
            let inset = ExploreLayoutMetrics.horizontalContentInset(for: sizeClass)
            let ratio = ExploreLayoutMetrics.galleryArtworkAspectRatio(for: sizeClass)
            guard inset != horizontalInset || ratio != artworkAspectRatio else {
                pendingInset = nil
                return
            }
            if isZooming {
                pendingInset = (inset, ratio)
            } else {
                horizontalInset = inset
                artworkAspectRatio = ratio
                measuredHeader = nil
            }
            needsMetricsUpdate = true
            needsVisibleReconfigure = true
        }

        /// A size class change that waits for the zoom to end.
        private var pendingInset: (inset: CGFloat, ratio: CGFloat)?

        /// Data, header and label changes wait for the zoom to end, so a zoom
        /// never reloads or reconfigures a cell.
        private func applyPendingUpdatesIfResting() {
            guard !isZooming, let collectionView, let layout else { return }
            // Everything the arrangements are built from changes here, at
            // rest, so a rebuild during a zoom still sees the old metrics.
            if let pendingInset {
                self.pendingInset = nil
                horizontalInset = pendingInset.inset
                artworkAspectRatio = pendingInset.ratio
                measuredHeader = nil
            }
            if headerVersion != parent.headerLayoutVersion {
                headerVersion = parent.headerLayoutVersion
                measuredHeader = nil
            }
            if needsDataReload {
                needsDataReload = false
                needsMetricsUpdate = false
                needsVisibleReconfigure = false
                circles = parent.circles
                favoriteColorLabels = parent.favoriteColorLabels
                layout.invalidateMetrics()
                collectionView.reloadData()
                #if DEBUG
                    ExploreGalleryZoomProbe.shared?.count(.reloadData)
                #endif
                scheduleNeighbourPrefetch()
                return
            }
            // The same circles in the same places, but a card can have a new
            // item list. It keeps its old cover until the new one is decoded.
            let cardsChanged = collectionView.indexPathsForVisibleItems.contains {
                circles.indices.contains($0.item) && parent.circles.indices.contains($0.item)
                    && circles[$0.item].enrichment != parent.circles[$0.item].enrichment
            }
            circles = parent.circles
            if cardsChanged {
                needsVisibleReconfigure = true
                scheduleNeighbourPrefetch()
            }
            if needsMetricsUpdate {
                needsMetricsUpdate = false
                layout.invalidateMetrics()
            }
            if needsVisibleReconfigure {
                needsVisibleReconfigure = false
                favoriteColorLabels = parent.favoriteColorLabels
                reconfigureVisibleItems()
            }
        }

        private func reconfigureVisibleItems() {
            guard let collectionView else { return }
            let visible = collectionView.indexPathsForVisibleItems
            guard !visible.isEmpty else { return }
            collectionView.reconfigureItems(at: visible)
            #if DEBUG
                ExploreGalleryZoomProbe.shared?.count(.reconfigure)
            #endif
        }

        private func observeBookmarks() {
            bookmarkObserver = ExploreGalleryBookmarkObserver(model: parent.model) { [weak self] in
                guard let self else { return }
                self.needsVisibleReconfigure = true
                self.applyPendingUpdatesIfResting()
            }
        }

        private func contentSizeCategoryDidChange() {
            cachedFonts = nil
            measuredHeader = nil
            preservingVisibleItem {
                layout?.invalidateMetrics()
            }
            reconfigureVisibleItems()
        }

        // MARK: Metrics

        func galleryLayoutMetrics(for collectionView: UICollectionView) -> ExploreGalleryGridMetrics {
            let insets = collectionView.adjustedContentInset
            let width = max(collectionView.bounds.width - insets.left - insets.right, 1)
            return ExploreGalleryGridMetrics(
                contentWidth: width,
                horizontalInset: horizontalInset,
                interitemSpacing: Spacing.medium,
                lineSpacing: Spacing.xLarge,
                headerHeight: headerHeight(width: width),
                artworkAspectRatio: artworkAspectRatio,
                displayScale: max(collectionView.traitCollection.displayScale, 1),
                text: fonts(for: collectionView.traitCollection).text,
                itemCount: circles.count
            )
        }

        func galleryLayoutRestColumns(for arrangements: ExploreGalleryArrangements) -> Int {
            let widthClass = densityClass(for: arrangements)
            var choice = parent.model.galleryColumnChoices[widthClass]
            #if DEBUG
            // Screenshots of every column count without a pinch, which the
            // iPhone Duo simulator cannot send (cominavi/cominavi#110).
            if choice == nil {
                let forced = UserDefaults.standard.integer(forKey: "cominavi-ui-testing-explore-columns")
                if forced > 0 { choice = forced }
            }
            #endif
            let columns = arrangements.clamped(choice ?? widthClass)
            collectionView?.accessibilityValue = String(localized: "\(columns) columns")
            // New arrangements at rest (the first layout among them): the
            // covers a pinch from here shows load a moment later.
            scheduleNeighbourPrefetch()
            return columns
        }

        /// The default column count for a width. A column count the attendee
        /// picks is remembered per default, so an iPhone choice does not
        /// carry over to a wide iPad window.
        private func densityClass(for arrangements: ExploreGalleryArrangements) -> Int {
            ExploreGalleryZoomGeometry.preferredInitialColumnCount(
                for: arrangements.metrics.contentWidth,
                isAccessibilityCategory: collectionView?.traitCollection
                    .preferredContentSizeCategory.isAccessibilityCategory ?? false
            )
        }

        private func fonts(for traits: UITraitCollection) -> ExploreGalleryCardFonts {
            let category = traits.preferredContentSizeCategory
            let scale = traits.displayScale
            let weight = traits.legibilityWeight
            if let cachedFonts, cachedFonts.category == category, cachedFonts.scale == scale,
               cachedFonts.weight == weight
            {
                return cachedFonts.fonts
            }
            let fonts = ExploreGalleryCardFonts(traits: traits)
            cachedFonts = (category, scale, weight, fonts)
            return fonts
        }

        private func headerHeight(width: CGFloat) -> CGFloat {
            if let measuredHeader, abs(measuredHeader.width - width) < 0.5,
               measuredHeader.version == headerVersion
            {
                return measuredHeader.height
            }
            let contentView = UIHostingConfiguration { parent.header }
                .margins(.all, 0)
                .makeContentView()
            let fitting = contentView.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            let scale = max(collectionView?.traitCollection.displayScale ?? 1, 1)
            let height = ceil(fitting.height * scale) / scale
            measuredHeader = (width, headerVersion, height)
            return height
        }

        private func pixelSizes(for arrangements: ExploreGalleryArrangements) -> [ExploreArtworkPixelSize] {
            if artworkPixelSizesMetrics != arrangements.metrics {
                artworkPixelSizesMetrics = arrangements.metrics
                artworkPixelSizes = arrangements.columnRange.map {
                    ExploreLayoutMetrics.artworkPixelSize(
                        width: arrangements[$0].itemSize.width,
                        displayScale: arrangements.metrics.displayScale
                    )
                }
            }
            return artworkPixelSizes
        }

        // MARK: Data source

        func numberOfSections(in collectionView: UICollectionView) -> Int {
            ExploreGalleryZoomGeometry.columnLevels.count
        }

        func collectionView(
            _ collectionView: UICollectionView,
            numberOfItemsInSection section: Int
        ) -> Int {
            circles.count
        }

        func collectionView(
            _ collectionView: UICollectionView,
            cellForItemAt indexPath: IndexPath
        ) -> UICollectionViewCell {
            // What a cell costs here limits how many a zoom frame builds
            // ahead (`ExploreGalleryLayout.buildTimeBudget`).
            let start = CACurrentMediaTime()
            defer { layout?.noteCellBuild(seconds: CACurrentMediaTime() - start) }
            #if DEBUG
                if let probe = ExploreGalleryZoomProbe.shared {
                    probe.count(.cellForItem)
                    return probe.time("cellForItem") { cell(for: indexPath, in: collectionView) }
                }
            #endif
            return cell(for: indexPath, in: collectionView)
        }

        private func cell(for indexPath: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ExploreGalleryCardCell.reuseIdentifier,
                for: indexPath
            ) as! ExploreGalleryCardCell
            madeCells.insert(ObjectIdentifier(cell))
            guard let arrangements = layout?.arrangements, circles.indices.contains(indexPath.item)
            else { return cell }
            let columns = ExploreGalleryLayout.columns(forSection: indexPath.section)
            let content = cardContent(
                item: indexPath.item,
                columns: columns,
                arrangements: arrangements,
                traits: collectionView.traitCollection
            )
            // A cell built ahead is not on screen yet: its text can come a
            // frame or two later, drawn off the main thread.
            let ahead = layout?.aheadItems[columns]?.contains(indexPath.item) == true
            cell.configure(with: content, textLater: ahead)
            let circle = content.circle
            let onSelect = parent.onSelect
            let onLongPress = parent.onLongPress
            cell.onOpen = { onSelect(circle.id) }
            cell.onViewArtwork = { onLongPress(circle.id) }
            return cell
        }

        /// What the card of `item` shows in the arrangement with `columns`.
        private func cardContent(
            item: Int,
            columns: Int,
            arrangements: ExploreGalleryArrangements,
            traits: UITraitCollection
        ) -> ExploreGalleryCardContent {
            let arrangement = arrangements[columns]
            let circle = circles[item]
            let sizes = pixelSizes(for: arrangements)
            let model = parent.model
            let bookmark = model.bookmark(for: circle)
            return ExploreGalleryCardContent(
                circle: circle,
                model: model,
                detail: arrangement.detail,
                width: arrangement.itemSize.width,
                artworkHeight: arrangement.artworkHeight,
                artworkPixelSize: sizes[arrangements.clamped(columns) - 1],
                fallbackPixelSizes: sizes,
                artworkAspectRatio: artworkAspectRatio,
                bookmark: bookmark,
                favoriteColorLabel: bookmark.flatMap { favoriteColorLabels[$0.color] },
                fonts: fonts(for: traits),
                traits: traits
            )
        }

        /// Starts drawing, off the main thread, the text of the cards the
        /// layout builds next (see `ExploreGalleryLayout.upcomingItems`), so
        /// the frame that builds one finds its text drawn.
        private func prefetchCardTexts(_ items: [(columns: Int, item: Int)]) {
            guard let collectionView, let arrangements = layout?.arrangements, !items.isEmpty else { return }
            let traits = collectionView.traitCollection
            for entry in items where circles.indices.contains(entry.item) {
                let content = cardContent(
                    item: entry.item, columns: entry.columns, arrangements: arrangements, traits: traits
                )
                guard let spec = ExploreGalleryCardTextImage.Spec(content: content) else { continue }
                guard ExploreGalleryCardTextImage.prefetch(spec) else { return }
            }
        }

        #if DEBUG
            func collectionView(
                _ collectionView: UICollectionView,
                willDisplay cell: UICollectionViewCell,
                forItemAt indexPath: IndexPath
            ) {
                ExploreGalleryZoomProbe.shared?.count(.cellShown)
            }

            func collectionView(
                _ collectionView: UICollectionView,
                didEndDisplaying cell: UICollectionViewCell,
                forItemAt indexPath: IndexPath
            ) {
                ExploreGalleryZoomProbe.shared?.count(.cellRemoved)
            }
        #endif

        func collectionView(
            _ collectionView: UICollectionView,
            viewForSupplementaryElementOfKind kind: String,
            at indexPath: IndexPath
        ) -> UICollectionReusableView {
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: Self.headerIdentifier,
                for: indexPath
            ) as! ExploreGalleryHeaderReusableView
            header.configure(with: parent.header)
            return header
        }

        /// A card opens only for a tap: a touch sequence that began at rest,
        /// with one finger that stayed within `tapSlop` of where it landed.
        /// A touch that lands while the grid zooms holds or drags the zoom,
        /// even when it lifts after the grid has come to rest. A drag across
        /// the grid moves nothing (the grid scrolls up and down only), so the
        /// scroll view does not take it and cancel the touch, and two fingers
        /// that pan or pinch are no tap either: neither opens the card under
        /// them, as a sideways swipe in the Photos grid opens no photo.
        private var acceptsCardTouches: Bool {
            guard !isZooming, !touchesBeganDuringZoom else { return false }
            guard let pinch else { return true }
            return pinch.sequenceTravel <= Self.tapSlop && pinch.sequenceTouchCount < 2
        }

        /// How far a finger may move and still tap a card, as far as a
        /// `UILongPressGestureRecognizer` lets one move.
        static var tapSlop: CGFloat { 10 }

        func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
            acceptsCardTouches
        }

        func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
            acceptsCardTouches
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            guard acceptsCardTouches, circles.indices.contains(indexPath.item) else { return }
            #if DEBUG
                ExploreGalleryZoomProbe.shared?.count(.cardOpened)
            #endif
            parent.onSelect(circles[indexPath.item].id)
        }

        // MARK: The zoom of a circle page

        /// Finds the card by its circle in the arrangement on screen: an
        /// update of the list or another column count can have moved it
        /// since the tap.
        func takeCover(ofCircle circleID: Int) -> ExploreCardCoverView? {
            guard !isZooming, let collectionView, let layout,
                  let item = circles.firstIndex(where: { $0.id == circleID })
            else { return nil }
            // An update under the open page can still wait for its layout.
            collectionView.layoutIfNeeded()
            let section = ExploreGalleryLayout.section(forColumns: layout.restColumns)
            guard let cell = collectionView.cellForItem(at: IndexPath(item: item, section: section))
                as? ExploreGalleryCardCell
            else { return nil }
            let cover = cell.card.convert(cell.card.coverFrame, to: collectionView)
            let visible = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
            guard cover.intersects(visible) else { return nil }
            return cell.card.takeCoverView()
        }

        // MARK: Gestures

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is ExploreGalleryPinchGestureRecognizer {
                return !circles.isEmpty && layout?.arrangements != nil
            }
            if gestureRecognizer === longPress {
                return acceptsCardTouches
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // A two-finger drag may start as a scroll and turn into a pinch.
            // The pinch then stops the scroll, so only one of them moves the
            // grid at a time.
            (gestureRecognizer is ExploreGalleryPinchGestureRecognizer
                && otherGestureRecognizer === collectionView?.panGestureRecognizer)
                || (otherGestureRecognizer is ExploreGalleryPinchGestureRecognizer
                    && gestureRecognizer === collectionView?.panGestureRecognizer)
        }

        @objc func handlePinch(_ gesture: ExploreGalleryPinchGestureRecognizer) {
            #if DEBUG
                if let probe = ExploreGalleryZoomProbe.shared {
                    probe.time("pinch") { followPinch(gesture) }
                    return
                }
            #endif
            followPinch(gesture)
        }

        private func followPinch(_ gesture: ExploreGalleryPinchGestureRecognizer) {
            guard let collectionView, let arrangements = layout?.arrangements else { return }
            // Touch times, so the release velocity does not depend on when
            // the main thread got to the event.
            let now = gesture.eventTime > 0 ? gesture.eventTime : CACurrentMediaTime()
            switch gesture.state {
            case .began:
                let touches = viewportTouches(of: gesture, in: collectionView)
                guard !touches.isEmpty else { return }
                pinchTouchIDs = gesture.trackedTouches.map(ObjectIdentifier.init)
                // A pinch from rest holds the content that was under the
                // fingers when they started to pinch, before the recognizer's
                // hysteresis: its first frame puts it under them, spread and
                // all, instead of starting from where they are now.
                var start = (touches: touches, time: now)
                if case .rest = phase, let pair = gesture.pairStart, pair.locations.count == touches.count {
                    start = (pair.locations.map { viewportPoint($0, in: collectionView) }, pair.time)
                }
                // The gallery's clock: when this frame reaches the screen.
                let clock = presentationTime(ofDrawAt: CACurrentMediaTime()) ?? CACurrentMediaTime()
                // One finger that lands on a settle scrolls, and the settle
                // runs on under it (`ExploreGalleryFingerScroll`).
                var grabbed: (settle: ExploreGallerySettle, origin: Double)?
                if touches.count == 1, case .settling(let settle, let startTime) = phase {
                    grabbed = (handingOff ?? settle, startTime ?? clock)
                }
                let state = takeOverZoom(touches: start.touches, arrangements: arrangements)
                var tracker = ExploreGalleryPinchTracker(
                    state: state,
                    touches: start.touches,
                    time: start.time,
                    arrangements: arrangements,
                    viewport: viewport(of: collectionView),
                    spring: settleSpring,
                    settle: grabbed,
                    clock: clock
                )
                #if DEBUG
                    probeEvents.append("began")
                    probeFingerContent = [:]
                    followProbeFingerContent(
                        tracker.state, touches: start.touches, warming: [], arrangements: arrangements
                    )
                #endif
                if start.touches != touches {
                    tracker.update(touches: touches, time: now, arrangements: arrangements, clock: clock)
                    #if DEBUG
                        probeStartTouches = start.touches
                        followProbeFingerContent(
                            tracker.state, touches: touches, warming: tracker.warming, arrangements: arrangements
                        )
                    #endif
                }
                phase = .pinching(tracker)
                // The first frame of a pinch is its costliest: every cell
                // takes its zoom attributes, and a cell built in it costs
                // about twice what it does later (0.19 against 0.11 ms,
                // median). It builds only the cards it shows that have no
                // cell; the next frames build ahead.
                draw(
                    tracker.state, arrangements: arrangements, warming: tracker.warming,
                    restPoses: restPoses(of: tracker, arrangements: arrangements),
                    barsOffset: pinchBarsOffset(tracker),
                    changes: .hold
                )
                lastPinchDraw = clock
                pinchPictures = []
                notePinchPicture(touchTime: now)
                #if DEBUG
                    probePresented = presentationTime(ofDrawAt: CACurrentMediaTime())
                    probeTouchTime = now
                #endif
                startDisplayLink()

            case .changed:
                updatePinch(gesture)

            case .ended, .cancelled, .failed:
                guard case .pinching(let tracker) = phase else { return }
                // A drag with one finger glides on like a scroll, up or down
                // only, while the settle under it goes on to rest; a pinch
                // springs back to its rest pose, from the last pinch picture.
                let origin = releaseOrigin()
                let clock = origin ?? presentationTime(ofDrawAt: CACurrentMediaTime()) ?? CACurrentMediaTime()
                let release = tracker.release(at: now, clock: clock, arrangements: arrangements)
                #if DEBUG
                    probeEvents.append("release")
                    probeReleaseVelocity = release.velocity
                #endif
                startSettle(
                    from: release.state,
                    referencePoint: release.referencePoint,
                    velocity: release.velocity,
                    arrangements: arrangements,
                    columns: release.columns,
                    glides: tracker.touches.count == 1,
                    origin: origin
                )

            default:
                break
            }
        }

        /// Follows the pinch's touches. Runs for every move, and at once when
        /// a finger lands or lifts.
        private func updatePinch(_ gesture: ExploreGalleryPinchGestureRecognizer) {
            guard case .pinching(var tracker) = phase,
                  let collectionView, let arrangements = layout?.arrangements
            else { return }
            let touches = viewportTouches(of: gesture, in: collectionView)
            guard !touches.isEmpty else { return }
            let ids = gesture.trackedTouches.map(ObjectIdentifier.init)
            let replaced = ids.count == pinchTouchIDs.count && ids != pinchTouchIDs
            pinchTouchIDs = ids
            let previousTouches = tracker.touches
            let previousCount = previousTouches.count
            let touchTime = gesture.eventTime > 0 ? gesture.eventTime : CACurrentMediaTime()
            let clock = presentationTime(ofDrawAt: CACurrentMediaTime()) ?? CACurrentMediaTime()
            let state = tracker.update(
                touches: touches,
                time: touchTime,
                arrangements: arrangements,
                replacingTouches: replaced,
                clock: clock
            )
            let warmingChanged = tracker.warming != drawnWarming
            phase = .pinching(tracker)
            #if DEBUG
                if touches.count != previousCount || replaced {
                    probeEvents.append("rebase")
                    probeFingerContent = [:]
                    probeRebases.append((previousTouches, touches))
                }
                followProbeFingerContent(
                    state, touches: tracker.touches, warming: tracker.warming, arrangements: arrangements
                )
            #endif
            // A touch event that moves nothing draws nothing.
            guard touches != previousTouches || replaced || warmingChanged else { return }
            let moved = drawnState.map { !Self.samePicture($0, state) } ?? true
            draw(
                state, arrangements: arrangements, warming: tracker.warming,
                restPoses: restPoses(of: tracker, arrangements: arrangements),
                barsOffset: pinchBarsOffset(tracker)
            )
            lastPinchDraw = clock
            if moved {
                notePinchPicture(touchTime: touchTime)
            }
            #if DEBUG
                probePresented = presentationTime(ofDrawAt: CACurrentMediaTime())
                if moved {
                    probeTouchTime = touchTime
                }
            #endif
        }

        #if DEBUG
            /// Keeps, for the probe, the content first under the fingers in
            /// each arrangement `state` draws. An arrangement new to the zoom
            /// takes the content the others follow, where they draw it now
            /// (in the rubber band that is not under the fingers), or the
            /// content under the fingers when none follows any yet. The base
            /// arrangement can change during a zoom, so the content is held
            /// per arrangement.
            private func followProbeFingerContent(
                _ state: ExploreGalleryZoomState,
                touches: [CGPoint],
                warming: Set<Int>,
                arrangements: ExploreGalleryArrangements
            ) {
                guard ExploreGalleryZoomProbe.shared != nil else { return }
                let layers = arrangements.frame(for: state, warming: warming).layers
                let followed = layers.first { probeFingerContent[$0.columns] != nil }
                let onScreen = followed.map { layer in
                    (probeFingerContent[layer.columns] ?? []).map { layer.pose.viewportPoint($0) }
                } ?? touches
                let drawn = Set(layers.map(\.columns))
                probeFingerContent = probeFingerContent.filter { drawn.contains($0.key) }
                for layer in layers where probeFingerContent[layer.columns] == nil {
                    probeFingerContent[layer.columns] = onScreen.map { layer.pose.restPoint($0) }
                }
            }
        #endif

        private func notePinchPicture(touchTime: CFTimeInterval) {
            guard let presentation = presentationTime(ofDrawAt: CACurrentMediaTime()) else {
                pinchPictures = []
                return
            }
            let picture = PinchPicture(presentation: presentation, touchTime: touchTime)
            if let last = pinchPictures.last, abs(last.presentation - presentation) < 1e-6 {
                pinchPictures[pinchPictures.count - 1] = picture
            } else {
                pinchPictures = Array((pinchPictures + [picture]).suffix(2))
            }
        }

        /// When the spring starts, on the screen's clock: the frame this
        /// release draws shows the spring at its time since then.
        ///
        /// The spring starts from the newest pinch picture at that picture's
        /// touch time. Each frame shows the touches of one frame later than
        /// the frame before it, so this frame shows the touch time of the
        /// last picture drawn in an earlier frame plus the frames since. The
        /// spring's time is that less the newest picture's touch time: a
        /// whole frame when the fingers lift a frame after their last move,
        /// the rest of the frame when they move part of a frame and lift in
        /// the same one (the release frame then moves by the fingers' part
        /// step and the spring's rest of the step), and no more than one
        /// frame when the fingers held still before they lifted.
        private func releaseOrigin() -> CFTimeInterval? {
            guard let newest = pinchPictures.last, let clock = frameClock,
                  let presented = presentationTime(ofDrawAt: CACurrentMediaTime())
            else { return nil }
            let earlier = pinchPictures.last { $0.presentation < presented - clock.duration / 2 }
            let shown = earlier.map { presented - $0.presentation + $0.touchTime } ?? newest.touchTime
            let time = min(max(shown - newest.touchTime, 0), clock.duration)
            #if DEBUG
                probeReleaseClock = [
                    newest.touchTime, earlier?.presentation ?? .nan, earlier?.touchTime ?? .nan,
                ]
            #endif
            return presented - time
        }

        /// True when two states draw the same picture to well under a pixel:
        /// a touch event whose positions differ only by rounding.
        private static func samePicture(_ a: ExploreGalleryZoomState, _ b: ExploreGalleryZoomState) -> Bool {
            guard a.columns == b.columns, a.placements == b.placements else { return false }
            return abs(log(a.pose.scale / b.pose.scale)) < 1e-7
                && abs(a.pose.translation.x - b.pose.translation.x) < 1e-3
                && abs(a.pose.translation.y - b.pose.translation.y) < 1e-3
        }

        private func viewportTouches(
            of gesture: ExploreGalleryPinchGestureRecognizer,
            in collectionView: UICollectionView
        ) -> [CGPoint] {
            gesture.locations(in: collectionView).map { viewportPoint($0, in: collectionView) }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, acceptsCardTouches,
                  let collectionView
            else { return }
            let location = gesture.location(in: collectionView)
            // Cells built ahead for a zoom share the screen with the ones
            // drawn, at zero opacity; only a drawn one is under the finger.
            guard let cell = collectionView.visibleCells.first(where: {
                $0.alpha > 0.01 && !$0.isHidden && $0.frame.contains(location)
            }),
                  let indexPath = collectionView.indexPath(for: cell),
                  circles.indices.contains(indexPath.item)
            else { return }
            parent.onLongPress(circles[indexPath.item].id)
        }

        private func viewportPoint(_ point: CGPoint, in collectionView: UICollectionView) -> CGPoint {
            CGPoint(x: point.x - collectionView.bounds.minX, y: point.y - collectionView.bounds.minY)
        }

        /// Stops whatever moves the grid (a settle, the scroll view's own
        /// drag or deceleration) and returns the state on screen. The scroll
        /// view stays off until the zoom has settled, so it never writes the
        /// content offset at the same time as the zoom.
        private func takeOverZoom(
            touches: [CGPoint],
            arrangements: ExploreGalleryArrangements
        ) -> ExploreGalleryZoomState {
            guard let collectionView, let layout else {
                return ExploreGalleryZoomState(columns: 2, pose: .rest(boundsOrigin: .zero))
            }
            // At rest the search field is open or collapsed: open, its
            // height now is its full height.
            _ = searchFieldSpan()
            // The bars and the header hold where they are while fingers are
            // down: where the grid rests, or where a settle the touch grabs
            // has brought them.
            bars = (.held(at: collectionView.contentOffset.y), nil)
            barsFollow = nil
            collectionView.panGestureRecognizer.isEnabled = false
            longPress?.isEnabled = false
            handingOff = nil
            cancelNeighbourPrefetch()
            if case .rest = phase {
                collectionView.setContentOffset(collectionView.contentOffset, animated: false)
                collectionView.holdsContentOffset = true
                return ExploreGalleryZoomState(
                    columns: layout.restColumns,
                    pose: .rest(boundsOrigin: collectionView.bounds.origin)
                )
            }
            // A touch that grabs a settle continues from the frame on screen,
            // with the bars where the settle left them. Arrangements that are
            // not visible lose their placement, so the next one to fade in is
            // placed under the new fingers.
            guard let state = drawnState else {
                return ExploreGalleryZoomState(
                    columns: layout.restColumns,
                    pose: .rest(boundsOrigin: collectionView.bounds.origin)
                )
            }
            return arrangements.keepingVisiblePlacements(state)
        }

        /// Draws one zoom frame: the layout places every cell from `state`.
        /// The picture is locked to the viewport, so the content offset only
        /// drives the bars, their scroll edge effects, the scroll indicator
        /// and the header: the frame sets `barsOffset` (see
        /// `ExploreGalleryBarsMotion`) and draws the header where a scroll
        /// at that offset shows it. While two fingers pinch that is where
        /// they landed; while one finger scrolls, and in its glide, it
        /// follows the picture as in a scroll; in a pinch's settle it springs
        /// to the rest offset. The last settle frame leaves the rest offset,
        /// so the end of the settle changes nothing.
        private func draw(
            _ state: ExploreGalleryZoomState,
            arrangements: ExploreGalleryArrangements,
            warming: Set<Int> = [],
            restPoses: [Int: ExploreGalleryPose] = [:],
            barsOffset barsY: CGFloat,
            changes: ExploreGalleryLayout.CellChanges = .pinch,
            viewport frameViewport: ExploreGalleryViewport? = nil
        ) {
            guard let collectionView, let layout else { return }
            let start = CACurrentMediaTime()
            // A frame that draws what is on screen already does nothing: a
            // finger that lands in the frame of a release takes the picture
            // the release drew, and the layout pass is not run twice.
            if let drawnState, Self.samePicture(drawnState, state), warming == drawnWarming,
               abs(barsY - drawnBars.offsetY) < 1e-6
            {
                return
            }
            var changes = changes
            // UIKit lays the navigation bar out again in a frame that opens
            // or closes the search field, as in a scroll; such a frame builds
            // and retires no cell ahead, so the two costs do not add up.
            // (Reading the viewport converts the search field's frame and
            // asks for the adjusted insets: skipped when the bars hold.)
            if changes != .hold, barsY != drawnBars.offsetY,
               movesSearchField(
                   from: drawnBars.offsetY, to: barsY, in: frameViewport ?? viewport(of: collectionView)
               )
            {
                changes = .hold
            }
            if changes != .hold, let clock = frameClock?.timestamp {
                if clock == cellChangeFrame {
                    changes = .hold
                } else {
                    cellChangeFrame = clock
                }
            }
            drawnState = state
            drawnWarming = warming
            var frame = arrangements.frame(for: state, warming: warming)
            for index in frame.layers.indices {
                frame.layers[index].restPose = restPoses[frame.layers[index].columns]
            }
            let insets = collectionView.adjustedContentInset
            let currentY = collectionView.contentOffset.y
            frame.headerViewportY = -barsY
            drawnBars = (barsY, frame.pictureOffsetY)
            let targetY = frame.scrollOffsetY
            // The content stays tall enough for the offset, or UIKit would
            // pull the offset back in its own layout pass.
            frame.contentHeight = max(
                frame.contentHeight,
                max(targetY, currentY) + collectionView.bounds.height - insets.bottom
            )
            UIView.performWithoutAnimation {
                probeTime("zoomFrame") { layout.setZoomFrame(frame, changes: changes) }
                probeTime("zoomOffset") { setZoomOffset(targetY) }
                probeTime("zoomLayout") { collectionView.layoutIfNeeded() }
            }
            clipZoom(to: frame, arrangements: arrangements)
            // A frame that changes no cell (a pinch's first, the release)
            // leaves the prefetch to the next: in the first frame of a
            // pinch it asks for every cover again and cost up to 5 ms.
            if changes != .hold {
                probeTime("coverPrefetch") {
                    prefetchCovers(for: frame, arrangements: arrangements)
                    prefetchCardTexts(layout.upcomingItems)
                }
            }
            #if DEBUG
                probeWorkMilliseconds = (CACurrentMediaTime() - start) * 1_000
            #endif
        }

        /// Where each arrangement the pinch builds ahead comes to rest if the
        /// fingers lift now and the settle takes the zoom into it: the card
        /// under the fingers stays under them, at rest size, and the offset
        /// comes back into the scrollable range. A pinch fast enough to carry
        /// its settle into the next arrangement finds that arrangement's
        /// resting screenful built (see `ExploreGalleryZoomLayer.restPose`).
        private func restPoses(
            of tracker: ExploreGalleryPinchTracker,
            arrangements: ExploreGalleryArrangements
        ) -> [Int: ExploreGalleryPose] {
            guard let collectionView else { return [:] }
            let viewport = viewport(of: collectionView)
            let reference = tracker.referencePoint
            var poses: [Int: ExploreGalleryPose] = [:]
            for columns in tracker.warming {
                let anchor = arrangements.pose(of: columns, in: tracker.state).restPoint(reference)
                let offset = viewport.restOffset(
                    y: anchor.y - reference.y,
                    contentHeight: arrangements[columns].contentHeight,
                    displayScale: arrangements.metrics.displayScale
                )
                poses[columns] = .rest(boundsOrigin: offset)
            }
            return poses
        }

        /// Runs `body`, and with the zoom probe on adds its main-thread time
        /// to the frame's timer `name`.
        private func probeTime(_ name: String, _ body: () -> Void) {
            #if DEBUG
                if let probe = ExploreGalleryZoomProbe.shared {
                    probe.time(name, body)
                    return
                }
            #endif
            body()
        }

        /// Where the zoom's mask cuts the picture off, in viewport points;
        /// nil when nothing is cut.
        fileprivate private(set) var zoomClipTop: CGFloat?
        private var zoomMask: CALayer?

        /// Cuts off whatever a zoom frame draws above the top of the content
        /// a scroll at its offset shows: above the header, and above the
        /// bars while the content has not passed under them. A scroll draws
        /// nothing there. In a crossfade the arrangements' tops differ, and
        /// near the top of the list one of them can reach above the header
        /// that the frame draws between them; under the bars without their
        /// scroll edge effect (which UIKit shows only once the offset has
        /// passed the top), it would show unblurred. Off in every frame that
        /// draws nothing there on screen (see `clipLine(of:topInset:)`).
        private func clipZoom(to frame: ExploreGalleryZoomFrame?, arrangements: ExploreGalleryArrangements) {
            guard let collectionView else { return }
            let clipTop = frame.flatMap {
                arrangements.clipLine(of: $0, topInset: collectionView.adjustedContentInset.top)
            }
            zoomClipTop = clipTop
            guard let clipTop else {
                if collectionView.layer.mask != nil {
                    collectionView.layer.mask = nil
                }
                return
            }
            let mask = zoomMask ?? CALayer()
            zoomMask = mask
            mask.backgroundColor = UIColor.black.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // From the line to well past the bottom of the screen: the
            // mask covers every point below the line, whatever the line.
            let bounds = collectionView.bounds
            mask.frame = CGRect(
                x: bounds.minX - bounds.width,
                y: bounds.minY + clipTop,
                width: bounds.width * 3,
                height: max(bounds.height - clipTop, 0) + bounds.height
            )
            if collectionView.layer.mask !== mask {
                collectionView.layer.mask = mask
            }
            CATransaction.commit()
        }

        /// Sets the content offset of a zoom frame. The bars follow it as
        /// they follow a scroll; the collection view keeps UIKit from moving
        /// it again when they change the top inset (see
        /// `ExploreTouchCancellingCollectionView.holdsContentOffset`).
        private func setZoomOffset(_ y: CGFloat) {
            guard let collectionView, collectionView.contentOffset.y != y else { return }
            collectionView.setZoomContentOffset(CGPoint(x: collectionView.contentOffset.x, y: y))
        }

        /// The search field that collapses into the navigation bar as the
        /// grid scrolls, if there is one.
        private func collapsingSearchBar() -> UISearchBar? {
            if let searchField, searchField.window != nil { return searchField }
            var responder: UIResponder? = collectionView
            while let next = responder?.next {
                if let item = (next as? UIViewController)?.navigationItem, let controller = item.searchController {
                    searchField = item.hidesSearchBarWhenScrolling ? controller.searchBar : nil
                    return searchField
                }
                responder = next
            }
            return nil
        }

        private weak var searchField: UISearchBar?
        /// The search field's height when open. Part open, the field is only
        /// as tall as it shows, so this is the tallest it has been.
        private var searchFieldHeight: CGFloat = 0

        /// True when the search field shows a different height at content
        /// offset `b` than at `a`: the frame that moves the offset from one
        /// to the other opens or closes it some way.
        private func movesSearchField(from a: CGFloat, to b: CGFloat, in viewport: ExploreGalleryViewport) -> Bool {
            guard let collapsed = viewport.collapsedTopInset else { return false }
            func height(_ offset: CGFloat) -> CGFloat {
                min(max(-offset, collapsed), viewport.topInset) - collapsed
            }
            return abs(height(a) - height(b)) > 0.01
        }

        /// Where the search field is, in viewport points: its top (the top
        /// inset with it collapsed) and its bottom when open (the top inset
        /// with it open). Nil without a field that collapses as the grid
        /// scrolls.
        private func searchFieldSpan() -> (collapsed: CGFloat, open: CGFloat)? {
            guard let collectionView, let field = collapsingSearchBar(), field.window === collectionView.window
            else { return nil }
            let frame = field.convert(field.bounds, to: collectionView)
            searchFieldHeight = max(searchFieldHeight, frame.height)
            let top = frame.minY - collectionView.bounds.minY
            return (top, top + searchFieldHeight)
        }

        /// Starts loading the covers each arrangement of `frame` will show
        /// before its cards appear: what it covers at the size it shrinks to
        /// next (a fifth smaller, and at least its rest size), around the
        /// middle of the screen first. The cards then draw their covers in
        /// their first frame instead of the loading fill.
        private func prefetchCovers(for frame: ExploreGalleryZoomFrame, arrangements: ExploreGalleryArrangements) {
            guard let collectionView, !circles.isEmpty else { return }
            guard ExploreGalleryCoverPrefetcher.shared.hasCapacity else { return }
            let size = collectionView.bounds.size
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            for layer in frame.layers.sorted(by: { $0.weight > $1.weight }) {
                let grow = 1 / min(0.8, 1 / layer.pose.scale)
                let region = CGRect(
                    x: middle.x - size.width * grow / 2,
                    y: middle.y - size.height * grow / 2,
                    width: size.width * grow,
                    height: size.height * grow
                )
                let items = coverItems(
                    of: layer.columns, pose: layer.pose, in: region, arrangements: arrangements,
                    excluding: prefetchedItems
                )
                guard prefetchCovers(of: items, arrangements: arrangements) else { return }
            }
        }

        /// The cards of `columns` drawn with `pose` in the viewport rect
        /// `region`, nearest its middle first, leaving out `excluding`.
        private func coverItems(
            of columns: Int,
            pose: ExploreGalleryPose,
            in region: CGRect,
            arrangements: ExploreGalleryArrangements,
            excluding: Set<ExploreGalleryLayoutItem> = []
        ) -> [ExploreGalleryLayoutItem] {
            let arrangement = arrangements[columns]
            let center = pose.restPoint(CGPoint(x: region.midX, y: region.midY))
            func distance(_ item: Int) -> CGFloat {
                let point = arrangement.center(ofItem: item)
                return hypot(point.x - center.x, point.y - center.y)
            }
            return arrangement.items(in: pose.restRect(region))
                .filter { circles.indices.contains($0) }
                .map { ExploreGalleryLayoutItem(columns: columns, item: $0) }
                .filter { !excluding.contains($0) }
                .sorted { distance($0.item) < distance($1.item) }
        }

        /// Starts loading the covers of `items` in order, at the size their
        /// arrangement shows them. Returns false when the prefetcher became
        /// busy before it got through them.
        private func prefetchCovers(of items: [ExploreGalleryLayoutItem], arrangements: ExploreGalleryArrangements) -> Bool {
            let prefetcher = ExploreGalleryCoverPrefetcher.shared
            let sizes = pixelSizes(for: arrangements)
            let model = parent.model
            for entry in items where circles.indices.contains(entry.item) {
                guard prefetcher.prefetch(
                    circles[entry.item],
                    pixelSize: sizes[arrangements.clamped(entry.columns) - arrangements.columnRange.lowerBound],
                    aspectRatio: artworkAspectRatio,
                    model: model
                ) else { return false }
                prefetchedItems.insert(entry)
            }
            return true
        }

        /// At rest, a moment after the grid stops, starts loading the covers
        /// the arrangements one column either side show when a pinch from
        /// here brings them in, so their cards draw covers in the first frame
        /// they appear even when the pinch is too fast for the zoom's own
        /// prefetch. Each is placed as a pinch at the middle of the screen
        /// places it, halfway through its crossfade; the covers nearest the
        /// middle of the screen go first, whichever arrangement they are in.
        /// While the prefetcher is busy it tries again; any scroll or zoom
        /// cancels it.
        private func scheduleNeighbourPrefetch(after delay: Duration = .milliseconds(250)) {
            neighbourPrefetch?.cancel()
            neighbourPrefetch = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.neighbourPrefetch = nil
                self.prefetchNeighbourCovers()
            }
        }

        @objc private func codeDidLoad() {
            warmTraitsIfResting()
        }

        /// See `ExploreGalleryTraitWarmer`: at rest only, between frames that
        /// move nothing.
        private func warmTraitsIfResting() {
            guard case .rest = phase, let collectionView, !collectionView.isTracking,
                  !collectionView.isDragging, !collectionView.isDecelerating
            else { return }
            ExploreGalleryTraitWarmer.warmIfNeeded(in: collectionView)
        }

        private func cancelNeighbourPrefetch() {
            neighbourPrefetch?.cancel()
            neighbourPrefetch = nil
            stopRestWarming()
            ExploreGalleryCardViewPool.shared.stopFilling()
        }

        /// About how many cells a zoom keeps at once at most: the three
        /// arrangements with the most cards on screen (two crossfading and
        /// one built ahead), each over the screen and the reach past its
        /// edges that the layout builds ahead, and a row more.
        private func zoomCellEstimate(_ arrangements: ExploreGalleryArrangements) -> Int {
            guard let collectionView else { return 0 }
            let height = collectionView.bounds.height * (1 + 2 * ExploreGalleryLayout.overscan)
            let counts = arrangements.columnRange.map { columns in
                let arrangement = arrangements[columns]
                let rows = Int(ceil(height / max(arrangement.rowPitch, 1))) + 1
                return min(rows * columns, arrangement.itemCount)
            }
            return counts.sorted(by: >).prefix(3).reduce(0, +)
        }

        /// Makes, while the grid rests, the card views of the cells a zoom
        /// from here still has to create.
        private func fillCardViewPool(_ arrangements: ExploreGalleryArrangements) {
            ExploreGalleryCardViewPool.shared.fill(
                to: max(zoomCellEstimate(arrangements) - madeCells.count, 0)
            )
        }

        private func prefetchNeighbourCovers() {
            warmTraitsIfResting()
            guard case .rest = phase, let collectionView, let layout, let arrangements = layout.arrangements,
                  !collectionView.isDragging, !collectionView.isDecelerating,
                  let plan = neighbourPlan(withCovers: true)
            else { return }
            if !prefetchCovers(of: plan.covers, arrangements: arrangements) {
                scheduleNeighbourPrefetch(after: .milliseconds(150))
            }
            prefetchedItems = []
            warmTargetOffset = collectionView.contentOffset.y
            layout.setRestWarmTarget(plan.cells)
            startRestWarming()
            fillCardViewPool(arrangements)
        }

        /// The content offset the rest target of cells built ahead was made
        /// for (see `followScrollWithWarmCells`).
        private var warmTargetOffset: CGFloat?
        /// The speed of a scroll at rest, in points per second, and its last
        /// offset and time.
        private var scrollSpeed: CGFloat = 0
        private var lastScroll: (offset: CGFloat, time: CFTimeInterval)?
        /// Slower than this a scroll at rest keeps building cells ahead, one
        /// per frame: a pinch that starts from a slow scroll or a drag that
        /// turns into a pinch then finds the neighbours' cells built.
        private static var warmingScrollSpeed: CGFloat { 1_500 }

        /// Moves the cells built ahead with a scroll at rest. Every half row
        /// the target follows the grid, so the cells already built for cards
        /// still in reach stay, and only those that left it retire. Without
        /// this every cell built ahead would retire during the scroll, and a
        /// pinch that starts from it would build a screenful in its first
        /// frame.
        private func followScrollWithWarmCells() {
            guard case .rest = phase, let collectionView, let layout, let arrangements = layout.arrangements
            else { return }
            let now = CACurrentMediaTime()
            let offset = collectionView.contentOffset.y
            if let lastScroll, now > lastScroll.time {
                let speed = abs(offset - lastScroll.offset) / CGFloat(now - lastScroll.time)
                scrollSpeed = (scrollSpeed + speed) / 2
            }
            lastScroll = (offset, now)
            let step = arrangements[layout.restColumns].rowPitch / 2
            if let warmTargetOffset, abs(offset - warmTargetOffset) < step { return }
            guard let plan = neighbourPlan(withCovers: false) else { return }
            warmTargetOffset = offset
            layout.setRestWarmTarget(plan.cells)
            startRestWarming()
        }

        /// Where the arrangements either side of the rest one join a pinch
        /// from here: the cells to keep built ahead for them, by arrangement,
        /// most wanted first, and with `withCovers` the covers to load first,
        /// nearest the middle of the screen first.
        private func neighbourPlan(
            withCovers: Bool
        ) -> (covers: [ExploreGalleryLayoutItem], cells: [Int: [Int]])? {
            guard case .rest = phase, let collectionView, let layout, let arrangements = layout.arrangements,
                  !circles.isEmpty
            else { return nil }
            let rest = ExploreGalleryZoomState(
                columns: layout.restColumns,
                pose: .rest(boundsOrigin: collectionView.bounds.origin)
            )
            let viewport = CGRect(origin: .zero, size: collectionView.bounds.size)
            let middle = CGPoint(x: viewport.midX, y: viewport.midY)
            let overscan = ExploreGalleryLayout.overscan
            let reach = viewport.insetBy(dx: -viewport.width * overscan, dy: -viewport.height * overscan)
            var items: [(entry: ExploreGalleryLayoutItem, distance: CGFloat)] = []
            var warmTarget: [Int: [Int]] = [:]
            for columns in [rest.columns - 1, rest.columns + 1] where arrangements.columnRange.contains(columns) {
                guard let placed = arrangements.placement(
                    of: columns, in: rest, from: rest.columns, reference: middle
                ) else { continue }
                var state = rest
                state.placements[columns] = placed.placement
                state.links[columns] = placed.link
                let joining = arrangements.pose(of: columns, in: state)
                let shared = arrangements[columns].artworkCenter(ofItem: placed.link.item)
                // Its covers on screen where it enters the crossfade (half
                // way to its rest size) and where it rests (its own rest
                // size about the shared card): a pinch can end either way.
                let pose = ExploreGalleryPose.anchoring(
                    shared,
                    at: joining.viewportPoint(shared),
                    scale: sqrt(joining.scale)
                )
                let resting = ExploreGalleryPose.anchoring(shared, at: joining.viewportPoint(shared), scale: 1)
                var seen: Set<ExploreGalleryLayoutItem> = []
                for each in withCovers ? [pose, resting] : [] {
                    for entry in coverItems(of: columns, pose: each, in: viewport, arrangements: arrangements)
                        where seen.insert(entry).inserted
                    {
                        let point = each.viewportPoint(arrangements[columns].center(ofItem: entry.item))
                        items.append((entry, hypot(point.x - middle.x, point.y - middle.y)))
                    }
                }
                // Its cells too, with the cards just past the screen's edges:
                // where it joins a pinch about the middle first, then where
                // it joins a pinch about any card on screen. Each card places
                // it differently (the card under the fingers lines up), and
                // a pinch's first frame can be anywhere in the crossfade, so
                // each placement counts the cards it shows at the crossfade's
                // edge where it is drawn smallest and shows the most. A
                // pinch's first frame then finds the cells it draws built.
                var cells = coverItems(of: columns, pose: pose, in: reach, arrangements: arrangements).map(\.item)
                var built = Set(cells)
                let smallest = Self.smallestCrossfadeScale(of: columns, from: rest.columns, arrangements: arrangements)
                let restArrangement = arrangements[rest.columns]
                let onScreen = restArrangement.items(in: rest.pose.restRect(viewport))
                for item in onScreen {
                    let card = rest.pose.viewportPoint(restArrangement.artworkCenter(ofItem: item))
                    let reference = CGPoint(
                        x: min(max(card.x, 0), viewport.width), y: min(max(card.y, 0), viewport.height)
                    )
                    guard let other = arrangements.placement(
                        of: columns, in: rest, from: rest.columns, reference: reference
                    ) else { continue }
                    var state = rest
                    state.placements[columns] = other.placement
                    state.links[columns] = other.link
                    let joins = arrangements.pose(of: columns, in: state)
                    let otherPose = ExploreGalleryPose.anchoring(
                        joins.restPoint(reference),
                        at: reference,
                        scale: smallest
                    )
                    for entry in coverItems(of: columns, pose: otherPose, in: viewport, arrangements: arrangements)
                        where built.insert(entry.item).inserted
                    {
                        cells.append(entry.item)
                    }
                }
                warmTarget[columns] = cells
            }
            return (items.sorted { $0.distance < $1.distance }.map(\.entry), warmTarget)
        }

        /// The scale at which `columns` is drawn smallest while it has
        /// weight in its crossfade with its neighbour `restColumns`: at the
        /// edge of their band nearer more columns.
        static func smallestCrossfadeScale(
            of columns: Int,
            from restColumns: Int,
            arrangements: ExploreGalleryArrangements
        ) -> CGFloat {
            let wide = arrangements.logWidth(columns: min(columns, restColumns))
            let narrow = arrangements.logWidth(columns: max(columns, restColumns))
            let halfWidth = min(ExploreGalleryArrangements.crossfadeHalfWidth, max(wide - narrow, 0) / 4)
            return exp((wide + narrow) / 2 - halfWidth - arrangements.logWidth(columns: columns))
        }

        /// Builds the cells the layout keeps built ahead at rest, a few per
        /// display frame, and retires those it no longer wants, until there
        /// is nothing left to do or the grid zooms. During a scroll it builds
        /// one per frame, and none while the scroll is fast.
        private func startRestWarming() {
            guard restWarmLink == nil else { return }
            let target = ExploreGalleryDisplayLinkTarget { [weak self] link in
                guard let self, case .rest = self.phase, let collectionView = self.collectionView else {
                    link.invalidate()
                    self?.restWarmLink = nil
                    return
                }
                let scrolling = collectionView.isDragging || collectionView.isDecelerating
                let builds = scrolling
                    ? (self.scrollSpeed < Self.warmingScrollSpeed ? 1 : 0)
                    : ExploreGalleryLayout.warmingBudget
                let more = self.layout?.buildRestWarmItems(builds: builds, retires: ExploreGalleryLayout.retireBudget)
                self.prefetchCardTexts(self.layout?.upcomingItems ?? [])
                guard more == true else {
                    link.invalidate()
                    self.restWarmLink = nil
                    return
                }
            }
            let link = CADisplayLink(target: target, selector: #selector(ExploreGalleryDisplayLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            restWarmLink = link
        }

        private func stopRestWarming() {
            restWarmLink?.invalidate()
            restWarmLink = nil
        }

        private func startSettle(
            from state: ExploreGalleryZoomState,
            referencePoint: CGPoint,
            velocity: ExploreGalleryVelocity,
            arrangements: ExploreGalleryArrangements,
            columns: Int? = nil,
            glides: Bool = false,
            origin: CFTimeInterval? = nil
        ) {
            guard let collectionView else { return }
            let settle = ExploreGallerySettle(
                releasing: state,
                referencePoint: referencePoint,
                velocity: velocity,
                arrangements: arrangements,
                viewport: viewport(of: collectionView),
                spring: settleSpring,
                columns: columns,
                glides: glides
            )
            // The release frame draws the spring at its own display time
            // from `origin` (see `releaseOrigin`).
            let start = origin
            var time: CFTimeInterval = 0
            if let origin, let presented = presentationTime(ofDrawAt: CACurrentMediaTime()) {
                time = max(presented - origin, 0)
            }
            phase = .settling(settle, startTime: start)
            // The bars and the header leave where the pinch held them for the
            // rest offset, two display frames after the release: the release
            // frame and the one after it are the settle's costliest (it
            // builds and retires cells ahead), and the first frame that
            // moves the bars can cost UIKit as much as a scroll leaving the
            // top (5 to 16 ms). They spring over the part of the way that
            // shows only (see `ExploreGalleryBarsMotion.hidden`), so the
            // search field opens or closes over several frames, a few points
            // at a time. A one-finger flick glides the bars on with the grid
            // at once, as a scroll's deceleration does: from where the
            // finger left them, at its speed, slowing as fast as the glide,
            // without passing the rest offset. When the finger left a gap
            // between the bars and the grid (see `pinchBarsOffset`), the
            // bars are not with the grid, and they close it as after a pinch.
            let releasePresented = presentationTime(ofDrawAt: CACurrentMediaTime())
            let barsViewport = viewport(of: collectionView)
            let hidden = ExploreGalleryBarsMotion.hiddenOffset(
                viewport: barsViewport, headerHeight: arrangements.metrics.headerHeight
            )
            let followsGrid = barsFollow.map { abs(drawnBars.offsetY - $0.scroll) < 0.5 } ?? false
            if followsGrid, settle.glides {
                // Past an end of the scroll range the bars show the same
                // whatever the offset: a flick outward there does not carry
                // them further out only to bring them back.
                let range = barsViewport.offsetRange(contentHeight: settle.contentHeight)
                var speed = -velocity.point.dy
                if (drawnBars.offsetY < range.lowerBound && speed < 0)
                    || (drawnBars.offsetY > range.upperBound && speed > 0)
                {
                    speed = 0
                }
                bars = (ExploreGalleryBarsMotion(
                    from: drawnBars.offsetY, velocity: speed,
                    to: settle.restOffset.y, spring: settle.verticalSpring
                ), releasePresented)
            } else {
                let from = barsFollow == nil ? bars.motion.from : drawnBars.offsetY
                bars = (
                    ExploreGalleryBarsMotion(from: from, to: settle.restOffset.y, hidden: hidden),
                    releasePresented.map { $0 + (frameClock?.duration ?? 1.0 / 120) }
                )
            }
            barsFollow = nil
            #if DEBUG
                probeSettleTime = nil
            #endif
            if settle.isSettled(at: time), barsAreSettled(at: 0) {
                handOff(settle, arrangements: arrangements)
                if handingOff != nil {
                    startDisplayLink()
                }
                return
            }
            if start != nil {
                #if DEBUG
                    probeSettleTime = time
                    probePresented = start.map { $0 + time }
                #endif
                // The release frame changes no cell: the frames around it
                // only move them. Nor does it move the bars (unless they
                // follow a glide).
                draw(
                    settle.state(at: time),
                    arrangements: arrangements,
                    warming: [settle.columns],
                    barsOffset: bars.motion.from,
                    changes: .hold
                )
            }
            startDisplayLink()
        }

        /// One display link for a whole zoom, from the first touch to rest:
        /// it keeps the frame clock and draws the settle.
        private func startDisplayLink() {
            guard displayLink == nil else { return }
            let target = ExploreGalleryDisplayLinkTarget { [weak self] link in
                guard let self else {
                    link.invalidate()
                    return
                }
                self.frameDurations.append(max(link.targetTimestamp - link.timestamp, 1.0 / 240))
                if self.frameDurations.count > 5 {
                    self.frameDurations.removeFirst()
                }
                let durations = self.frameDurations.sorted()
                self.frameClock = (link.timestamp, durations[durations.count / 2])
                if case .settling = self.phase {
                    #if DEBUG
                        if let probe = ExploreGalleryZoomProbe.shared {
                            probe.time("settle") { self.settleTick(link) }
                            return
                        }
                    #endif
                    self.settleTick(link)
                } else if case .pinching(let tracker) = self.phase, tracker.scroll != nil {
                    #if DEBUG
                        if let probe = ExploreGalleryZoomProbe.shared {
                            probe.time("pinch") { self.scrollTick() }
                            return
                        }
                    #endif
                    self.scrollTick()
                }
            }
            let link = CADisplayLink(
                target: target,
                selector: #selector(ExploreGalleryDisplayLinkTarget.tick(_:))
            )
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        /// When a picture drawn at `time` reaches the screen: the end of the
        /// display frame it is drawn in.
        private func presentationTime(ofDrawAt time: CFTimeInterval) -> CFTimeInterval? {
            guard let clock = frameClock else { return nil }
            let frames = max(floor((time - clock.timestamp) / clock.duration) + 1, 1)
            return clock.timestamp + frames * clock.duration
        }

        private func settleTick(_ link: CADisplayLink) {
            guard case .settling(let current, let startTime) = phase,
                  let arrangements = layout?.arrangements
            else {
                stopDisplayLink()
                return
            }
            if let settle = handingOff {
                finishSettle(settle)
                return
            }
            var settle = current
            // The spring's time is the time from when its start reached the
            // screen to when this frame does; without a pinch picture to
            // start from (an accessibility step) the start is the frame on
            // screen now. Both from the clock, not the link's target: a
            // link that fires late (the Simulator) shows its frame later.
            let frameInterval = frameClock?.duration ?? max(link.targetTimestamp - link.timestamp, 1.0 / 240)
            let presented = presentationTime(ofDrawAt: CACurrentMediaTime()) ?? link.targetTimestamp
            let origin = startTime ?? presented - frameInterval
            var time = max(presented - origin, 0)
            phase = .settling(settle, startTime: origin)
            // The bars' spring starts a frame after the release's (see
            // `startSettle`); without a release frame, a frame after the
            // first tick.
            let barsOrigin = bars.origin ?? presented + frameInterval
            bars.origin = barsOrigin
            var barsTime = max(presented - barsOrigin, 0)
            // The insets can change under a settle (a search field that a
            // grabbed settle had started to collapse finishes). The settle
            // then continues from where it is toward the rest offset the new
            // insets allow, and so do the bars.
            // One reading of the viewport per frame: it converts the search
            // field's frame and asks for the adjusted insets, which UIKit
            // works out again after each change of the bars.
            let frameViewport = collectionView.map { viewport(of: $0) }
            if let frameViewport, let retargeted = settle.retargeted(to: frameViewport, at: time) {
                settle = retargeted
                phase = .settling(retargeted, startTime: origin + time)
                time = 0
                bars = (bars.motion.retargeted(to: retargeted.restOffset.y, at: barsTime), presented)
                barsTime = 0
            }
            #if DEBUG
                probeSettleTime = time
                probePresented = presented
            #endif
            if settle.isSettled(at: time), barsAreSettled(at: barsTime) {
                handOff(settle, arrangements: arrangements)
            } else if settle.glideHasStopped(at: time), let frameViewport {
                // A glide that has slowed to a crawl stops where it is, or
                // springs on to where the search field is open or closed.
                let stopped = settle.stopped(at: time, viewport: frameViewport)
                if stopped.restOffset != settle.restOffset {
                    bars = (bars.motion.retargeted(to: stopped.restOffset.y, at: barsTime), presented)
                    barsTime = 0
                }
                if stopped.isSettled(at: 0), barsAreSettled(at: barsTime) {
                    handOff(stopped, arrangements: arrangements)
                } else {
                    phase = .settling(stopped, startTime: origin + time)
                    draw(
                        stopped.state(at: 0), arrangements: arrangements, warming: [stopped.columns],
                        restPoses: [stopped.columns: stopped.restState.pose],
                        barsOffset: bars.motion.offset(at: barsTime), changes: .settle, viewport: frameViewport
                    )
                }
            } else {
                // The arrangement it settles in stays built ahead (its cells
                // from the pinch kept) until it fades in. The others' cells
                // stay until they retire, a few per frame; the rest builds
                // the ones either side of it for the next pinch.
                draw(
                    settle.state(at: time),
                    arrangements: arrangements,
                    warming: [settle.columns],
                    restPoses: [settle.columns: settle.restState.pose],
                    barsOffset: bars.motion.offset(at: barsTime),
                    changes: .settle,
                    viewport: frameViewport
                )
            }
        }

        /// True once the bars' motion has brought the offset to the settle's
        /// rest offset (see `ExploreGalleryBarsMotion`).
        private func barsAreSettled(at time: CFTimeInterval) -> Bool {
            bars.motion.isSettled(at: time, displayScale: collectionView?.traitCollection.displayScale ?? 3)
        }

        /// The content offset of a pinch frame. While two fingers pinch it
        /// holds, so the bars and the header stay still. While one finger
        /// scrolls the grid it moves as a scroll moves it: by as much as the
        /// scroll offset the finger sets, never more than the finger's own
        /// travel, from where it was when the finger took over
        /// (`barsFollow`). A finger can take the grid far from where the
        /// bars are (a settle after a zoom in at the top of the list rests
        /// 1,000 pt or more below them); the gap stays as it was until the
        /// finger lifts, and the settle after it closes it (`startSettle`).
        /// Closing it under the finger moved the bars 70 to 140 pt per frame
        /// while the finger moved 2 to 12, and closed the search field in
        /// one frame. Pulled toward the top, the bars stop at the top of
        /// their range (the search field open) until the grid's own offset
        /// gets there: they pass it only by the grid's rubber band, as a
        /// scroll does.
        private func pinchBarsOffset(_ tracker: ExploreGalleryPinchTracker) -> CGFloat {
            guard let offset = tracker.scrollOffset, let scroll = tracker.scroll else {
                if barsFollow != nil {
                    // A second finger landed: the bars hold where they are.
                    barsFollow = nil
                    bars = (.held(at: drawnBars.offsetY), nil)
                }
                return bars.motion.from
            }
            let finger = SIMD2(scroll.origin, Double(scroll.fingerStart))
            guard let follow = barsFollow, follow.finger == finger else {
                // The finger took over (or another finger took over from
                // it): the bars start from where they are.
                barsFollow = (drawnBars.offsetY, offset, finger)
                return drawnBars.offsetY
            }
            let top = collectionView.map { -viewport(of: $0).topInset } ?? follow.bars
            let barsY = ExploreGalleryBarsMotion.followingScroll(
                bars: follow.bars, scrollFrom: follow.scroll, scrollTo: offset, top: top
            )
            barsFollow = (barsY, offset, finger)
            return barsY
        }

        /// A display frame under one finger that no touch drew: the settle
        /// under the finger moves on without a touch.
        private func scrollTick() {
            guard case .pinching(var tracker) = phase, tracker.scroll != nil,
                  let arrangements = layout?.arrangements,
                  let presented = presentationTime(ofDrawAt: CACurrentMediaTime()),
                  presented != lastPinchDraw
            else { return }
            tracker.advance(clock: presented, arrangements: arrangements)
            phase = .pinching(tracker)
            draw(
                tracker.state, arrangements: arrangements, warming: tracker.warming,
                restPoses: restPoses(of: tracker, arrangements: arrangements),
                barsOffset: pinchBarsOffset(tracker)
            )
            lastPinchDraw = presented
            #if DEBUG
                probePresented = presented
            #endif
        }

        /// The scroll geometry a settle rests in. With a search field that
        /// collapses as the grid scrolls, the top of the scroll range is
        /// where the field is open, whatever it shows now (see
        /// `searchFieldSpan`). Its ends are on the pixel grid, where UIKit
        /// rests the offset with the field open or collapsed: the field's
        /// frame, converted while the offset sits between two pixels, can
        /// come out a hair off it (77.99999 for 78), and the settle and
        /// the bars then rested a pixel short of the open field.
        private func viewport(of collectionView: UICollectionView) -> ExploreGalleryViewport {
            let insets = collectionView.adjustedContentInset
            let scale = max(collectionView.traitCollection.displayScale, 1)
            func onPixel(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
            var top = insets.top
            var collapsed: CGFloat?
            if let span = searchFieldSpan(), span.collapsed <= insets.top + 0.5, insets.top <= span.open + 0.5 {
                top = onPixel(span.open)
                collapsed = onPixel(span.collapsed)
            }
            return ExploreGalleryViewport(
                size: collectionView.bounds.size,
                topInset: top,
                leftInset: insets.left,
                bottomInset: insets.bottom,
                collapsedTopInset: collapsed
            )
        }

        /// Ends a settle at its rest pose. Every zoom frame sets the offset
        /// of its picture, so the last spring frame left the offset within
        /// a quarter pixel of the rest offset and the grid goes to the rest
        /// layout at once. Only when the offset is further off (UIKit moved
        /// it as the bars changed in that frame) does a frame draw the rest
        /// pose first, and the next one hands over (`finishSettle`).
        private func handOff(_ settle: ExploreGallerySettle, arrangements: ExploreGalleryArrangements) {
            guard let collectionView else { return }
            let pixel = 1 / max(collectionView.traitCollection.displayScale, 1)
            guard abs(collectionView.contentOffset.y - settle.restOffset.y) >= pixel / 2 else {
                finishSettle(settle)
                return
            }
            handingOff = settle
            draw(
                settle.restState, arrangements: arrangements, warming: [settle.columns],
                barsOffset: settle.restOffset.y, changes: .settle
            )
        }

        /// How long after the first rest frame the gallery tells assistive
        /// technologies about the new column count: a few display frames.
        private static var accessibilityDelay: TimeInterval { 0.05 }

        /// Hands the final pose to the scroll view: the rest arrangement at the
        /// rest offset, which is the same picture as the last spring frame,
        /// at the offset that frame set to within a quarter pixel.
        private func finishSettle(_ settle: ExploreGallerySettle) {
            guard let collectionView, let layout else { return }
            stopDisplayLink()
            handingOff = nil
            let previousColumns = layout.restColumns
            collectionView.holdsContentOffset = false
            if let arrangements = layout.arrangements {
                clipZoom(to: nil, arrangements: arrangements)
            }
            UIView.performWithoutAnimation {
                // The offset first: the zoom is locked to the viewport, so
                // this moves nothing, and the rest layout then keeps the
                // cells built ahead where the grid rests.
                collectionView.contentOffset = settle.restOffset
                layout.setZoomFrame(nil, restColumns: settle.columns)
                collectionView.layoutIfNeeded()
            }
            drawnState = nil
            drawnWarming = []
            prefetchedItems = []
            phase = .rest
            collectionView.panGestureRecognizer.isEnabled = true
            longPress?.isEnabled = true
            #if DEBUG
                probeEvents.append("settled")
            #endif
            if let arrangements = layout.arrangements {
                parent.model.galleryColumnChoices[densityClass(for: arrangements)] = settle.columns
            }
            // Accessibility follows once the rest frame is on screen, so an
            // assistive client that reads the tree on a change does it
            // after the frame, not in it.
            let columns = settle.columns
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.accessibilityDelay) { [weak self] in
                guard let self, case .rest = self.phase else { return }
                self.updateAccessibility()
                if columns != previousColumns {
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: String(localized: "\(columns) columns")
                    )
                }
            }
            applyPendingUpdatesIfResting()
            scheduleNeighbourPrefetch()
            reportRest()
        }

        // MARK: Scrolling

        private var isAtTop: Bool {
            guard let collectionView else { return true }
            return collectionView.contentOffset.y + collectionView.adjustedContentInset.top <= 1
        }

        /// Tells the model where the grid rests: at the top a feed update
        /// that waits can change the cards.
        private func reportRest() {
            parent.model.resultsDidMove(toTop: isAtTop)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            // The covers wait for the scroll to end; the cells built ahead
            // follow it (see `followScrollWithWarmCells`).
            neighbourPrefetch?.cancel()
            neighbourPrefetch = nil
            ExploreGalleryCardViewPool.shared.stopFilling()
            parent.model.resultsDidMove(toTop: false)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            // Timed on its own: a zoom frame's offset change runs it from
            // inside UIKit's scroll observers (`zoomOffset`), whose time is
            // otherwise UIKit's.
            probeTime("didScroll") { followScrollWithWarmCells() }
            // VoiceOver and the keyboard scroll without a drag.
            if parent.model.isAtTopOfResults, !isAtTop {
                parent.model.resultsDidMove(toTop: false)
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                scheduleNeighbourPrefetch()
                reportRest()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            scheduleNeighbourPrefetch()
            reportRest()
        }

        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            scheduleNeighbourPrefetch()
            reportRest()
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        /// Ends any zoom at once in the arrangement it would settle in. Used
        /// before a resize or a Dynamic Type change.
        private func cancelZoom() {
            guard isZooming, let collectionView, let arrangements = layout?.arrangements else { return }
            if pinch?.state == .began || pinch?.state == .changed {
                pinch?.isEnabled = false
                pinch?.isEnabled = true
            }
            let settle: ExploreGallerySettle
            switch phase {
            case .settling(let current, _):
                settle = handingOff ?? current
            case .pinching(let tracker):
                settle = ExploreGallerySettle(
                    releasing: tracker.state,
                    referencePoint: tracker.referencePoint,
                    velocity: .zero,
                    arrangements: arrangements,
                    viewport: viewport(of: collectionView),
                    spring: .standard
                )
            case .rest:
                return
            }
            finishSettle(settle)
        }

        // MARK: Accessibility

        private func stepZoom(towardFewerColumns: Bool) -> Bool {
            guard !isZooming, let collectionView, let layout,
                  let arrangements = layout.arrangements, !circles.isEmpty
            else { return false }
            let target = layout.restColumns + (towardFewerColumns ? -1 : 1)
            guard arrangements.columnRange.contains(target) else { return false }
            let insets = collectionView.adjustedContentInset
            let reference = CGPoint(
                x: collectionView.bounds.width / 2,
                y: insets.top + (collectionView.bounds.height - insets.top - insets.bottom) / 2
            )
            let state = takeOverZoom(touches: [reference], arrangements: arrangements)
            startSettle(
                from: state,
                referencePoint: reference,
                velocity: .zero,
                arrangements: arrangements,
                columns: target
            )
            return true
        }

        private func updateAccessibility() {
            guard let layout else { return }
            collectionView?.accessibilityValue = String(localized: "\(layout.restColumns) columns")
        }

        // MARK: Resizing

        func collectionViewWillResize(_ collectionView: ExploreTouchCancellingCollectionView) {
            cancelZoom()
            searchFieldHeight = 0
            resizeAnchor = visibleAnchor()
            // UIKit does not always ask the layout about a rotation's bounds
            // change before the bounds already hold the new size, so the
            // arrangements are rebuilt here for the new width.
            layout?.invalidateMetrics()
        }

        func collectionViewDidResize(_ collectionView: ExploreTouchCancellingCollectionView) {
            restore(anchor: resizeAnchor)
            resizeAnchor = nil
            updateAccessibility()
            scheduleNeighbourPrefetch()
        }

        /// Keeps the item at the middle of the screen in place across a change
        /// of the rest arrangements.
        private func preservingVisibleItem(_ change: () -> Void) {
            cancelZoom()
            let anchor = visibleAnchor()
            change()
            layout?.prepareMetricsIfNeeded()
            restore(anchor: anchor)
            updateAccessibility()
        }

        private func visibleAnchor() -> (item: Int, viewportY: CGFloat)? {
            guard let collectionView, let layout, let arrangements = layout.arrangements else {
                return nil
            }
            let arrangement = arrangements[layout.restColumns]
            let origin = collectionView.bounds.origin
            let middle = CGPoint(x: collectionView.bounds.midX, y: collectionView.bounds.midY)
            guard origin.y > -collectionView.adjustedContentInset.top + 1,
                  let item = arrangement.nearestItem(to: middle)
            else { return nil }
            return (item, arrangement.frame(ofItem: item).minY - origin.y)
        }

        private func restore(anchor: (item: Int, viewportY: CGFloat)?) {
            guard let anchor, let collectionView, let layout, let arrangements = layout.arrangements
            else { return }
            let arrangement = arrangements[layout.restColumns]
            guard anchor.item < arrangement.itemCount else { return }
            let insets = collectionView.adjustedContentInset
            let viewport = ExploreGalleryViewport(
                size: collectionView.bounds.size,
                topInset: insets.top,
                leftInset: insets.left,
                bottomInset: insets.bottom
            )
            let offset = viewport.restOffset(
                y: arrangement.frame(ofItem: anchor.item).minY - anchor.viewportY,
                contentHeight: arrangement.contentHeight,
                displayScale: arrangements.metrics.displayScale
            )
            if collectionView.contentOffset != offset {
                collectionView.contentOffset = offset
            }
        }
    }
}

/// A pinch picture that moved: when it reaches the screen and when the
/// touches it follows were made.
private struct PinchPicture {
    let presentation: CFTimeInterval
    let touchTime: CFTimeInterval
}

/// One card of one arrangement.
private struct ExploreGalleryLayoutItem: Hashable {
    let columns: Int
    let item: Int
}

/// Calls `onChange` after every change to the model's bookmarks.
@MainActor
private final class ExploreGalleryBookmarkObserver {
    private let model: ExploreModel
    private let onChange: @MainActor () -> Void

    init(model: ExploreModel, onChange: @escaping @MainActor () -> Void) {
        self.model = model
        self.onChange = onChange
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = model.bookmarksByCatalogCircleID
        } onChange: { [weak self] in
            // `onChange` runs before the new value is stored.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onChange()
                self.observe()
            }
        }
    }
}

/// Pays, while the gallery rests, a cost UIKit otherwise puts on the next
/// cell a zoom builds: after new code loads into the app (ImageIO loads its
/// camera RAW and EXR decoders the first time the covers need them, several
/// seconds after launch), the first view that enters the window has UIKit
/// cast its trait tokens again, and the Swift runtime scans the app's
/// protocol conformances for each cast it has not cached since. In the first
/// pinch at the end of the catalog that scan landed in the frame that built
/// the first two cells of the arrangement fading in: 2.6 to 6.5 ms instead
/// of 0.4 to 0.9.
@MainActor
enum ExploreGalleryTraitWarmer {
    /// Set when new code loaded since the last warm-up.
    private static var isCold = true
    private static var isObserving = false
    static let didLoadCode = Notification.Name("ExploreGalleryTraitWarmer.didLoadCode")

    /// Starts watching for code that loads into the app.
    static func observeLoadedCode() {
        guard !isObserving else { return }
        isObserving = true
        _dyld_register_func_for_add_image(exploreGalleryImageDidLoad)
    }

    fileprivate static func codeDidLoad() {
        isCold = true
        NotificationCenter.default.post(name: didLoadCode, object: nil)
    }

    /// Moves a hidden view into `view`'s window and out again, which pays
    /// the scan if it is due. Does nothing otherwise, or off screen.
    static func warmIfNeeded(in view: UIView) {
        guard isCold, view.window != nil else { return }
        isCold = false
        let probe = UIView(frame: .zero)
        probe.isHidden = true
        view.addSubview(probe)
        probe.removeFromSuperview()
    }
}

/// `ExploreGalleryTraitWarmer`'s flag for the dyld callback, which runs on
/// any thread.
private enum ExploreGalleryTraitWarmerFlag {
    static let scheduled = Atomic<Bool>(false)
}

/// Called for every image already loaded, then for each new one, on the
/// thread that loads it and under dyld's lock: it only marks the warm-up
/// due, once per burst of loads.
private func exploreGalleryImageDidLoad(_: UnsafePointer<mach_header>?, _: Int) {
    guard !ExploreGalleryTraitWarmerFlag.scheduled.exchange(true, ordering: .relaxed) else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        ExploreGalleryTraitWarmerFlag.scheduled.store(false, ordering: .relaxed)
        MainActor.assumeIsolated { ExploreGalleryTraitWarmer.codeDidLoad() }
    }
}

/// A display link retains its target; this one holds only a closure, so the
/// coordinator is not kept alive by a running settle.
@MainActor
final class ExploreGalleryDisplayLinkTarget: NSObject {
    private let onTick: (CADisplayLink) -> Void

    init(onTick: @escaping (CADisplayLink) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link)
    }
}

@MainActor
protocol ExploreTouchCancellingCollectionViewResizeDelegate: AnyObject {
    func collectionViewWillResize(_ collectionView: ExploreTouchCancellingCollectionView)
    func collectionViewDidResize(_ collectionView: ExploreTouchCancellingCollectionView)
}

/// UIKit normally protects controls such as the search field and header buttons
/// from having their touches cancelled by an enclosing scroll view. On this
/// screen that leaves only the narrow gaps between controls available for
/// vertical scrolling. Let the collection view take over once a tap becomes a
/// drag; ordinary taps still reach the original control.
///
/// It also tells its delegate around the layout pass that follows a width
/// change, so the item in the middle of the screen stays there.
final class ExploreTouchCancellingCollectionView: UICollectionView {
    weak var resizeDelegate: ExploreTouchCancellingCollectionViewResizeDelegate?
    private var lastLaidOutWidth: CGFloat = 0

    override func layoutSubviews() {
        #if DEBUG
            if let probe = ExploreGalleryZoomProbe.shared {
                probe.time("layout") { layOutSubviews() }
                return
            }
        #endif
        layOutSubviews()
    }

    private func layOutSubviews() {
        let width = bounds.width
        guard lastLaidOutWidth > 0, width != lastLaidOutWidth, width > 0 else {
            if width > 0 {
                lastLaidOutWidth = width
            }
            super.layoutSubviews()
            return
        }
        lastLaidOutWidth = width
        resizeDelegate?.collectionViewWillResize(self)
        super.layoutSubviews()
        resizeDelegate?.collectionViewDidResize(self)
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }

    #if DEBUG
        /// The probe counts the accessibility clients that read the
        /// gallery's value: XCUITest reads every element's when it takes a
        /// snapshot of the app, on the app's main thread.
        override var accessibilityValue: String? {
            get {
                ExploreGalleryZoomProbe.shared?.count(.accessibilityRead)
                return super.accessibilityValue
            }
            set { super.accessibilityValue = newValue }
        }
    #endif

    /// True during a zoom: only `setZoomContentOffset(_:)` moves the
    /// content offset. When the bars change the top inset (the search field
    /// collapsing or opening with the offset), UIKit moves the offset by
    /// as much, to keep the content where it was against the bars. A zoom
    /// draws its picture locked to the viewport and sets the offset that
    /// picture shows, so that move would only feed back into the bars: the
    /// search field would collapse further, UIKit would move the offset
    /// again, and so on.
    var holdsContentOffset = false

    /// True while `setZoomContentOffset(_:)` sets the offset, until the
    /// bounds take it (on the pixel grid). UIKit moves the offset again from
    /// inside that call, as the bars respond to the new offset at once; the
    /// hold keeps that move out.
    private var admitsMove = false

    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set {
            guard !holdsContentOffset || admitsMove || newValue == super.contentOffset else {
                #if DEBUG
                    ExploreGalleryZoomProbe.shared?.count(.offsetHeld)
                #endif
                return
            }
            super.contentOffset = newValue
        }
    }

    override var bounds: CGRect {
        get { super.bounds }
        set {
            var bounds = newValue
            if holdsContentOffset, bounds.origin != super.bounds.origin {
                if admitsMove {
                    admitsMove = false
                } else {
                    #if DEBUG
                        ExploreGalleryZoomProbe.shared?.count(.offsetHeld)
                    #endif
                    bounds.origin = super.bounds.origin
                }
            }
            super.bounds = bounds
        }
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        guard !holdsContentOffset else { return }
        super.setContentOffset(contentOffset, animated: animated)
    }

    /// Sets the content offset during a zoom.
    func setZoomContentOffset(_ offset: CGPoint) {
        admitsMove = true
        contentOffset = offset
        admitsMove = false
    }
}

@MainActor
private final class ExploreGalleryHeaderReusableView: UICollectionReusableView {
    private var hostedContentView: (UIView & UIContentView)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Opaque, in the gallery's own background: the grid passes under
        // the header during a zoom near the top of the list.
        backgroundColor = .systemBackground
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure<Content: View>(with content: Content) {
        let configuration = UIHostingConfiguration {
            content
        }
        .margins(.all, 0)

        if let hostedContentView {
            hostedContentView.configuration = configuration
            return
        }

        let contentView = configuration.makeContentView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        hostedContentView = contentView
        isAccessibilityElement = false
    }
}

#if DEBUG
extension ExploreGalleryCollection.Coordinator: ExploreGalleryZoomProbeSource {
    func probeSnapshot() -> ExploreGalleryZoomProbeSnapshot {
        let layout = collectionView?.collectionViewLayout as? ExploreGalleryLayout
        var snapshot = ExploreGalleryZoomProbeSnapshot(
            phase: "rest",
            restColumns: layout?.restColumns ?? 0,
            arrangements: layout?.arrangements,
            zoomFrame: layout?.zoomFrame,
            state: drawnState,
            tracker: nil,
            fingerContent: probeFingerContent,
            events: probeEvents,
            workMilliseconds: probeWorkMilliseconds,
            releaseVelocity: probeReleaseVelocity
        )
        snapshot.presented = probePresented
        snapshot.touchTime = probeTouchTime
        snapshot.releaseClock = probeReleaseClock
        snapshot.rebases = probeRebases
        snapshot.startTouches = probeStartTouches
        snapshot.clipTop = zoomClipTop
        probeStartTouches = nil
        probeEvents = []
        probePresented = nil
        probeTouchTime = nil
        probeReleaseClock = nil
        probeRebases = []
        if let collectionView {
            snapshot.viewport = viewport(of: collectionView)
        }
        switch phase {
        case .rest:
            break
        case .pinching(let tracker):
            snapshot.phase = "pinch"
            snapshot.tracker = tracker
            snapshot.warming = tracker.warming
        case .settling(let settle, _):
            snapshot.phase = "settle"
            snapshot.warming = drawnWarming
            snapshot.settleColumns = settle.columns
            snapshot.settle = settle
            snapshot.settleTime = probeSettleTime
        }
        return snapshot
    }
}
#endif
