import UIKit

/// The fonts of a gallery card for one Dynamic Type size, and the text
/// heights the layout reserves for them.
struct ExploreGalleryCardFonts {
    let penName: UIFont
    let title: UIFont
    let space: UIFont
    let badge: UIFont
    let badgeHeight: CGFloat
    let badgePadding: CGFloat
    /// The Dynamic Type factor `LucideIcon` applies to its glyphs.
    let iconScale: CGFloat
    let text: ExploreGalleryCardTextMetrics

    @MainActor
    init(traits: UITraitCollection) {
        let footnote = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
        let subheadline = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let caption2 = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        penName = footnote
        title = .systemFont(ofSize: subheadline.pointSize, weight: .semibold)
        space = .monospacedDigitSystemFont(ofSize: footnote.pointSize, weight: .semibold)
        badge = .systemFont(ofSize: caption2.pointSize, weight: .semibold)
        let caption2Metrics = UIFontMetrics(forTextStyle: .caption2)
        badgeHeight = caption2Metrics.scaledValue(
            for: FavoriteColorLabelMetrics.baseHeight, compatibleWith: traits
        )
        badgePadding = caption2Metrics.scaledValue(for: 7, compatibleWith: traits)
        iconScale = CGFloat(LucideIcon.scaledDimension(
            1, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits)
        ))
        let scale = max(traits.displayScale, 1)
        func line(_ font: UIFont) -> CGFloat { ceil(font.lineHeight * scale) / scale }
        text = ExploreGalleryCardTextMetrics(
            penNameHeight: line(penName),
            titleHeight: line(title),
            locationHeight: max(line(space), ceil(badgeHeight * scale) / scale),
            artworkToTextSpacing: Spacing.small,
            lineSpacing: Spacing.xxSmall
        )
    }
}

/// What one card shows: a circle in one arrangement.
struct ExploreGalleryCardContent {
    let circle: ExploreCircle
    let model: ExploreModel
    let detail: ExploreGalleryCardDetail
    /// The card's width: the arrangement's item width.
    let width: CGFloat
    let artworkHeight: CGFloat
    let artworkPixelSize: ExploreArtworkPixelSize
    /// Sizes of this circle's cover that other arrangements request. One that
    /// is already decoded stands in until this size lands.
    let fallbackPixelSizes: [ExploreArtworkPixelSize]
    let artworkAspectRatio: CGFloat
    let bookmark: MapBookmark?
    let favoriteColorLabel: String?
    let fonts: ExploreGalleryCardFonts
    /// The gallery's traits: the card's colors are resolved with them, and
    /// its text is drawn at their display scale. A cell that is not in the
    /// window yet does not have them.
    let traits: UITraitCollection
}

/// A layer that never animates a change by itself. The card's layers are
/// not the layers of views, so Core Animation would otherwise fade or move
/// every change over a quarter of a second.
final class ExploreGalleryStillLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? {
        nil
    }
}

/// A gallery cell drawn with plain layers. A zoom only moves and scales
/// cells, so a cell is built once per reuse and never laid out during a pinch.
///
/// A zoom builds cells as it goes, and new cells are most of what a zoom
/// frame costs, so a cell does as little as it can when it is built or
/// reused:
/// - Its card is three views (the cell, its content view and the card) and
///   a few layers. UIKit walks every view of a cell to update its traits
///   each time the cell goes back into the collection view, and lays out
///   and draws every label in the frame that adds it.
/// - Its text is one bitmap (`ExploreGalleryCardTextImage`), drawn once per
///   circle, width and appearance and kept, not three labels laid out and
///   drawn again by every cell that shows them.
/// - Its card comes from `ExploreGalleryCardViewPool`, built while the
///   gallery rests; layers that few cards show are made when a card first
///   shows them; and the accessibility label is put together only when
///   VoiceOver asks for it.
@MainActor
final class ExploreGalleryCardCell: UICollectionViewCell {
    static let reuseIdentifier = "ExploreGalleryCard"
    private static let openHint = String(localized: "Opens circle details")
    private static let viewArtworkName = String(localized: "View artwork")

    let card: ExploreGalleryCardView
    var onOpen: (() -> Void)?
    var onViewArtwork: (() -> Void)?

    override init(frame: CGRect) {
        card = ExploreGalleryCardViewPool.shared.take()
        super.init(frame: frame)
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.cellCreated)
        #endif
        contentView.addSubview(card)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = Self.openHint
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: Self.viewArtworkName) { [weak self] _ in
                guard let onViewArtwork = self?.onViewArtwork else { return false }
                onViewArtwork()
                return true
            },
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// With `textLater`, a card whose text bitmap is not drawn yet has it
    /// drawn off the main thread and shows it when it arrives: for a cell
    /// built ahead, which is not on screen yet.
    func configure(with content: ExploreGalleryCardContent, textLater: Bool = false) {
        card.configure(with: content, textLater: textLater)
        accessibilityIdentifier = "explore-gallery-circle-\(content.circle.id)"
    }

    override var accessibilityLabel: String? {
        get { card.accessibilityText }
        set {}
    }

    /// A cell built ahead for a zoom is drawn at zero opacity; VoiceOver and
    /// UI tests see only the cards on screen.
    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        let drawn = layoutAttributes.alpha > 0
        if accessibilityElementsHidden == drawn {
            accessibilityElementsHidden = !drawn
        }
        if drawn {
            card.drawTextIfWaiting()
        }
    }

    /// The layout gives every cell its size; asking the cell would only run
    /// Auto Layout over views that do not use it, for every cell in every
    /// frame of a zoom.
    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        layoutAttributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if card.frame != contentView.bounds {
            card.frame = contentView.bounds
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onOpen = nil
        onViewArtwork = nil
    }

    override func accessibilityActivate() -> Bool {
        guard let onOpen else { return false }
        onOpen()
        return true
    }
}

/// A card: its cover, and under it the text block (pen name, title, space
/// and favorite badge) as one bitmap. Everything inside the view is a layer,
/// except the cover while a circle page zooms out of it (`takeCoverView`).
@MainActor
final class ExploreGalleryCardView: UIView {
    let artwork = ExploreGalleryArtwork()
    private let textLayer = ExploreGalleryStillLayer()
    /// The favorite badge's capsule; its text is part of the text bitmap.
    private var badgeLayer: ExploreGalleryStillLayer?
    private var content: ExploreGalleryCardContent?
    /// Holds the cover while a circle page zooms out of it and back, which
    /// takes a view (`takeCoverView`). The other cards do without it: UIKit
    /// walks every view of a cell each time a zoom adds the cell.
    private var coverView: ExploreCardCoverView?
    private var text: ExploreGalleryCardTextImage?
    private var textKey: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        artwork.host = self
        layer.addSublayer(artwork.layer)
        textLayer.contentsGravity = .resize
        layer.addSublayer(textLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// What VoiceOver reads for the card: pen name, title, space and
    /// favorite color.
    var accessibilityText: String {
        guard let content else { return "" }
        let circle = content.circle
        return [
            circle.penName,
            circle.displayName,
            circle.spaceLabel,
            ExploreGalleryCardTextImage.favorite(of: content).map {
                content.favoriteColorLabel ?? String(localized: $0.color.displayName)
            },
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    func configure(with content: ExploreGalleryCardContent, textLater: Bool = false) {
        if content.circle.id != self.content?.circle.id {
            releaseCoverView()
        }
        self.content = content
        artwork.configure(with: content)
        let spec = ExploreGalleryCardTextImage.Spec(content: content)
        if spec?.key != textKey {
            textKey = spec?.key
            if let spec, textLater, ExploreGalleryCardTextImage.kept(spec) == nil,
               ExploreGalleryCardTextImage.prefetch(spec, then: { [weak self] image in
                   guard let self, self.textKey == spec.key else { return }
                   self.show(image, spec: spec)
               })
            {
                show(nil, spec: spec)
            } else {
                show(spec.map(ExploreGalleryCardTextImage.image(for:)), spec: spec)
            }
        }
        setNeedsLayout()
    }

    /// The card's text is being drawn off the main thread and not shown yet.
    var isWaitingForText: Bool { textKey != nil && text == nil }

    /// A card built ahead that comes on screen before its text, drawn off
    /// the main thread, has arrived draws it now: no card shows without it.
    func drawTextIfWaiting() {
        guard isWaitingForText, let content, let spec = ExploreGalleryCardTextImage.Spec(content: content),
              spec.key == textKey
        else { return }
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.textDrawnLate)
        #endif
        show(ExploreGalleryCardTextImage.image(for: spec), spec: spec)
    }

    private func show(_ text: ExploreGalleryCardTextImage?, spec: ExploreGalleryCardTextImage.Spec?) {
        self.text = text
        textLayer.contents = text?.image
        textLayer.contentsScale = spec?.scale ?? 1
        textLayer.isHidden = text == nil
        updateBadge(text == nil ? nil : spec?.badge, traits: content?.traits ?? traitCollection)
        setNeedsLayout()
    }

    private func updateBadge(_ badge: ExploreGalleryCardTextImage.Badge?, traits: UITraitCollection) {
        guard let badge else {
            badgeLayer?.isHidden = true
            return
        }
        let capsule = badgeLayer ?? makeBadgeLayer()
        capsule.isHidden = false
        capsule.backgroundColor = badge.color.uiColor.resolvedColor(with: traits).cgColor
    }

    /// Where the cover is in the card.
    var coverFrame: CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: content?.artworkHeight ?? 0)
    }

    /// The cover as a view with its rounded corners, for the zoom of a
    /// circle page. It stays the same view until `releaseCoverView`.
    func takeCoverView() -> ExploreCardCoverView {
        if let coverView { return coverView }
        let view = ExploreCardCoverView(frame: coverFrame)
        view.card = self
        view.isUserInteractionEnabled = false
        view.layer.cornerRadius = artwork.layer.cornerRadius
        view.layer.cornerCurve = artwork.layer.cornerCurve
        view.clipsToBounds = true
        insertSubview(view, at: 0)
        view.layer.addSublayer(artwork.layer)
        coverView = view
        placeCover()
        return view
    }

    /// The card draws its cover itself again. The zoom hides the view it
    /// took, so a view it left hidden goes with it.
    func releaseCoverView() {
        guard let coverView else { return }
        self.coverView = nil
        coverView.card = nil
        layer.insertSublayer(artwork.layer, at: 0)
        coverView.removeFromSuperview()
        placeCover()
    }

    private func placeCover() {
        let frame = coverFrame
        if let coverView {
            coverView.bounds.size = frame.size
            coverView.center = CGPoint(x: frame.midX, y: frame.midY)
            artwork.layer.frame = coverView.bounds
        } else {
            artwork.layer.frame = frame
        }
    }

    private func makeBadgeLayer() -> ExploreGalleryStillLayer {
        let capsule = ExploreGalleryStillLayer()
        capsule.borderWidth = 0.5
        capsule.borderColor = UIColor.black.withAlphaComponent(0.14).cgColor
        layer.insertSublayer(capsule, below: textLayer)
        badgeLayer = capsule
        return capsule
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let content else { return }
        placeCover()
        artwork.layOut()
        guard let text else { return }
        let top = content.artworkHeight + content.fonts.text.artworkToTextSpacing
        textLayer.frame = CGRect(origin: CGPoint(x: 0, y: top), size: text.size)
        if let badgeLayer, !badgeLayer.isHidden, let badge = text.badgeFrame {
            badgeLayer.frame = badge.offsetBy(dx: 0, dy: top)
            badgeLayer.cornerRadius = badge.height / 2
        }
    }
}

/// The text block under a card's cover (pen name, title, and the space row
/// with the favorite badge's text) drawn into one bitmap, laid out as the
/// card's labels were. The bitmaps are kept by content, width and
/// appearance, so a card built again for a circle it showed before (a zoom
/// builds and retires cells all the time) draws no text at all.
final class ExploreGalleryCardTextImage: @unchecked Sendable {
    let image: CGImage
    /// In points.
    let size: CGSize
    /// The favorite badge's capsule in the block, in points.
    let badgeFrame: CGRect?

    init(image: CGImage, size: CGSize, badgeFrame: CGRect?) {
        self.image = image
        self.size = size
        self.badgeFrame = badgeFrame
    }

    struct Badge {
        let color: BookmarkColor
        let text: String?
    }

    /// Everything the bitmap depends on. Its fonts and colors are only
    /// read, so it can be drawn on any thread.
    struct Spec: @unchecked Sendable {
        let key: String
        let width: CGFloat
        let scale: CGFloat
        let detail: ExploreGalleryCardDetail
        let penName: String
        let title: String
        let space: String
        let spaceCode: String
        let fonts: ExploreGalleryCardFonts
        let primary: CGColor
        let secondary: CGColor
        let badge: Badge?

        @MainActor
        init?(content: ExploreGalleryCardContent) {
            guard content.detail != .artworkOnly, content.width > 0 else { return nil }
            let circle = content.circle
            let traits = content.traits
            width = content.width
            scale = max(traits.displayScale, 1)
            detail = content.detail
            // An empty pen name keeps its line, so every card in a row has
            // the same height and the names line up.
            penName = content.detail == .full ? (circle.penName ?? "") : ""
            title = circle.displayName
            space = NonBreaking.unit(circle.spaceLabel)
            spaceCode = NonBreaking.unit(circle.spaceCode)
            fonts = content.fonts
            primary = UIColor.label.resolvedColor(with: traits).cgColor
            secondary = UIColor.secondaryLabel.resolvedColor(with: traits).cgColor
            badge = ExploreGalleryCardTextImage.favorite(of: content).map {
                let trimmed = content.favoriteColorLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
                return Badge(color: $0.color, text: trimmed?.isEmpty == false ? trimmed : nil)
            }
            // Only numbers and strings: interpolating an enum (`"\(detail)"`)
            // asks the Swift runtime how to describe it, and once new images
            // have loaded (as after a rotation) that lookup scans every
            // protocol conformance in the app again. It cost the first card
            // built after a rotation 2 to 6 ms.
            let badgeKey = badge.map { "\($0.color.rawValue)|\($0.text ?? "")" } ?? ""
            key = [
                "\(circle.id)", "\(width)", "\(scale)", detail.keyPart,
                "\(traits.userInterfaceStyle.rawValue)", "\(traits.accessibilityContrast.rawValue)",
                "\(traits.legibilityWeight.rawValue)",
                "\(fonts.title.pointSize)", "\(fonts.penName.pointSize)",
                penName, title, space, spaceCode, badgeKey,
            ].joined(separator: "\u{1F}")
        }
    }

    static func favorite(of content: ExploreGalleryCardContent) -> MapBookmark? {
        content.bookmark.flatMap { $0.isFavorite ? $0 : nil }
    }

    @MainActor private static let cache: NSCache<NSString, ExploreGalleryCardTextImage> = {
        let cache = NSCache<NSString, ExploreGalleryCardTextImage>()
        // About two hundred two-column text blocks at 3x.
        cache.totalCostLimit = 48 << 20
        return cache
    }()

    /// The bitmap for `spec`, kept or drawn now.
    @MainActor
    static func image(for spec: Spec) -> ExploreGalleryCardTextImage {
        let key = spec.key as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.textDrawn)
        #endif
        let image = render(spec)
        keep(image, forKey: key)
        return image
    }

    @MainActor
    private static func keep(_ image: ExploreGalleryCardTextImage, forKey key: NSString) {
        cache.setObject(image, forKey: key, cost: image.image.bytesPerRow * image.image.height)
    }

    /// The bitmap for `spec` if it is kept.
    @MainActor
    static func kept(_ spec: Spec) -> ExploreGalleryCardTextImage? {
        cache.object(forKey: spec.key as NSString)
    }

    /// Bitmaps being drawn off the main thread, by key, with what to call
    /// when each is drawn.
    @MainActor private static var drawing: [String: [@MainActor (ExploreGalleryCardTextImage) -> Void]] = [:]
    /// At most this many drawn off the main thread at once.
    static let maximumDrawing = 48
    private static let queue = DispatchQueue(
        label: "ExploreGalleryCardTextImage", qos: .userInitiated, attributes: .concurrent
    )

    /// Starts drawing `spec`'s bitmap off the main thread, unless it is kept
    /// or being drawn, and calls `then` on the main thread once it is drawn
    /// (not when it was kept already). Returns false when it is busy and
    /// started nothing.
    @MainActor
    @discardableResult
    static func prefetch(_ spec: Spec, then: (@MainActor (ExploreGalleryCardTextImage) -> Void)? = nil) -> Bool {
        let key = spec.key
        if cache.object(forKey: key as NSString) != nil { return true }
        if drawing[key] != nil {
            if let then { drawing[key]?.append(then) }
            return true
        }
        guard drawing.count < maximumDrawing else { return false }
        drawing[key] = then.map { [$0] } ?? []
        queue.async {
            let image = render(spec)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let waiting = drawing.removeValue(forKey: key) ?? []
                    let kept = cache.object(forKey: key as NSString) ?? image
                    if kept === image {
                        keep(image, forKey: key as NSString)
                    }
                    for then in waiting {
                        then(kept)
                    }
                }
            }
        }
        return true
    }

    /// Draws the block as the card's labels showed it: each line centered
    /// in its slot of the text metrics like a one-line label, the pen name
    /// and title cut with an ellipsis, the space cut at the edge. The space
    /// row shows the full space when it fits next to the badge and the
    /// space code otherwise: the code is what an attendee walks to.
    static func render(_ spec: Spec) -> ExploreGalleryCardTextImage {
        let metrics = spec.fonts.text
        let scale = spec.scale
        let width = spec.width
        let height = ceil((metrics.height(for: spec.detail) - metrics.artworkToTextSpacing) * scale) / scale
        // Slots from the top, in points.
        var y: CGFloat = 0
        var lines: [(text: String, font: UIFont, color: CGColor, slot: CGRect, ellipsis: Bool)] = []
        if spec.detail == .full {
            let slot = CGRect(x: 0, y: y, width: width, height: metrics.penNameHeight)
            lines.append((spec.penName, spec.fonts.penName, spec.secondary, slot, true))
            y += metrics.penNameHeight + metrics.lineSpacing
        }
        lines.append((spec.title, spec.fonts.title, spec.primary,
                       CGRect(x: 0, y: y, width: width, height: metrics.titleHeight), true))
        y += metrics.titleHeight + metrics.lineSpacing
        let rowHeight = metrics.locationHeight
        var badgeFrame: CGRect?
        if let badge = spec.badge {
            let fonts = spec.fonts
            var size = CGSize(width: fonts.badgeHeight, height: fonts.badgeHeight)
            if let text = badge.text {
                let line = Self.line(text, font: fonts.badge, color: Self.badgeForeground(for: badge.color))
                let textWidth = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
                size.width = min(textWidth + 2 * fonts.badgePadding, 140)
            }
            let frame = CGRect(
                x: width - size.width, y: y + (rowHeight - size.height) / 2,
                width: size.width, height: size.height
            )
            badgeFrame = frame
            if let text = badge.text {
                lines.append((text, fonts.badge, Self.badgeForeground(for: badge.color),
                              frame.insetBy(dx: fonts.badgePadding, dy: 0), true))
            }
        }
        let available = max(width - (badgeFrame.map { $0.width + Spacing.xSmall } ?? 0), 0)
        let spaceFont = spec.fonts.space
        let fullWidth = CGFloat(CTLineGetTypographicBounds(
            Self.line(spec.space, font: spaceFont, color: spec.secondary), nil, nil, nil
        ))
        let lineHeight = ceil(spaceFont.lineHeight)
        lines.append((fullWidth <= available ? spec.space : spec.spaceCode, spaceFont, spec.secondary,
                      CGRect(x: 0, y: y + (rowHeight - lineHeight) / 2, width: available, height: lineHeight),
                      false))

        let size = CGSize(width: width, height: height)
        guard let context = CGContext(
            data: nil,
            width: max(Int(ceil(width * scale)), 1),
            height: max(Int(ceil(height * scale)), 1),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return ExploreGalleryCardTextImage(image: emptyImage, size: size, badgeFrame: badgeFrame)
        }
        context.scaleBy(x: scale, y: scale)
        context.textMatrix = .identity
        for entry in lines {
            var line = Self.line(entry.text, font: entry.font, color: entry.color)
            context.saveGState()
            if entry.ellipsis {
                if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) > entry.slot.width {
                    let ellipsis = Self.line("\u{2026}", font: entry.font, color: entry.color)
                    line = CTLineCreateTruncatedLine(line, Double(entry.slot.width), .end, ellipsis) ?? line
                }
            } else {
                context.clip(to: CGRect(x: entry.slot.minX, y: 0, width: entry.slot.width, height: height))
            }
            // Core Graphics counts y up from the bottom of the bitmap.
            let baseline = entry.slot.minY + (entry.slot.height - entry.font.lineHeight) / 2 + entry.font.ascender
            context.textPosition = CGPoint(x: entry.slot.minX, y: height - baseline)
            CTLineDraw(line, context)
            context.restoreGState()
        }
        return ExploreGalleryCardTextImage(
            image: context.makeImage() ?? emptyImage,
            size: size,
            badgeFrame: badgeFrame
        )
    }

    private static func line(_ text: String, font: UIFont, color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
    }

    private static func badgeForeground(for color: BookmarkColor) -> CGColor {
        switch color {
        case .orange, .yellow, .cyan, .lime:
            UIColor.black.withAlphaComponent(0.82).cgColor
        case .memoOnly, .magenta, .green, .purple, .blue, .red:
            UIColor.white.cgColor
        }
    }

    private static let emptyImage: CGImage = {
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        return context!.makeImage()!
    }()
}

/// A card's cover: the whole cut fitted over a dark, desaturated, blurred
/// copy of itself, with the favorite mark or the item-list badge on top.
/// Plain layers, owned by the card view.
///
/// It requests its cover at one pixel size and keeps showing what it has
/// until that size lands: the same cover at another size, never the
/// loading fill.
@MainActor
final class ExploreGalleryArtwork {
    let layer = ExploreGalleryStillLayer()
    /// The card view that shows it.
    weak var host: UIView?
    private let backdropLayer = ExploreGalleryStillLayer()
    private let imageLayer = ExploreGalleryStillLayer()
    // Layers few covers show, made the first time this cover shows them.
    private var failureLayer: ExploreGalleryStillLayer?
    private var favoriteMarkLayer: ExploreGalleryStillLayer?
    private var badgeLayer: ExploreGalleryStillLayer?
    private var badgeIconLayer: ExploreGalleryStillLayer?
    private var favoriteBorderLayer: ExploreGalleryStillLayer?

    private var requestedKey: String?
    /// The pictures the circle listed at that request.
    private var requestedPictures: [URL] = []
    private var displayedCircleKey: String?
    private var displayedCircleID: Int?
    private var displayedImage: CGImage?
    private var loadTask: Task<Void, Never>?
    private var displayedSource: ExploreCoverSource?
    private var bookmarkColor: BookmarkColor?
    private var aspectRatio: CGFloat = 0.8
    private var iconScale: CGFloat = 1
    private var traits: UITraitCollection?
    /// The appearance the colors were resolved for.
    private var appearance: Appearance?

    /// True while it shows the loading fill for a circle it never drew.
    private(set) var isShowingPlaceholder = true

    private struct Appearance: Equatable {
        let style: UIUserInterfaceStyle
        let contrast: UIAccessibilityContrast
    }

    init() {
        layer.cornerRadius = Radius.small
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 0.5
        backdropLayer.contentsGravity = .resizeAspectFill
        backdropLayer.magnificationFilter = .linear
        imageLayer.contentsGravity = .resizeAspect
        layer.addSublayer(backdropLayer)
        layer.addSublayer(imageLayer)
    }

    func configure(with content: ExploreGalleryCardContent) {
        aspectRatio = content.artworkAspectRatio
        iconScale = content.fonts.iconScale
        bookmarkColor = content.bookmark?.color
        applyColors(content.traits)
        let circle = content.circle
        let key = ExploreCircleArtwork.artworkKey(
            circle: circle,
            targetPixelSize: content.artworkPixelSize
        )
        let circleKey = Self.circleKey(circle)
        let model = content.model
        let pictures = circle.preferredCoverURLs
        let cached = model.decodedCover(forKey: key, for: circle)
        let retries = cached.map { model.shouldRetry($0, for: circle) } ?? false
        guard key != requestedKey || pictures != requestedPictures || (retries && loadTask == nil) else {
            updateDecorations()
            return
        }
        loadTask?.cancel()
        loadTask = nil
        requestedKey = key
        requestedPictures = pictures
        let keepsCover = displayedCircleID == circle.id && displayedImage != nil
            && displayedSource?.isWithdrawn(from: circle) != true
        displayedCircleID = circle.id
        let shown = keepsCover ? displayedSource : nil

        if let cached {
            if cached.mayReplace(shown, for: circle) {
                show(cached, circleKey: circleKey)
            }
            guard retries else { return }
        }
        if displayedCircleKey != circleKey || displayedSource?.isWithdrawn(from: circle) == true {
            let fallback = content.fallbackPixelSizes.lazy
                .filter { $0 != content.artworkPixelSize }
                .map { ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: $0) }
                .compactMap { model.decodedCover(forKey: $0, for: circle) }
                .first { $0.mayReplace(shown, for: circle) }
            if let cover = fallback {
                show(cover, circleKey: circleKey)
            } else if !keepsCover {
                // A circle keeps its old cover until the new one is decoded,
                // also when the new one fails, unless the old one shows a
                // picture that the circle does not list now.
                showPlaceholder(circleKey: circleKey)
            }
        }

        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(isBuiltAhead ? .aheadArtworkRequest : .artworkRequest)
        #endif
        let pixelSize = content.artworkPixelSize
        let aspectRatio = aspectRatio
        let prefetch = ExploreGalleryCoverPrefetcher.shared.pending(forKey: key)
        loadTask = Task { [weak self] in
            var decoded: ExploreDecodedCover?
            if let prefetch {
                // A zoom asked for this cover before the card showed it.
                await prefetch.value
                decoded = model.decodedCover(forKey: key, for: circle)
            }
            if decoded == nil, !Task.isCancelled {
                decoded = await Self.load(
                    circle, model: model, pixelSize: pixelSize, aspectRatio: aspectRatio, circleKey: circleKey
                )
            }
            guard !Task.isCancelled, let self, self.requestedKey == key else {
                ImageObservations.shared.count(.circleArtwork, .offscreen)
                return
            }
            if prefetch != nil { ImageObservations.shared.count(.circleArtwork, .prefetch) }
            self.loadTask = nil
            if let decoded {
                model.storeDecodedCover(decoded, forKey: key)
                // The booth picture stands in for an item list that did not
                // load. It does not replace a cover that is already shown.
                if decoded.mayReplace(self.displayedSource, for: circle) {
                    ImageObservations.shared.count(.circleArtwork, .visible)
                    self.show(decoded, circleKey: circleKey)
                }
            } else if self.displayedImage == nil {
                ImageObservations.shared.count(.circleArtwork, .blank)
                self.showFailure(circleKey: circleKey)
            }
        }
    }

    /// Places the layers in the cover's bounds.
    func layOut() {
        let bounds = layer.bounds
        // The backdrop is 12 % larger than the frame, as in `FittedArtworkImage`.
        backdropLayer.frame = bounds.insetBy(dx: -bounds.width * 0.06, dy: -bounds.height * 0.06)
        imageLayer.frame = bounds
        favoriteBorderLayer?.frame = bounds
        if let failureLayer {
            let iconSize = CGFloat(IconSize.action) * iconScale
            failureLayer.frame = CGRect(
                x: bounds.midX - iconSize / 2, y: bounds.midY - iconSize / 2,
                width: iconSize, height: iconSize
            )
        }
        favoriteMarkLayer?.frame = CircleFavoriteMarkGeometry.rect(in: bounds.size)
        if let badgeLayer, let badgeIconLayer {
            let glyph = CGFloat(IconSize.caption) * iconScale
            let badgeSize = glyph + 2 * Spacing.xSmall
            badgeLayer.frame = CGRect(
                x: bounds.maxX - Spacing.small - badgeSize,
                y: Spacing.small,
                width: badgeSize,
                height: badgeSize
            )
            badgeLayer.cornerRadius = badgeSize / 2
            badgeIconLayer.frame = badgeLayer.bounds.insetBy(dx: Spacing.xSmall, dy: Spacing.xSmall)
        }
    }

    // MARK: Colors

    /// Resolves the colors that follow the appearance, when it changed.
    private func applyColors(_ traits: UITraitCollection) {
        self.traits = traits
        let appearance = Appearance(style: traits.userInterfaceStyle, contrast: traits.accessibilityContrast)
        guard appearance != self.appearance else { return }
        self.appearance = appearance
        layer.backgroundColor = UIColor.secondarySystemFill.resolvedColor(with: traits).cgColor
        layer.borderColor = UIColor.separator.withAlphaComponent(0.24).resolvedColor(with: traits).cgColor
        failureLayer?.contents = Self.failureIcon(traits)
        badgeLayer?.backgroundColor = UIColor(named: "AccentFill")?.resolvedColor(with: traits).cgColor
        badgeIconLayer?.contents = Self.badgeIcon(traits)
        updateDecorations()
    }

    private static var icons: [String: CGImage] = [:]

    private static func failureIcon(_ traits: UITraitCollection) -> CGImage? {
        icon("photo.badge.exclamationmark", tint: .tertiaryLabel, traits: traits)
    }

    private static func badgeIcon(_ traits: UITraitCollection) -> CGImage? {
        icon("doc.richtext.fill", tint: UIColor(named: "OnAccentFill"), traits: traits)
    }

    /// A template icon drawn in `tint`, kept per icon and appearance.
    private static func icon(_ name: String, tint: UIColor?, traits: UITraitCollection) -> CGImage? {
        guard let tint else { return nil }
        let color = tint.resolvedColor(with: traits)
        let key = "\(name)|\(color)|\(traits.displayScale)"
        if let cached = icons[key] { return cached }
        guard let image = LucideIcon.uiImage(for: name) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(traits.displayScale, 1)
        let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.withTintColor(color, renderingMode: .alwaysOriginal).draw(at: .zero)
        }.cgImage
        icons[key] = drawn
        return drawn
    }

    private var scale: CGFloat { max(traits?.displayScale ?? 1, 1) }

    // MARK: Layers few covers show

    private func makeFailureLayer() -> ExploreGalleryStillLayer {
        let failure = ExploreGalleryStillLayer()
        failure.contentsGravity = .resizeAspect
        failure.contentsScale = scale
        if let traits {
            failure.contents = Self.failureIcon(traits)
        }
        layer.insertSublayer(failure, above: imageLayer)
        failureLayer = failure
        layOut()
        return failure
    }

    private func makeFavoriteMarkLayer() -> ExploreGalleryStillLayer {
        let mark = ExploreGalleryStillLayer()
        mark.shadowColor = UIColor.black.cgColor
        mark.shadowOpacity = 0.12
        mark.shadowRadius = 0.5
        mark.shadowOffset = CGSize(width: 0, height: 0.5)
        layer.insertSublayer(mark, above: failureLayer ?? imageLayer)
        favoriteMarkLayer = mark
        layOut()
        return mark
    }

    private func makeBadgeLayer() -> ExploreGalleryStillLayer {
        let badge = ExploreGalleryStillLayer()
        let icon = ExploreGalleryStillLayer()
        icon.contentsGravity = .resizeAspect
        icon.contentsScale = scale
        if let traits {
            badge.backgroundColor = UIColor(named: "AccentFill")?.resolvedColor(with: traits).cgColor
            icon.contents = Self.badgeIcon(traits)
        }
        badge.addSublayer(icon)
        layer.insertSublayer(badge, above: favoriteMarkLayer ?? failureLayer ?? imageLayer)
        badgeLayer = badge
        badgeIconLayer = icon
        layOut()
        return badge
    }

    private func makeFavoriteBorderLayer() -> ExploreGalleryStillLayer {
        let border = ExploreGalleryStillLayer()
        border.cornerRadius = Radius.small
        border.cornerCurve = .continuous
        border.borderWidth = 2
        layer.addSublayer(border)
        favoriteBorderLayer = border
        layOut()
        return border
    }

    // MARK: Showing a cover

    private func show(_ cover: ExploreDecodedCover, circleKey: String) {
        let image = cover.image.cgImage
        if displayedImage !== image {
            displayedImage = image
            imageLayer.contents = image
            imageLayer.contentsScale = cover.image.scale
        }
        let backdrop = ExploreGalleryBackdrop.image(for: cover, circleKey: circleKey, aspectRatio: aspectRatio)
        if backdropLayer.contents as AnyObject? !== backdrop?.cgImage {
            backdropLayer.contents = backdrop?.cgImage
        }
        backdropLayer.isHidden = false
        failureLayer?.isHidden = true
        displayedSource = cover.source
        displayedCircleKey = circleKey
        isShowingPlaceholder = false
        updateDecorations()
    }

    #if DEBUG
        /// True in a cell built ahead, which is drawn at zero opacity.
        private var isBuiltAhead: Bool {
            sequence(first: host, next: { $0?.superview }).contains { $0?.alpha == 0 }
        }
    #endif

    private func showPlaceholder(circleKey: String) {
        #if DEBUG
            if displayedCircleKey == circleKey, displayedImage != nil {
                ExploreGalleryZoomProbe.shared?.count(.placeholderFlash)
            } else {
                ExploreGalleryZoomProbe.shared?.count(isBuiltAhead ? .aheadPlaceholderShown : .placeholderShown)
            }
        #endif
        displayedImage = nil
        imageLayer.contents = nil
        backdropLayer.contents = nil
        backdropLayer.isHidden = true
        failureLayer?.isHidden = true
        displayedSource = nil
        displayedCircleKey = circleKey
        isShowingPlaceholder = true
        updateDecorations()
    }

    private func showFailure(circleKey: String) {
        showPlaceholder(circleKey: circleKey)
        (failureLayer ?? makeFailureLayer()).isHidden = false
        isShowingPlaceholder = false
    }

    private func updateDecorations() {
        let isShinagaki = displayedSource.map { $0 != .circle } ?? false
        if isShinagaki {
            (badgeLayer ?? makeBadgeLayer()).isHidden = false
        } else {
            badgeLayer?.isHidden = true
        }
        if let color = bookmarkColor, color.isFavorite {
            let resolved = traits.map { color.uiColor.resolvedColor(with: $0) } ?? color.uiColor
            if isShinagaki {
                favoriteMarkLayer?.isHidden = true
                let border = favoriteBorderLayer ?? makeFavoriteBorderLayer()
                border.isHidden = false
                border.borderColor = resolved.cgColor
            } else {
                let mark = favoriteMarkLayer ?? makeFavoriteMarkLayer()
                mark.isHidden = false
                mark.backgroundColor = resolved.cgColor
                favoriteBorderLayer?.isHidden = true
            }
        } else {
            favoriteMarkLayer?.isHidden = true
            favoriteBorderLayer?.isHidden = true
        }
    }

    static func circleKey(_ circle: ExploreCircle) -> String {
        "\(circle.id)-\(circle.preferredCoverURL?.absoluteString ?? "circle")"
    }

    /// A circle's cover at `pixelSize`, decoded and with its backdrop
    /// drawn, ready to show; nil when it has none or the task is cancelled.
    static func load(
        _ circle: ExploreCircle,
        model: ExploreModel,
        pixelSize: ExploreArtworkPixelSize,
        aspectRatio: CGFloat,
        circleKey: String
    ) async -> ExploreDecodedCover? {
        let cover = await model.coverImage(for: circle, targetPixelSize: pixelSize)
        guard !Task.isCancelled else { return nil }
        let decoded = await decode(cover)
        guard !Task.isCancelled, let decoded else { return nil }
        // Draw the backdrop off the main thread, before the cover shows.
        await ExploreGalleryBackdrop.prepare(for: decoded, circleKey: circleKey, aspectRatio: aspectRatio)
        return decoded
    }

    private nonisolated static func decode(_ cover: ExploreResolvedCover?) async -> ExploreDecodedCover? {
        guard let cover else { return nil }
        let data = cover.data
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let image = UIImage(data: data) else { return nil }
            // The layers show the bitmap as it is stored, so a cover stored
            // turned is drawn upright first.
            if image.imageOrientation != .up {
                let format = UIGraphicsImageRendererFormat()
                format.scale = image.scale
                return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                    image.draw(at: .zero)
                }
            }
            return image.preparingForDisplay() ?? image
        }.value
        guard let image else { return nil }
        return ExploreDecodedCover(image: image, source: cover.source)
    }
}

/// Card views made ahead, while the gallery rests, for the cells a zoom
/// creates. A zoom shows several arrangements at once, so it needs many more
/// cells than the grid at rest, and the collection view creates them during
/// the first pinches. Each new cell takes its card view from here instead of
/// making one in that frame.
@MainActor
final class ExploreGalleryCardViewPool {
    static let shared = ExploreGalleryCardViewPool()
    /// Card views made per display frame while the pool fills.
    static let batch = 4

    private var views: [ExploreGalleryCardView] = []
    private var filling: Task<Void, Never>?

    /// Spare card views.
    var count: Int { views.count }

    func take() -> ExploreGalleryCardView {
        views.popLast() ?? ExploreGalleryCardView()
    }

    /// Makes card views, `batch` per display frame, until there are
    /// `target` spare ones. Replaces a fill under way.
    func fill(to target: Int) {
        stopFilling()
        guard views.count < target else { return }
        filling = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.views.count < target {
                for _ in 0..<min(Self.batch, target - self.views.count) {
                    self.views.append(ExploreGalleryCardView())
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.filling = nil
        }
    }

    func stopFilling() {
        filling?.cancel()
        filling = nil
    }
}

/// Loads covers a zoom is about to show before any card asks for them: the
/// cards an arrangement will reveal as it fades in and shrinks to its rest
/// size. A card that asks for a cover that is still loading here waits for
/// that load instead of starting its own. A few loads run at a time; the
/// zoom asks again every frame, nearest the middle of the screen first.
@MainActor
final class ExploreGalleryCoverPrefetcher {
    static let shared = ExploreGalleryCoverPrefetcher()
    static let maximumLoads = 12

    private var loads: [String: Task<Void, Never>] = [:]

    var hasCapacity: Bool { loads.count < Self.maximumLoads }

    /// The load of `key` under way; when it ends, the cover is in the
    /// model's decoded covers (unless the circle has none).
    func pending(forKey key: String) -> Task<Void, Never>? {
        loads[key]
    }

    /// Starts loading `circle`'s cover at `pixelSize` unless it is decoded
    /// or loading. Returns false when it started nothing because it is busy.
    @discardableResult
    func prefetch(
        _ circle: ExploreCircle,
        pixelSize: ExploreArtworkPixelSize,
        aspectRatio: CGFloat,
        model: ExploreModel
    ) -> Bool {
        let key = ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: pixelSize)
        guard loads[key] == nil, model.decodedCover(forKey: key, for: circle) == nil else { return true }
        guard hasCapacity else { return false }
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.coverPrefetch)
        #endif
        let circleKey = ExploreGalleryArtwork.circleKey(circle)
        loads[key] = Task { [weak self] in
            let decoded = await ExploreGalleryArtwork.load(
                circle, model: model, pixelSize: pixelSize, aspectRatio: aspectRatio, circleKey: circleKey
            )
            if let decoded {
                model.storeDecodedCover(decoded, forKey: key)
            }
            self?.loads[key] = nil
        }
        return true
    }
}

/// The blurred, dark, desaturated backdrop behind a fitted cover, drawn once
/// per cover as a tiny grayscale bitmap that the image view scales up with
/// linear filtering. No live blur runs while the grid zooms. At 16 px every
/// decoded size of a cover gives the same backdrop, so one serves all
/// arrangements.
enum ExploreGalleryBackdrop {
    @MainActor private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 2_000
        return cache
    }()

    /// The source is in the key: a booth picture or another item list picture
    /// can stand in for the picture that `circleKey` names.
    private static func cacheKey(
        for cover: ExploreDecodedCover, circleKey: String, aspectRatio: CGFloat
    ) -> NSString {
        "\(circleKey)-\(cover.source)-\(Int((aspectRatio * 1_000).rounded()))" as NSString
    }

    /// The backdrop of a circle's cover; `circleKey` names the cover, not
    /// its decoded size.
    @MainActor
    static func image(for cover: ExploreDecodedCover, circleKey: String, aspectRatio: CGFloat) -> UIImage? {
        let key = cacheKey(for: cover, circleKey: circleKey, aspectRatio: aspectRatio)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = render(cover.image, aspectRatio: aspectRatio) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Draws the backdrop off the main thread unless it is already cached.
    @MainActor
    static func prepare(for cover: ExploreDecodedCover, circleKey: String, aspectRatio: CGFloat) async {
        let key = cacheKey(for: cover, circleKey: circleKey, aspectRatio: aspectRatio)
        guard cache.object(forKey: key) == nil else { return }
        let image = cover.image
        let rendered = await Task.detached(priority: .userInitiated) {
            render(image, aspectRatio: aspectRatio)
        }.value
        if let rendered, cache.object(forKey: key) == nil {
            cache.setObject(rendered, forKey: key)
        }
    }

    /// 16 px wide: at that size a linear upscale already reads as a soft blur.
    nonisolated static func render(_ image: UIImage, aspectRatio: CGFloat) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let width = 16
        let height = max(Int((CGFloat(width) / max(aspectRatio, 0.1)).rounded()), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        let sourceSize = CGSize(width: source.width, height: source.height)
        let fill = max(CGFloat(width) / sourceSize.width, CGFloat(height) / sourceSize.height)
        let drawn = CGSize(width: sourceSize.width * fill, height: sourceSize.height * fill)
        context.draw(source, in: CGRect(
            x: (CGFloat(width) - drawn.width) / 2,
            y: (CGFloat(height) - drawn.height) / 2,
            width: drawn.width,
            height: drawn.height
        ))
        // SwiftUI's `.brightness(-0.35)` on the grayscale copy.
        context.setFillColor(gray: 0, alpha: 0.35)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let output = context.makeImage() else { return nil }
        return UIImage(cgImage: output)
    }
}
