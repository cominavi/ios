import Observation
import SwiftUI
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
    let headerLayoutVersion: Int
    let header: Header

    init(
        circles: [ExploreCircle],
        model: ExploreModel,
        favoriteColorLabels: [BookmarkColor: String],
        onSelect: @escaping (Int) -> Void,
        onLongPress: @escaping (Int) -> Void,
        headerLayoutVersion: Int,
        @ViewBuilder header: () -> Header
    ) {
        self.circles = circles
        self.model = model
        self.favoriteColorLabels = favoriteColorLabels
        self.onSelect = onSelect
        self.onLongPress = onLongPress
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
        ExploreTouchCancellingCollectionViewResizeDelegate
    {
        static var headerIdentifier: String { "ExploreGalleryHeader" }

        fileprivate enum Phase {
            case rest
            case pinching(ExploreGalleryPinchTracker)
            case settling(ExploreGallerySettle, startTime: CFTimeInterval)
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
        private var cachedFonts: (category: UIContentSizeCategory, scale: CGFloat, fonts: ExploreGalleryCardFonts)?
        private var measuredHeader: (width: CGFloat, version: Int, height: CGFloat)?
        private var artworkPixelSizes: [ExploreArtworkPixelSize] = []
        private var artworkPixelSizesMetrics: ExploreGalleryGridMetrics?

        fileprivate var phase: Phase = .rest
        private var bookmarkObserver: ExploreGalleryBookmarkObserver?
        private var displayLink: CADisplayLink?
        /// The state drawn by the last zoom frame.
        fileprivate var drawnState: ExploreGalleryZoomState?
        private var resizeAnchor: (item: Int, viewportY: CGFloat)?

        #if DEBUG
            var probeWorkMilliseconds: Double = 0
            var probeEvents: [String] = []
            var probeFingerContent: [CGPoint] = []
            var probeReleaseVelocity: ExploreGalleryVelocity?
            var probeSettleTime: Double?
        #endif

        init(parent: ExploreGalleryCollection) {
            self.parent = parent
            circles = parent.circles
            favoriteColorLabels = parent.favoriteColorLabels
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

        // MARK: Setup and updates

        func install(
            on collectionView: ExploreTouchCancellingCollectionView,
            pinch: ExploreGalleryPinchGestureRecognizer,
            longPress: UILongPressGestureRecognizer,
            horizontalSizeClass: UserInterfaceSizeClass?
        ) {
            self.collectionView = collectionView
            self.pinch = pinch
            // A finger that lands or lifts re-anchors in that same event.
            pinch.onTouchesChanged = { [weak self, weak pinch] in
                guard let self, let pinch else { return }
                self.updatePinch(pinch)
            }
            self.longPress = longPress
            collectionView.resizeDelegate = self
            applySizeClass(horizontalSizeClass)
            collectionView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
                [weak self] (_: ExploreTouchCancellingCollectionView, _: UITraitCollection) in
                self?.contentSizeCategoryDidChange()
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
                measuredHeader = nil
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
            guard inset != horizontalInset || ratio != artworkAspectRatio else { return }
            horizontalInset = inset
            artworkAspectRatio = ratio
            measuredHeader = nil
            needsMetricsUpdate = true
            needsVisibleReconfigure = true
        }

        /// Data, header and label changes wait for the zoom to end, so a zoom
        /// never reloads or reconfigures a cell.
        private func applyPendingUpdatesIfResting() {
            guard !isZooming, let collectionView, let layout else { return }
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
                return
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
            let columns = arrangements.clamped(parent.model.galleryColumnChoices[widthClass] ?? widthClass)
            collectionView?.accessibilityValue = String(localized: "\(columns) columns")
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
            if let cachedFonts, cachedFonts.category == category, cachedFonts.scale == scale {
                return cachedFonts.fonts
            }
            let fonts = ExploreGalleryCardFonts(traits: traits)
            cachedFonts = (category, scale, fonts)
            return fonts
        }

        private func headerHeight(width: CGFloat) -> CGFloat {
            if let measuredHeader, abs(measuredHeader.width - width) < 0.5,
               measuredHeader.version == parent.headerLayoutVersion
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
            measuredHeader = (width, parent.headerLayoutVersion, height)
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
            guard let layout, let arrangements = layout.arrangements,
                  circles.indices.contains(indexPath.item)
            else { return cell }
            let columns = ExploreGalleryLayout.columns(forSection: indexPath.section)
            let arrangement = arrangements[columns]
            let circle = circles[indexPath.item]
            let sizes = pixelSizes(for: arrangements)
            let model = parent.model
            let bookmark = model.bookmark(for: circle)
            cell.configure(with: ExploreGalleryCardContent(
                circle: circle,
                model: model,
                detail: arrangement.detail,
                artworkHeight: arrangement.artworkHeight,
                artworkPixelSize: sizes[arrangements.clamped(columns) - 1],
                fallbackPixelSizes: sizes,
                artworkAspectRatio: artworkAspectRatio,
                bookmark: bookmark,
                favoriteColorLabel: bookmark.flatMap { favoriteColorLabels[$0.color] },
                fonts: fonts(for: collectionView.traitCollection)
            ))
            let onSelect = parent.onSelect
            let onLongPress = parent.onLongPress
            cell.onOpen = { onSelect(circle.id) }
            cell.onViewArtwork = { onLongPress(circle.id) }
            return cell
        }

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

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            guard !isZooming, circles.indices.contains(indexPath.item) else { return }
            parent.onSelect(circles[indexPath.item].id)
        }

        // MARK: Gestures

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UIPinchGestureRecognizer {
                return !circles.isEmpty && layout?.arrangements != nil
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
            (gestureRecognizer is UIPinchGestureRecognizer
                && otherGestureRecognizer === collectionView?.panGestureRecognizer)
                || (otherGestureRecognizer is UIPinchGestureRecognizer
                    && gestureRecognizer === collectionView?.panGestureRecognizer)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let gesture = gesture as? ExploreGalleryPinchGestureRecognizer,
                  let collectionView, let arrangements = layout?.arrangements
            else { return }
            let now = CACurrentMediaTime()
            switch gesture.state {
            case .began:
                let touches = viewportTouches(of: gesture, in: collectionView)
                guard !touches.isEmpty else { return }
                pinchTouchIDs = gesture.trackedTouches.map(ObjectIdentifier.init)
                let state = takeOverZoom(touches: touches, arrangements: arrangements)
                let tracker = ExploreGalleryPinchTracker(
                    state: state,
                    touches: touches,
                    time: now,
                    arrangements: arrangements
                )
                phase = .pinching(tracker)
                #if DEBUG
                    probeEvents.append("began")
                    probeFingerContent = touches.map { state.pose.restPoint($0) }
                #endif
                draw(state, arrangements: arrangements)

            case .changed:
                updatePinch(gesture)

            case .ended, .cancelled, .failed:
                guard case .pinching(let tracker) = phase else { return }
                let velocity = tracker.releaseVelocity(at: now)
                #if DEBUG
                    probeEvents.append("release")
                    probeReleaseVelocity = velocity
                #endif
                startSettle(
                    from: tracker.state,
                    referencePoint: tracker.referencePoint,
                    velocity: velocity,
                    time: now,
                    arrangements: arrangements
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
            let previousCount = tracker.touches.count
            let state = tracker.update(
                touches: touches,
                time: CACurrentMediaTime(),
                arrangements: arrangements,
                replacingTouches: replaced
            )
            phase = .pinching(tracker)
            #if DEBUG
                if touches.count != previousCount || replaced {
                    probeEvents.append("rebase")
                    probeFingerContent = tracker.touches.map { state.pose.restPoint($0) }
                }
            #endif
            draw(state, arrangements: arrangements)
        }

        private func viewportTouches(
            of gesture: ExploreGalleryPinchGestureRecognizer,
            in collectionView: UICollectionView
        ) -> [CGPoint] {
            gesture.locations(in: collectionView).map { viewportPoint($0, in: collectionView) }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, !isZooming,
                  let collectionView,
                  let indexPath = collectionView.indexPathForItem(
                      at: gesture.location(in: collectionView)
                  ),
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
                return ExploreGalleryZoomState(columns: 2, pose: .rest(boundsOrigin: .zero), anchorItem: 0)
            }
            stopDisplayLink()
            collectionView.panGestureRecognizer.isEnabled = false
            longPress?.isEnabled = false
            if case .rest = phase {
                collectionView.setContentOffset(collectionView.contentOffset, animated: false)
                let pose = ExploreGalleryPose.rest(boundsOrigin: collectionView.bounds.origin)
                let reference = ExploreGalleryPinchTracker.reference(of: touches)
                let arrangement = arrangements[layout.restColumns]
                return ExploreGalleryZoomState(
                    columns: layout.restColumns,
                    pose: pose,
                    anchorItem: arrangement.nearestItem(to: pose.restPoint(reference)) ?? 0
                )
            }
            // A pinch that grabs a settle continues from the frame on screen.
            return drawnState
                ?? ExploreGalleryZoomState(
                    columns: layout.restColumns,
                    pose: .rest(boundsOrigin: collectionView.bounds.origin),
                    anchorItem: 0
                )
        }

        /// Draws one zoom frame: the layout places every cell from `state`,
        /// and the content offset follows so the navigation bar and the
        /// scroll indicator move with the grid.
        private func draw(
            _ state: ExploreGalleryZoomState,
            arrangements: ExploreGalleryArrangements,
            settlingTo restOffsetY: CGFloat? = nil
        ) {
            guard let collectionView, let layout else { return }
            let start = CACurrentMediaTime()
            drawnState = state
            let frame = arrangements.frame(for: state, viewportSize: collectionView.bounds.size)
            // The picture is locked to the viewport, so the offset only
            // moves the bars and the scroll indicator. It stays inside the
            // scrollable range: UIKit pulls an offset outside it back during
            // its own layout pass, and a zoom that shrinks the grid at the
            // top would otherwise collapse and reopen the search field.
            let insets = collectionView.adjustedContentInset
            let minimumY = -insets.top
            let maximumY = max(
                minimumY,
                frame.contentHeight - collectionView.bounds.height + insets.bottom
            )
            var offsetY = min(max(frame.scrollOffsetY, minimumY), maximumY)
            // A settle's offset stops at its rest offset instead of swinging
            // past it with the spring: past the top it would start to
            // collapse the search field, which the rest pose then reopens.
            if let restOffsetY {
                offsetY = collectionView.contentOffset.y <= restOffsetY
                    ? min(offsetY, restOffsetY)
                    : max(offsetY, restOffsetY)
            }
            UIView.performWithoutAnimation {
                layout.setZoomFrame(frame)
                let offset = collectionView.contentOffset
                if abs(offset.y - offsetY) >= 1 / max(collectionView.traitCollection.displayScale, 1) / 2 {
                    collectionView.contentOffset = CGPoint(x: offset.x, y: offsetY)
                }
                collectionView.layoutIfNeeded()
            }
            #if DEBUG
                probeWorkMilliseconds = (CACurrentMediaTime() - start) * 1_000
            #endif
        }

        private func startSettle(
            from state: ExploreGalleryZoomState,
            referencePoint: CGPoint,
            velocity: ExploreGalleryVelocity,
            time: CFTimeInterval,
            arrangements: ExploreGalleryArrangements,
            columns: Int? = nil
        ) {
            guard let collectionView else { return }
            let settle = ExploreGallerySettle(
                releasing: state,
                referencePoint: referencePoint,
                velocity: velocity,
                arrangements: arrangements,
                viewport: viewport(of: collectionView),
                spring: UIAccessibility.isReduceMotionEnabled ? .reducedMotion : .standard,
                columns: columns
            )
            phase = .settling(settle, startTime: time)
            #if DEBUG
                probeSettleTime = nil
            #endif
            if settle.isSettled(at: 0) {
                finishSettle(settle)
                return
            }
            let target = ExploreGalleryDisplayLinkTarget { [weak self] link in
                guard let self else {
                    link.invalidate()
                    return
                }
                self.settleTick(link)
            }
            let link = CADisplayLink(
                target: target,
                selector: #selector(ExploreGalleryDisplayLinkTarget.tick(_:))
            )
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func settleTick(_ link: CADisplayLink) {
            guard case .settling(let current, let startTime) = phase,
                  let arrangements = layout?.arrangements
            else {
                stopDisplayLink()
                return
            }
            var settle = current
            var time = link.targetTimestamp - startTime
            // The insets can change under a settle (the search field
            // collapses as the grid moves up). The settle then continues from
            // where it is toward the rest offset the new insets allow.
            if let collectionView,
               let retargeted = settle.retargeted(to: viewport(of: collectionView), at: time)
            {
                settle = retargeted
                phase = .settling(retargeted, startTime: startTime + time)
                time = 0
            }
            #if DEBUG
                probeSettleTime = time
            #endif
            if settle.isSettled(at: time) {
                finishSettle(settle)
            } else {
                draw(settle.state(at: time), arrangements: arrangements, settlingTo: settle.restOffset.y)
            }
        }

        private func viewport(of collectionView: UICollectionView) -> ExploreGalleryViewport {
            let insets = collectionView.adjustedContentInset
            return ExploreGalleryViewport(
                size: collectionView.bounds.size,
                topInset: insets.top,
                leftInset: insets.left,
                bottomInset: insets.bottom
            )
        }

        /// Hands the final pose to the scroll view: the rest arrangement at the
        /// rest offset, which is the same picture as the last spring frame.
        private func finishSettle(_ settle: ExploreGallerySettle) {
            guard let collectionView, let layout else { return }
            stopDisplayLink()
            let previousColumns = layout.restColumns
            UIView.performWithoutAnimation {
                layout.setZoomFrame(nil, restColumns: settle.columns)
                collectionView.contentOffset = settle.restOffset
                collectionView.layoutIfNeeded()
            }
            drawnState = nil
            phase = .rest
            collectionView.panGestureRecognizer.isEnabled = true
            longPress?.isEnabled = true
            #if DEBUG
                probeEvents.append("settled")
            #endif
            if let arrangements = layout.arrangements {
                parent.model.galleryColumnChoices[densityClass(for: arrangements)] = settle.columns
            }
            updateAccessibility()
            if settle.columns != previousColumns {
                UIAccessibility.post(
                    notification: .announcement,
                    argument: String(localized: "\(settle.columns) columns")
                )
            }
            applyPendingUpdatesIfResting()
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
                settle = current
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
                time: CACurrentMediaTime(),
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
}

@MainActor
private final class ExploreGalleryHeaderReusableView: UICollectionReusableView {
    private var hostedContentView: (UIView & UIContentView)?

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
        probeEvents = []
        switch phase {
        case .rest:
            break
        case .pinching(let tracker):
            snapshot.phase = "pinch"
            snapshot.tracker = tracker
        case .settling(let settle, _):
            snapshot.phase = "settle"
            snapshot.settleColumns = settle.columns
            snapshot.settle = settle
            snapshot.settleTime = probeSettleTime
        }
        return snapshot
    }
}
#endif
