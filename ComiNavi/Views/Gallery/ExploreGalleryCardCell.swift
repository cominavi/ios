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
    let artworkHeight: CGFloat
    let artworkPixelSize: ExploreArtworkPixelSize
    /// Sizes of this circle's cover that other arrangements request. One that
    /// is already decoded stands in until this size lands.
    let fallbackPixelSizes: [ExploreArtworkPixelSize]
    let artworkAspectRatio: CGFloat
    let bookmark: MapBookmark?
    let favoriteColorLabel: String?
    let fonts: ExploreGalleryCardFonts
}

/// A gallery cell drawn with plain UIKit views. A zoom only moves and scales
/// cells, so a cell is built once per reuse and never laid out during a pinch.
@MainActor
final class ExploreGalleryCardCell: UICollectionViewCell {
    static let reuseIdentifier = "ExploreGalleryCard"

    let card = ExploreGalleryCardView()
    var onOpen: (() -> Void)?
    var onViewArtwork: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.cellCreated)
        #endif
        contentView.addSubview(card)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Opens circle details")
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "View artwork")) { [weak self] _ in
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

    func configure(with content: ExploreGalleryCardContent) {
        card.configure(with: content)
        accessibilityIdentifier = "explore-gallery-circle-\(content.circle.id)"
        accessibilityLabel = card.accessibilityText
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = contentView.bounds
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

@MainActor
final class ExploreGalleryCardView: UIView {
    let artworkView = ExploreGalleryArtworkView()
    private let penNameLabel = UILabel()
    private let titleLabel = UILabel()
    private let spaceLabel = UILabel()
    private let badgeView = ExploreGalleryFavoriteBadgeView()
    private var content: ExploreGalleryCardContent?
    private(set) var accessibilityText = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(artworkView)
        for label in [penNameLabel, titleLabel, spaceLabel] {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        penNameLabel.textColor = .secondaryLabel
        titleLabel.textColor = .label
        spaceLabel.textColor = .secondaryLabel
        spaceLabel.lineBreakMode = .byClipping
        addSubview(badgeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with content: ExploreGalleryCardContent) {
        self.content = content
        let circle = content.circle
        let showsText = content.detail != .artworkOnly
        penNameLabel.isHidden = content.detail != .full
        titleLabel.isHidden = !showsText
        spaceLabel.isHidden = !showsText
        penNameLabel.font = content.fonts.penName
        titleLabel.font = content.fonts.title
        spaceLabel.font = content.fonts.space
        // An empty pen name keeps its line, so every card in a row has the
        // same height and the names line up.
        penNameLabel.text = circle.penName ?? " "
        titleLabel.text = circle.displayName
        let favorite = content.bookmark.flatMap { $0.isFavorite ? $0 : nil }
        badgeView.isHidden = !showsText || favorite == nil
        if let favorite {
            badgeView.configure(
                color: favorite.color,
                label: content.favoriteColorLabel,
                fonts: content.fonts
            )
        }
        artworkView.configure(with: content)
        accessibilityText = [
            circle.penName,
            circle.displayName,
            circle.spaceLabel,
            favorite.map {
                content.favoriteColorLabel ?? String(localized: $0.color.displayName)
            },
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        #if DEBUG
            if let probe = ExploreGalleryZoomProbe.shared {
                probe.time("cardLayout") { layOut() }
                return
            }
        #endif
        layOut()
    }

    private func layOut() {
        guard let content else { return }
        let width = bounds.width
        let text = content.fonts.text
        artworkView.frame = CGRect(x: 0, y: 0, width: width, height: content.artworkHeight)
        guard content.detail != .artworkOnly else { return }

        var y = content.artworkHeight + text.artworkToTextSpacing
        if content.detail == .full {
            penNameLabel.frame = CGRect(x: 0, y: y, width: width, height: text.penNameHeight)
            y += text.penNameHeight + text.lineSpacing
        }
        titleLabel.frame = CGRect(x: 0, y: y, width: width, height: text.titleHeight)
        y += text.titleHeight + text.lineSpacing

        let rowHeight = text.locationHeight
        var badgeWidth: CGFloat = 0
        if !badgeView.isHidden {
            let size = badgeView.fittingSize
            badgeWidth = size.width
            badgeView.frame = CGRect(
                x: width - size.width,
                y: y + (rowHeight - size.height) / 2,
                width: size.width,
                height: size.height
            )
        }
        let available = max(width - (badgeWidth > 0 ? badgeWidth + Spacing.xSmall : 0), 0)
        // The hall name goes first when the card is narrow: the code is what
        // an attendee walks to.
        let full = NonBreaking.unit(content.circle.spaceLabel)
        let fullWidth = (full as NSString).size(withAttributes: [.font: content.fonts.space]).width
        spaceLabel.text = fullWidth <= available ? full : NonBreaking.unit(content.circle.spaceCode)
        let lineHeight = ceil(content.fonts.space.lineHeight)
        spaceLabel.frame = CGRect(
            x: 0,
            y: y + (rowHeight - lineHeight) / 2,
            width: available,
            height: lineHeight
        )
    }
}

/// The favorite color badge in the card's space row: a capsule with the
/// user's label, or a dot.
@MainActor
final class ExploreGalleryFavoriteBadgeView: UIView {
    private let label = UILabel()
    private var color: BookmarkColor = .red
    private var fonts: ExploreGalleryCardFonts?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(label)
        label.lineBreakMode = .byTruncatingTail
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.black.withAlphaComponent(0.14).cgColor
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(color: BookmarkColor, label text: String?, fonts: ExploreGalleryCardFonts) {
        self.color = color
        self.fonts = fonts
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        label.text = trimmed?.isEmpty == false ? trimmed : nil
        label.isHidden = label.text == nil
        label.font = fonts.badge
        label.textColor = Self.foreground(for: color)
        backgroundColor = color.uiColor
        setNeedsLayout()
    }

    var fittingSize: CGSize {
        guard let fonts else { return .zero }
        let height = fonts.badgeHeight
        guard let text = label.text else { return CGSize(width: height, height: height) }
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: fonts.badge]).width)
        return CGSize(width: min(textWidth + 2 * fonts.badgePadding, 140), height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let padding = fonts?.badgePadding ?? 7
        label.frame = bounds.insetBy(dx: padding, dy: 0)
    }

    private static func foreground(for color: BookmarkColor) -> UIColor {
        switch color {
        case .orange, .yellow, .cyan, .lime:
            UIColor.black.withAlphaComponent(0.82)
        case .memoOnly, .magenta, .green, .purple, .blue, .red:
            .white
        }
    }
}

/// A card's cover: the whole cut fitted over a dark, desaturated, blurred
/// copy of itself, with the favorite mark or the item-list badge on top.
///
/// The view requests its cover at one pixel size and keeps showing what it
/// has until that size lands: the same cover at another size, never the
/// loading fill.
@MainActor
final class ExploreGalleryArtworkView: UIView {
    private let backdropView = UIImageView()
    private let imageView = UIImageView()
    private let failureView = UIImageView()
    private let favoriteMarkView = UIView()
    private let badgeView = UIView()
    private let badgeIconView = UIImageView()
    private let favoriteBorderView = UIView()

    private var requestedKey: String?
    private var displayedCircleKey: String?
    private var loadTask: Task<Void, Never>?
    private var displayedSource: ExploreCoverSource?
    private var bookmarkColor: BookmarkColor?
    private var aspectRatio: CGFloat = 0.8
    private var iconScale: CGFloat = 1

    /// True while the view shows the loading fill for a circle it never drew.
    private(set) var isShowingPlaceholder = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = Radius.small
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 0.5

        backdropView.contentMode = .scaleAspectFill
        backdropView.layer.magnificationFilter = .linear
        imageView.contentMode = .scaleAspectFit
        failureView.contentMode = .scaleAspectFit
        failureView.image = LucideIcon.uiImage(for: "photo.badge.exclamationmark")
        failureView.tintColor = .tertiaryLabel
        failureView.isHidden = true

        favoriteMarkView.isHidden = true
        favoriteMarkView.layer.shadowColor = UIColor.black.cgColor
        favoriteMarkView.layer.shadowOpacity = 0.12
        favoriteMarkView.layer.shadowRadius = 0.5
        favoriteMarkView.layer.shadowOffset = CGSize(width: 0, height: 0.5)

        badgeView.isHidden = true
        badgeView.backgroundColor = UIColor(named: "AccentFill")
        badgeIconView.image = LucideIcon.uiImage(for: "doc.richtext.fill")
        badgeIconView.tintColor = UIColor(named: "OnAccentFill")
        badgeIconView.contentMode = .scaleAspectFit
        badgeView.addSubview(badgeIconView)

        favoriteBorderView.isHidden = true
        favoriteBorderView.layer.cornerRadius = Radius.small
        favoriteBorderView.layer.cornerCurve = .continuous
        favoriteBorderView.layer.borderWidth = 2
        favoriteBorderView.isUserInteractionEnabled = false

        for view in [backdropView, imageView, failureView, favoriteMarkView, badgeView, favoriteBorderView] {
            addSubview(view)
        }
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: ExploreGalleryArtworkView, _: UITraitCollection) in
            view.updateBorderColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with content: ExploreGalleryCardContent) {
        aspectRatio = content.artworkAspectRatio
        iconScale = content.fonts.iconScale
        bookmarkColor = content.bookmark?.color
        let circle = content.circle
        let key = ExploreCircleArtwork.artworkKey(
            circle: circle,
            targetPixelSize: content.artworkPixelSize
        )
        let circleKey = Self.circleKey(circle)
        guard key != requestedKey else {
            updateDecorations()
            return
        }
        loadTask?.cancel()
        loadTask = nil
        requestedKey = key
        let model = content.model

        if let cover = model.decodedCover(forKey: key) {
            show(cover, circleKey: circleKey)
            return
        }
        if displayedCircleKey != circleKey {
            let fallback = content.fallbackPixelSizes.lazy
                .filter { $0 != content.artworkPixelSize }
                .map { ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: $0) }
                .compactMap { model.decodedCover(forKey: $0) }
                .first
            if let cover = fallback {
                show(cover, circleKey: circleKey)
            } else {
                showPlaceholder(circleKey: circleKey)
            }
        }

        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.artworkRequest)
        #endif
        let pixelSize = content.artworkPixelSize
        let aspectRatio = aspectRatio
        let prefetch = ExploreGalleryCoverPrefetcher.shared.pending(forKey: key)
        loadTask = Task { [weak self] in
            var decoded: ExploreDecodedCover?
            if let prefetch {
                // A zoom asked for this cover before the card showed it.
                await prefetch.value
                decoded = model.decodedCover(forKey: key)
            }
            if decoded == nil, !Task.isCancelled {
                decoded = await Self.load(
                    circle, model: model, pixelSize: pixelSize, aspectRatio: aspectRatio, circleKey: circleKey
                )
            }
            guard !Task.isCancelled, let self, self.requestedKey == key else { return }
            self.loadTask = nil
            if let decoded {
                model.storeDecodedCover(decoded, forKey: key)
                self.show(decoded, circleKey: circleKey)
            } else if self.displayedCircleKey != circleKey || self.imageView.image == nil {
                self.showFailure(circleKey: circleKey)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = bounds
        // The backdrop is 12 % larger than the frame, as in `FittedArtworkImage`.
        backdropView.frame = bounds.insetBy(dx: -bounds.width * 0.06, dy: -bounds.height * 0.06)
        imageView.frame = bounds
        favoriteBorderView.frame = bounds
        let iconSize = CGFloat(IconSize.action) * iconScale
        failureView.frame = CGRect(
            x: bounds.midX - iconSize / 2, y: bounds.midY - iconSize / 2,
            width: iconSize, height: iconSize
        )
        favoriteMarkView.frame = CircleFavoriteMarkGeometry.rect(in: bounds.size)
        let glyph = CGFloat(IconSize.caption) * iconScale
        let badgeSize = glyph + 2 * Spacing.xSmall
        badgeView.frame = CGRect(
            x: bounds.maxX - Spacing.small - badgeSize,
            y: Spacing.small,
            width: badgeSize,
            height: badgeSize
        )
        badgeView.layer.cornerRadius = badgeSize / 2
        badgeIconView.frame = badgeView.bounds.insetBy(dx: Spacing.xSmall, dy: Spacing.xSmall)
    }

    private func show(_ cover: ExploreDecodedCover, circleKey: String) {
        imageView.image = cover.image
        backdropView.image = ExploreGalleryBackdrop.image(
            for: cover, circleKey: circleKey, aspectRatio: aspectRatio
        )
        backdropView.isHidden = false
        failureView.isHidden = true
        displayedSource = cover.source
        displayedCircleKey = circleKey
        isShowingPlaceholder = false
        updateDecorations()
    }

    private func showPlaceholder(circleKey: String) {
        #if DEBUG
            if displayedCircleKey == circleKey, imageView.image != nil {
                ExploreGalleryZoomProbe.shared?.count(.placeholderFlash)
            } else {
                ExploreGalleryZoomProbe.shared?.count(.placeholderShown)
            }
        #endif
        imageView.image = nil
        backdropView.image = nil
        backdropView.isHidden = true
        failureView.isHidden = true
        displayedSource = nil
        displayedCircleKey = circleKey
        isShowingPlaceholder = true
        updateDecorations()
    }

    private func showFailure(circleKey: String) {
        showPlaceholder(circleKey: circleKey)
        failureView.isHidden = false
        isShowingPlaceholder = false
    }

    private func updateDecorations() {
        let isShinagaki = displayedSource == .shinagaki
        badgeView.isHidden = !isShinagaki
        if let color = bookmarkColor, color.isFavorite {
            favoriteMarkView.isHidden = isShinagaki
            favoriteMarkView.backgroundColor = color.uiColor
            favoriteBorderView.isHidden = !isShinagaki
            favoriteBorderView.layer.borderColor = color.uiColor.cgColor
        } else {
            favoriteMarkView.isHidden = true
            favoriteBorderView.isHidden = true
        }
    }

    private func updateBorderColors() {
        layer.borderColor = UIColor.separator.withAlphaComponent(0.24)
            .resolvedColor(with: traitCollection).cgColor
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
            return image.preparingForDisplay() ?? image
        }.value
        guard let image else { return nil }
        return ExploreDecodedCover(image: image, source: cover.source)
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
        guard loads[key] == nil, model.decodedCover(forKey: key) == nil else { return true }
        guard hasCapacity else { return false }
        #if DEBUG
            ExploreGalleryZoomProbe.shared?.count(.coverPrefetch)
        #endif
        let circleKey = ExploreGalleryArtworkView.circleKey(circle)
        loads[key] = Task { [weak self] in
            let decoded = await ExploreGalleryArtworkView.load(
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

    private static func cacheKey(circleKey: String, aspectRatio: CGFloat) -> NSString {
        "\(circleKey)-\(Int((aspectRatio * 1_000).rounded()))" as NSString
    }

    /// The backdrop of a circle's cover; `circleKey` names the cover, not
    /// its decoded size.
    @MainActor
    static func image(for cover: ExploreDecodedCover, circleKey: String, aspectRatio: CGFloat) -> UIImage? {
        let key = cacheKey(circleKey: circleKey, aspectRatio: aspectRatio)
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
        let key = cacheKey(circleKey: circleKey, aspectRatio: aspectRatio)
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
