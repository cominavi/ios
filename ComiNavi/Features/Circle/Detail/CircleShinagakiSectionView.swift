import CoreText
import SwiftUI
import UIKit

/// The circle's item list posts, in UIKit (`CircleDetailShinagakiSection`
/// in SwiftUI): a header, the automatic-match warning, and a card for each
/// public X post, with the items read from its pictures.
@MainActor
final class CircleShinagakiSectionView: UIView {
    /// Presents the image viewer.
    var present: (UIViewController) -> Void = { _ in }
    /// Shows a post's match confidence sheet.
    var onShowConfidence: (CatalogShinagakiPost) -> Void = { _ in }
    var wrapEnvironment: (AnyView) -> AnyView = { $0 }

    private let header = UIView()
    private let cards = UIStackView()
    private var posts: [CatalogShinagakiPost] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        let title = UILabel()
        title.text = String(localized: "Item list")
        title.font = .textStyle(.title3, weight: .semibold)
        let subtitle = UILabel()
        subtitle.text = String(localized: "The circle's items and prices")
        subtitle.font = .textStyle(.subheadline)
        subtitle.textColor = .secondaryLabel
        for label in [title, subtitle] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        let headerText = UIStackView(arrangedSubviews: [title, subtitle])
        headerText.axis = .vertical
        headerText.spacing = Spacing.xxSmall
        headerText.isAccessibilityElement = true
        headerText.accessibilityTraits = .header
        headerText.accessibilityLabel = "\(title.text ?? ""), \(subtitle.text ?? "")"

        let notice = UIInlineBanner(
            message: String(localized: "Automatically matched from public X posts. Check the confidence and space before relying on it."),
            icon: "exclamationmark.triangle.fill",
            tone: .warning
        )
        notice.accessibilityIdentifier = "shinagaki-match-notice"

        cards.axis = .vertical
        cards.alignment = .fill
        cards.spacing = Spacing.large

        let column = UIStackView(arrangedSubviews: [headerText, notice, cards])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.medium
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        accessibilityIdentifier = "circle-shinagaki-section"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(posts: [CatalogShinagakiPost], itemLists: [String: ShinagakiItemList], plan: CircleItemPlan? = nil) {
        if posts != self.posts {
            self.posts = posts
            cards.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for post in posts {
                let card = ShinagakiPostCardView(post: post)
                card.present = { [weak self] in self?.present($0) }
                card.onShowConfidence = { [weak self] in self?.onShowConfidence($0) }
                card.wrapEnvironment = { [weak self] in self?.wrapEnvironment($0) ?? $0 }
                cards.addArrangedSubview(card)
            }
        }
        // A list can arrive after its card; the card then keeps its images.
        for case let card as ShinagakiPostCardView in cards.arrangedSubviews {
            card.update(itemList: itemLists[card.post.id], plan: plan)
        }
    }
}

// MARK: - Post card

/// One item list post: the author and the match confidence, the images, the
/// items read from them, the text, and the date with a link to the post.
@MainActor
private final class ShinagakiPostCardView: UICardView {
    var present: (UIViewController) -> Void = { _ in }
    var onShowConfidence: (CatalogShinagakiPost) -> Void = { _ in }
    var wrapEnvironment: (AnyView) -> AnyView = { $0 }

    let post: CatalogShinagakiPost
    private let column: UIStackView
    /// Where the item list goes in `column`: under the images. Nil without
    /// images: a price never shows without the picture it is from.
    private var itemListIndex: Int?
    private var itemList: ShinagakiItemList?
    private var itemListView: CircleItemListView?

    init(post: CatalogShinagakiPost) {
        self.post = post
        column = UIStackView()
        super.init(frame: .zero)

        let author = CircleXProfileCardView(chrome: false)
        let profileURL = post.authorProfileURL ?? post.postURL
        author.update(
            profile: CircleXProfile(
                url: profileURL,
                displayName: post.authorName.nonBlank ?? "@\(post.authorHandle)",
                handle: post.authorHandle,
                avatarURL: post.authorProfileImageURL
            ),
            prefersHandle: false
        )
        author.onOpen = { UIApplication.shared.open($0) }
        let confidence = ShinagakiConfidenceButton(post: post)
        confidence.addAction(UIAction { [weak self] _ in self?.showConfidence() }, for: .touchUpInside)
        let top = UIView()
        for view in [author, confidence] {
            view.translatesAutoresizingMaskIntoConstraints = false
            top.addSubview(view)
        }
        NSLayoutConstraint.activate([
            author.topAnchor.constraint(equalTo: top.topAnchor),
            author.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            author.bottomAnchor.constraint(lessThanOrEqualTo: top.bottomAnchor),
            confidence.leadingAnchor.constraint(equalTo: author.trailingAnchor, constant: Spacing.xSmall),
            confidence.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            confidence.topAnchor.constraint(equalTo: top.topAnchor),
            confidence.bottomAnchor.constraint(lessThanOrEqualTo: top.bottomAnchor),
            // Each keeps its own height, top-aligned; the row is as tall as
            // the taller.
            top.heightAnchor.constraint(equalToConstant: 0).withPriority(.fittingSizeLevel),
        ])

        var rows: [UIView] = [top]
        let media = post.media.filter { $0.kind != .video || $0.previewURL != nil }
        if !media.isEmpty {
            let gallery = ShinagakiGalleryView(
                pages: ShinagakiLightboxPage.pages(
                    postID: post.id,
                    media: media,
                    accessibilityLabel: String(localized: "Item list image by \(post.authorHandle)")
                )
            )
            gallery.onOpen = { [weak self] presentation in self?.showLightbox(presentation) }
            rows.append(gallery)
            itemListIndex = rows.count
        }
        rows.append(ShinagakiExpandableText(text: post.text, postID: post.id))
        let link = UITertiaryLinkButton(title: String(localized: "Open item list on X"), icon: "arrow.up.right")
        link.accessibilityHint = String(localized: "Opens the original public post")
        link.accessibilityIdentifier = "circle-shinagaki-post-\(post.id)"
        let postURL = post.postURL
        link.addAction(UIAction { _ in UIApplication.shared.open(postURL) }, for: .touchUpInside)
        rows.append(ShinagakiPostFooter(date: post.createdAt, link: link))

        rows.forEach(column.addArrangedSubview)
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.medium
        setContent(column)
    }

    /// Shows the items read from the images, or nothing. A list that changes
    /// above the visible part of the page does not move what is visible.
    func update(itemList: ShinagakiItemList?, plan: CircleItemPlan?) {
        // Keep the expansion state and gallery when only the plan changes.
        defer { itemListView?.update(plan: plan) }
        guard let itemListIndex, itemList != self.itemList else { return }
        self.itemList = itemList
        let follower = column.arrangedSubviews[itemListIndex + (itemListView == nil ? 0 : 1)]
        if window != nil, let scrollView = enclosingScrollView {
            scrollView.layoutIfNeeded()
            let visibleTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
            if follower.convert(CGPoint.zero, to: scrollView).y < visibleTop {
                scrollView.keepInPlace(follower) { replaceItemListView(at: itemListIndex) }
                return
            }
        }
        replaceItemListView(at: itemListIndex)
    }

    private func replaceItemListView(at itemListIndex: Int) {
        itemListView?.removeFromSuperview()
        itemListView = itemList.map { CircleItemListView(list: $0, postID: post.id) }
        if let itemListView { column.insertArrangedSubview(itemListView, at: itemListIndex) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func showConfidence() {
        onShowConfidence(post)
    }

    private func showLightbox(_ presentation: ShinagakiLightboxPresentation) {
        let lightbox = UIHostingController(rootView: wrapEnvironment(AnyView(
            ShinagakiLightbox(presentation: presentation)
                .dismissesOnDownwardDrag()
                .trackPage(.menu, .fullscreen, hosted: true)
        )))
        lightbox.modalPresentationStyle = .overFullScreen
        lightbox.view.backgroundColor = .clear
        present(lightbox)
    }
}

// MARK: - Attendance post

/// A post that says the circle attends, for a circle without an item list:
/// the author and the match confidence, that the match is automatic, the
/// text, and the date with a link to the post.
@MainActor
final class CircleAttendancePostSection: UICardSection {
    private let source = UILabel()
    private let column = UIStackView()
    private var post: CatalogAttendanceClaim?

    init() {
        super.init(title: String(localized: "Attendance report"))
        source.font = .textStyle(.footnote)
        source.adjustsFontForContentSizeCategory = true
        source.textColor = .secondaryLabel
        source.numberOfLines = 0
        source.accessibilityIdentifier = "circle-attendance-post-source"
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.medium
        card.setContent(column)
        accessibilityIdentifier = "circle-attendance-post"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ post: CatalogAttendanceClaim) {
        guard post != self.post else { return }
        self.post = post
        source.text = [
            "@\(post.authorHandle) · \(String(localized: post.confidence.title))",
            String(localized: "Automatically matched from public X posts. Check the confidence and space before relying on it."),
        ].joined(separator: "\n")
        let link = UITertiaryLinkButton(title: String(localized: "Open post on X"), icon: "arrow.up.right")
        link.accessibilityHint = String(localized: "Opens the original public post")
        link.accessibilityIdentifier = "circle-attendance-post-link"
        let postURL = post.postURL
        link.addAction(UIAction { _ in UIApplication.shared.open(postURL) }, for: .touchUpInside)
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in [
            source,
            ShinagakiExpandableText(text: post.text, postID: post.id),
            ShinagakiPostFooter(date: post.createdAt, link: link),
        ] {
            column.addArrangedSubview(row)
        }
    }
}

// MARK: - Confidence

/// Three 14 × 4 pt lights, for the post, the placement and the lower of
/// the two, on a small tile in a 44 pt target.
@MainActor
private final class ShinagakiConfidenceButton: UIControl {
    init(post: CatalogShinagakiPost) {
        super.init(frame: .zero)
        let overall = post.overallConfidence
        let tile = UIView()
        tile.backgroundColor = .tertiarySystemFill
        tile.layer.cornerRadius = Radius.small
        tile.layer.cornerCurve = .continuous
        tile.isUserInteractionEnabled = false
        let lights = UIStackView(arrangedSubviews: [post.postConfidence, post.placementConfidence, overall].map { confidence in
            let light = UIView()
            light.backgroundColor = confidence.indicatorUIColor
            light.layer.cornerRadius = 2
            light.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                light.widthAnchor.constraint(equalToConstant: 14),
                light.heightAnchor.constraint(equalToConstant: 4),
            ])
            return light
        })
        lights.axis = .vertical
        lights.spacing = Spacing.xxSmall
        for view in [tile, lights] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(tile)
        tile.addSubview(lights)
        NSLayoutConstraint.activate([
            lights.topAnchor.constraint(equalTo: tile.topAnchor, constant: 6),
            lights.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -6),
            lights.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 6),
            lights.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -6),
            tile.centerXAnchor.constraint(equalTo: centerXAnchor),
            tile.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalToConstant: HitArea.minimum),
            heightAnchor.constraint(equalToConstant: HitArea.minimum),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Match confidence")
        accessibilityValue = [
            "\(String(localized: "Post confidence")): \(String(localized: post.postConfidence.title))",
            "\(String(localized: "Placement confidence")): \(String(localized: post.placementConfidence.title))",
            "\(String(localized: "Overall confidence")): \(String(localized: overall.title))",
        ].joined(separator: ", ")
        accessibilityHint = String(localized: "Shows what each confidence indicator means")
        accessibilityIdentifier = "shinagaki-confidence-indicator-\(post.id)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

extension CatalogConfidence {
    var indicatorUIColor: UIColor {
        switch self {
        case .high: .systemGreen
        case .medium: .systemOrange
        case .low: .systemRed
        case .unmatched: .systemGray
        }
    }
}

// MARK: - Gallery

/// The post's images, one page wide each, 12 pt apart, snapping page by
/// page. Its height is the first image's at the full width; each image fits
/// inside its page, top-aligned and centered.
@MainActor
private final class ShinagakiGalleryView: UIView, UIScrollViewDelegate {
    var onOpen: (ShinagakiLightboxPresentation) -> Void = { _ in }

    private let pages: [ShinagakiLightboxPage]
    private let scroll = UIScrollView()
    private var tiles: [ShinagakiImageTile] = []
    private var galleryHeightConstraint: NSLayoutConstraint!

    init(pages: [ShinagakiLightboxPage]) {
        self.pages = pages
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = pages.count > 1
        scroll.decelerationRate = .fast
        scroll.delegate = self
        scroll.clipsToBounds = false
        clipsToBounds = true
        scroll.accessibilityIdentifier = "shinagaki-media-gallery"
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        galleryHeightConstraint = heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            galleryHeightConstraint,
        ])
        tiles = pages.map { page in
            let tile = ShinagakiImageTile(page: page)
            tile.onLoad = { [weak self] in self?.setNeedsLayout() }
            tile.onOpen = { [weak self] image in self?.open(page: page, image: image) }
            scroll.addSubview(tile)
            return tile
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var pageWidth: CGFloat { bounds.width }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = pageWidth
        guard width > 0 else { return }
        let first = ShinagakiArtworkLayout.previewAspectRatio(for: tiles.first?.imageSize ?? .zero)
        // On the pixel grid, as SwiftUI places it; not whole points.
        let scale = max(1, traitCollection.displayScale)
        let galleryHeight = (width / first * scale).rounded() / scale
        if abs(galleryHeightConstraint.constant - galleryHeight) > 0.5 {
            galleryHeightConstraint.constant = galleryHeight
        }
        for (index, tile) in tiles.enumerated() {
            let aspect = ShinagakiArtworkLayout.previewAspectRatio(for: tile.imageSize)
            var size = CGSize(width: width, height: width / aspect)
            if size.height > galleryHeight {
                size = CGSize(width: galleryHeight * aspect, height: galleryHeight)
            }
            let x = CGFloat(index) * (width + Spacing.medium) + (width - size.width) / 2
            tile.frame = CGRect(x: x, y: 0, width: size.width, height: size.height)
        }
        scroll.contentSize = CGSize(
            width: CGFloat(tiles.count) * width + CGFloat(max(0, tiles.count - 1)) * Spacing.medium,
            height: galleryHeight
        )
        loadVisibleTiles()
    }

    /// Loads the images on and next to the page in view, as a lazy stack
    /// creates them.
    private func loadVisibleTiles() {
        let stride = pageWidth + Spacing.medium
        guard stride > 0 else { return }
        let current = Int((scroll.contentOffset.x / stride).rounded())
        for index in max(0, current - 1)...min(tiles.count - 1, current + 1) {
            tiles[index].loadIfNeeded()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        loadVisibleTiles()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let stride = pageWidth + Spacing.medium
        guard stride > 0 else { return }
        let current = scrollView.contentOffset.x / stride
        var page = targetContentOffset.pointee.x / stride
        if velocity.x > 0 {
            page = max(page.rounded(.up), current.rounded(.up))
        } else if velocity.x < 0 {
            page = min(page.rounded(.down), current.rounded(.down))
        } else {
            page = page.rounded()
        }
        page = min(max(0, page), CGFloat(tiles.count - 1))
        targetContentOffset.pointee.x = page * stride
    }

    private func open(page: ShinagakiLightboxPage, image: UIImage) {
        let lightboxPages = pages.map { $0.id == page.id ? $0.withInitialImage(image) : $0 }
        if let presentation = ShinagakiLightboxPresentation(pages: lightboxPages, selectedPageID: page.id) {
            onOpen(presentation)
        }
    }
}

/// One image of the gallery: loading, failed, or the image with an
/// expand glyph that opens the viewer.
@MainActor
private final class ShinagakiImageTile: UIControl {
    var onLoad: () -> Void = {}
    var onOpen: (UIImage) -> Void = { _ in }

    private let page: ShinagakiLightboxPage
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let failure = UIStackView()
    private let expand = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let border = CAShapeLayer()
    private var task: Task<Void, Never>?
    private(set) var imageSize: CGSize = .zero

    init(page: ShinagakiLightboxPage) {
        self.page = page
        super.init(frame: .zero)
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = Radius.control
        layer.cornerCurve = .continuous
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)
        spinner.startAnimating()
        addSubview(spinner)

        let failureIcon = UIImageView(image: LucideIcon.uiImage(for: "photo.badge.exclamationmark"))
        failureIcon.tintColor = .secondaryLabel
        failureIcon.contentMode = .scaleAspectFit
        failureIcon.translatesAutoresizingMaskIntoConstraints = false
        failureIcon.widthAnchor.constraint(equalToConstant: 34).isActive = true
        failureIcon.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let failureText = UILabel()
        failureText.text = String(localized: "Image unavailable")
        failureText.font = .textStyle(.title2, weight: .bold)
        failureText.adjustsFontForContentSizeCategory = true
        failureText.textAlignment = .center
        failureText.numberOfLines = 0
        failure.addArrangedSubview(failureIcon)
        failure.addArrangedSubview(failureText)
        failure.axis = .vertical
        failure.alignment = .center
        failure.spacing = 10
        failure.isHidden = true
        failure.isUserInteractionEnabled = false
        addSubview(failure)

        let glyph = UIImageView(image: LucideIcon.uiImage(for: "arrow.up.left.and.arrow.down.right"))
        glyph.tintColor = .label
        glyph.contentMode = .scaleAspectFit
        glyph.translatesAutoresizingMaskIntoConstraints = false
        expand.contentView.addSubview(glyph)
        let glyphSize = LucideIcon.scaledDimension(
            IconSize.caption,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        )
        NSLayoutConstraint.activate([
            glyph.widthAnchor.constraint(equalToConstant: glyphSize),
            glyph.heightAnchor.constraint(equalToConstant: glyphSize),
            glyph.centerXAnchor.constraint(equalTo: expand.contentView.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: expand.contentView.centerYAnchor),
        ])
        expand.layer.cornerRadius = 16
        expand.clipsToBounds = true
        expand.isUserInteractionEnabled = false
        expand.isHidden = true
        addSubview(expand)

        border.fillColor = nil
        border.lineWidth = 0.5
        layer.addSublayer(border)

        isAccessibilityElement = false
        addAction(UIAction { [weak self] _ in
            guard let image = self?.imageView.image else { return }
            self?.onOpen(image)
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (tile: ShinagakiImageTile, _) in
            tile.setNeedsLayout()
        }
        if let image = page.image { show(image) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func loadIfNeeded() {
        guard task == nil, imageView.image == nil else { return }
        task = Task { [weak self, page] in
            let image = await page.loadImage { url in
                await RemoteImagePipeline.image(for: url, category: .shinagaki)
            }
            guard let self, !Task.isCancelled else { return }
            if let image {
                show(image)
            } else {
                spinner.stopAnimating()
                spinner.isHidden = true
                failure.isHidden = false
            }
        }
    }

    private func show(_ image: UIImage) {
        imageView.image = image
        imageSize = image.size
        spinner.stopAnimating()
        spinner.isHidden = true
        failure.isHidden = true
        expand.isHidden = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = page.accessibilityLabel
        accessibilityHint = String(localized: "Opens the image viewer")
        accessibilityIdentifier = "shinagaki-image-preview-\(page.id)"
        onLoad()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let fitted = failure.systemLayoutSizeFitting(
            CGSize(width: bounds.width - 32, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        failure.frame = CGRect(
            x: 16,
            y: (bounds.height - fitted.height) / 2,
            width: bounds.width - 32,
            height: fitted.height
        )
        expand.frame = CGRect(x: bounds.maxX - 32 - Spacing.small, y: bounds.maxY - 32 - Spacing.small, width: 32, height: 32)
        border.frame = bounds
        border.path = UIBezierPath(
            roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
            cornerRadius: Radius.control - 0.25
        ).cgPath
        border.strokeColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Text

/// The post's text, cut to four lines when it is long, with Show more /
/// Show less below it.
@MainActor
private final class ShinagakiExpandableText: UIView {
    private let label = UISelectableText()
    private let toggle = UITertiaryTextButton()
    private var isExpanded = false
    private let requiresExpansion: Bool

    init(text: String, postID: String) {
        requiresExpansion = text.count > 120
            || text.split(separator: "\n", omittingEmptySubsequences: false).count > 4
        super.init(frame: .zero)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        // A label's own line breaking; a fresh paragraph style has none and
        // breaks Japanese differently from `Text`.
        style.lineBreakStrategy = .standard
        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.textStyle(.body),
            .foregroundColor: UIColor.label,
            .paragraphStyle: style,
        ]
        // A Japanese post keeps Japanese glyphs and line breaks in every app
        // language. In Korean the system otherwise sets it in a Korean font
        // and breaks it early, inside a word (cominavi/cominavi#110).
        if JapaneseText.isLikely(text) {
            attributes[NSAttributedString.Key(kCTLanguageAttributeName as String)] = "ja"
        }
        label.attributedText = NSAttributedString(string: text, attributes: attributes)
        label.numberOfLines = requiresExpansion ? 4 : 0
        label.lineBreakMode = .byTruncatingTail
        label.accessibilityIdentifier = "shinagaki-post-text-\(postID)"

        toggle.accessibilityIdentifier = "shinagaki-post-expand-\(postID)"
        toggle.addAction(UIAction { [weak self] _ in self?.toggleExpansion() }, for: .touchUpInside)
        toggle.isHidden = !requiresExpansion
        updateToggleTitle()

        let column = UIStackView(arrangedSubviews: [label, toggle])
        column.axis = .vertical
        column.alignment = .leading
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func updateToggleTitle() {
        toggle.title = String(localized: isExpanded ? "Show less" : "Show more")
    }

    private func toggleExpansion() {
        isExpanded.toggle()
        updateToggleTitle()
        label.numberOfLines = isExpanded ? 0 : 4
        let container: UIView? = enclosingScrollView ?? superview
        if UIAccessibility.isReduceMotionEnabled {
            container?.layoutIfNeeded()
        } else {
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseOut) {
                container?.layoutIfNeeded()
            }
        }
    }
}

/// A `.tertiaryAction` text button: accent control-font text, 8 pt above
/// and below, at least 44 × 44 pt.
@MainActor
final class UITertiaryTextButton: UIControl {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = UIActionButton.controlFont
        label.adjustsFontForContentSizeCategory = true
        label.textColor = UIColor(named: "AccentColor") ?? .tintColor
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            widthAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            heightAnchor.constraint(equalTo: label.heightAnchor, constant: 2 * Spacing.small).withPriority(.defaultLow),
            widthAnchor.constraint(equalTo: label.widthAnchor).withPriority(.defaultLow),
        ])
        tintAdjustmentMode = .normal
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var title: String? {
        get { label.text }
        set {
            label.text = newValue
            accessibilityLabel = newValue
        }
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Footer

/// The post date and the link side by side, each on one line, or stacked
/// when they do not both fit on one line (large text sizes).
@MainActor
final class ShinagakiPostFooter: UIView {
    private let dateLabel = UILabel()
    private let link: UITertiaryLinkButton
    private var lastWidth: CGFloat = -1

    init(date: Date?, link: UITertiaryLinkButton) {
        self.link = link
        super.init(frame: .zero)
        if let date {
            dateLabel.text = date.formatted(CatalogDateFormatting.full(for: date))
        }
        dateLabel.isHidden = date == nil
        dateLabel.font = .textStyle(.footnote)
        dateLabel.adjustsFontForContentSizeCategory = true
        dateLabel.textColor = .secondaryLabel
        dateLabel.numberOfLines = 0
        addSubview(dateLabel)
        addSubview(link)
        link.translatesAutoresizingMaskIntoConstraints = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrangement(width: bounds.width).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let result = arrangement(width: bounds.width)
        dateLabel.frame = result.date
        link.frame = result.link
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func size(of view: UIView, width: CGFloat) -> CGSize {
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        // Up to a whole pixel: a title a fraction too narrow would wrap.
        let scale = max(1, traitCollection.displayScale)
        return CGSize(width: min((fitted.width * scale).rounded(.up) / scale, width), height: fitted.height)
    }

    private func arrangement(width: CGFloat) -> (date: CGRect, link: CGRect, height: CGFloat) {
        guard width > 0 else { return (.zero, .zero, 0) }
        let unlimited = CGFloat.greatestFiniteMagnitude
        let hasDate = !dateLabel.isHidden
        let dateIdeal = hasDate ? size(of: dateLabel, width: unlimited) : .zero
        let linkIdeal = size(of: link, width: unlimited)
        let rowFits = hasDate
            && !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            && dateIdeal.width + linkIdeal.width + 2 * Spacing.medium + Spacing.small <= width
        guard rowFits else {
            // A column: the date over the link, 4 pt apart.
            let date = hasDate ? size(of: dateLabel, width: width) : .zero
            let linkSize = size(of: link, width: width)
            let linkY = hasDate ? date.height + Spacing.xSmall : 0
            return (
                CGRect(x: 0, y: 0, width: min(date.width, width), height: date.height),
                CGRect(x: 0, y: linkY, width: min(linkSize.width, width), height: linkSize.height),
                linkY + linkSize.height
            )
        }
        // First baselines on one line.
        let linkBaseline = link.titleBaselineY(
            fitting: CGSize(width: linkIdeal.width, height: .greatestFiniteMagnitude)
        )
        let dateBaseline = dateLabel.font.ascender
        let shift = linkBaseline - dateBaseline
        let dateY = max(0, shift)
        let linkY = max(0, -shift)
        return (
            CGRect(origin: CGPoint(x: 0, y: dateY), size: dateIdeal),
            CGRect(origin: CGPoint(x: width - linkIdeal.width, y: linkY), size: linkIdeal),
            max(dateY + dateIdeal.height, linkY + linkIdeal.height)
        )
    }
}
