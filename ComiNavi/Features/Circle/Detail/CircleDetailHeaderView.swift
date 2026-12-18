import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// What the circle page's header shows. `CircleDetailView` computes it, as
/// it does for the SwiftUI header, and passes it on every update.
struct CircleDetailHeaderContent {
    var circleID: Int
    var displayName: String
    var penName: String?
    var favoriteColor: BookmarkColor?
    var spaceLabel: String?
    var address: ComiketSpaceAddress?
    var day: Int?
    var dayDateText: String?
    var hallGloss: String?
    var canOpenMap: Bool
    var isOpeningMap: Bool
}

/// The circle page's header in UIKit: the cut, the name and pen name beside
/// it, and the location card under them.
///
/// The layout:
/// - the cut beside the name, or above it once the name column would fall
///   under about 200 pt (accessibility sizes; xxLarge and up on iPhone);
/// - on iPad, the actions in the name column.
@MainActor
final class CircleDetailHeaderView: UIView {
    var onOpenMap: () -> Void = {}
    var onOpenLightbox: (UIImage, String) -> Void = { _, _ in }
    var onCopy: () -> Void = {}

    private let dataSource: CirclemsDataSource
    private var content: CircleDetailHeaderContent?

    private let rootStack = UIStackView()
    private let topStack = UIStackView()
    private let identityStack = UIStackView()
    private let identityColumn = UIStackView()
    private let artwork = CircleArtworkView()
    private let nameLabel = UILabel()
    private let penNameLabel = UILabel()
    private let locationCard = CircleLocationCardView()
    private var artworkWidth: NSLayoutConstraint!

    private let xProfileView: UIView
    private let linksView: UIView
    private let actionsView: UIView

    private var imageTask: Task<Void, Never>?
    private var loadedCircleID: Int?

    init(dataSource: CirclemsDataSource, xProfile: UIView, links: UIView, actions: UIView) {
        self.dataSource = dataSource
        xProfileView = xProfile
        linksView = links
        actionsView = actions
        super.init(frame: .zero)

        accessibilityIdentifier = "circle-detail-header"
        // SwiftUI keeps the accent while a menu or a dialog is up; UIKit
        // would dim every tint in the header to gray.
        tintAdjustmentMode = .normal

        rootStack.axis = .vertical
        rootStack.alignment = .fill
        rootStack.spacing = Spacing.large
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        topStack.spacing = Spacing.large

        identityStack.axis = .vertical
        identityStack.alignment = .fill
        identityStack.spacing = Spacing.small

        identityColumn.axis = .vertical
        identityColumn.alignment = .fill
        identityColumn.spacing = Spacing.large

        nameLabel.font = UIFont.textStyle(.title2, weight: .bold)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 0
        nameLabel.textColor = .label

        penNameLabel.font = UIFont.textStyle(.body, weight: .regular)
        penNameLabel.adjustsFontForContentSizeCategory = true
        penNameLabel.numberOfLines = 0
        penNameLabel.textColor = .secondaryLabel

        for view in [nameLabel, penNameLabel, xProfileView, linksView] {
            identityStack.addArrangedSubview(view)
        }

        artworkWidth = artwork.widthAnchor.constraint(equalToConstant: 154)
        artworkWidth.isActive = true
        artwork.onTap = { [weak self] in
            guard let self, let image = artwork.image, let content else { return }
            onOpenLightbox(image, String(localized: "Circle cut for \(content.displayName)"))
        }

        locationCard.onOpenMap = { [weak self] in self?.onOpenMap() }
        locationCard.onCopy = { [weak self] in self?.onCopy() }

        registerForTraitChanges(
            [UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]
        ) { (view: CircleDetailHeaderView, _) in
            view.arrange()
        }
        arrange()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ content: CircleDetailHeaderContent) {
        let previous = self.content
        self.content = content

        nameLabel.text = FullWidthLatin.folded(content.displayName)
        penNameLabel.text = content.penName.map(FullWidthLatin.folded)
        penNameLabel.isHidden = content.penName == nil
        artwork.favoriteColor = content.favoriteColor
        artwork.accessibilityName = content.displayName

        if let spaceLabel = content.spaceLabel {
            locationCard.isHidden = false
            locationCard.update(content, spaceLabel: spaceLabel)
        } else {
            locationCard.isHidden = true
        }

        if previous?.circleID != content.circleID || loadedCircleID == nil {
            loadImage(circleID: content.circleID)
        }
    }

    /// Whether the links row has anything; an empty island would still add
    /// a stack gap.
    func setIslandVisibility(xProfile: Bool, links: Bool) {
        xProfileView.isHidden = !xProfile
        linksView.isHidden = !links
    }

    private func loadImage(circleID: Int) {
        loadedCircleID = circleID
        imageTask?.cancel()
        artwork.state = .loading
        imageTask = Task { [weak self, dataSource] in
            let data = await dataSource.getCircleImage(circleId: circleID)
            // Decode the image and draw its backdrop here, not on the main
            // thread during the push.
            let artwork = await Task.detached(priority: .userInitiated) {
                CircleArtworkView.Artwork(data: data)
            }.value
            guard !Task.isCancelled, let self, loadedCircleID == circleID else { return }
            self.artwork.state = artwork.map { .loaded($0) } ?? .failed
        }
    }

    // MARK: Layout

    private var isRegularWidth: Bool { traitCollection.horizontalSizeClass == .regular }

    /// Stacks the cut above the name once the name column beside it would
    /// fall under about 200 pt, where the X handle starts to truncate.
    private var isStacked: Bool {
        let category = traitCollection.preferredContentSizeCategory
        if category.isAccessibilityCategory { return true }
        return !isRegularWidth && category >= .extraExtraLarge
    }

    private var showsActionsInIdentityColumn: Bool {
        isRegularWidth && !isStacked
    }

    /// iPad gets a larger cut. The iPhone cut stops growing at 1.1× so the
    /// name column keeps room for the X handle at larger text sizes.
    private var scaledArtworkWidth: CGFloat {
        let metrics = UIFontMetrics(forTextStyle: .title1)
        if isRegularWidth {
            return metrics.scaledValue(for: 230, compatibleWith: traitCollection)
        }
        return min(metrics.scaledValue(for: 154, compatibleWith: traitCollection), 154 * 1.1)
    }

    private func arrange() {
        for view in rootStack.arrangedSubviews + topStack.arrangedSubviews + identityColumn.arrangedSubviews {
            view.removeFromSuperview()
        }

        if isStacked {
            artworkWidth.constant = min(scaledArtworkWidth, 220)
            topStack.axis = .vertical
            topStack.alignment = .leading
            topStack.addArrangedSubview(artwork)
            topStack.addArrangedSubview(identityStack)
            identityStack.widthAnchor.constraint(equalTo: topStack.widthAnchor).isActive = true
        } else {
            artworkWidth.constant = scaledArtworkWidth
            topStack.axis = .horizontal
            topStack.alignment = .top
            topStack.addArrangedSubview(artwork)
            identityColumn.addArrangedSubview(identityStack)
            if showsActionsInIdentityColumn {
                identityColumn.addArrangedSubview(actionsView)
            }
            topStack.addArrangedSubview(identityColumn)
        }

        rootStack.addArrangedSubview(topStack)
        rootStack.addArrangedSubview(locationCard)
        if !showsActionsInIdentityColumn {
            rootStack.addArrangedSubview(actionsView)
        }
    }
}

// MARK: - Artwork

/// The circle cut: the whole image over a dimmed, blurred copy of itself,
/// a loading or failed placeholder, the hairline, and the favorite mark.
@MainActor
private final class CircleArtworkView: UIView {
    enum State {
        case loading
        case loaded(Artwork)
        case failed
    }

    /// The decoded image and its backdrop, made off the main thread.
    struct Artwork: @unchecked Sendable {
        let image: UIImage
        let backdrop: UIImage?

        nonisolated init?(data: Data?) {
            guard let data, let decoded = UIImage(data: data) else { return nil }
            image = decoded.preparingForDisplay() ?? decoded
            backdrop = CircleArtworkView.backdrop(for: image)
        }
    }

    var onTap: () -> Void = {}
    var accessibilityName = "" {
        didSet { updateAccessibility() }
    }

    var state: State = .loading {
        didSet { applyState() }
    }

    var favoriteColor: BookmarkColor? {
        didSet { setNeedsLayout() }
    }

    var image: UIImage? {
        if case .loaded(let artwork) = state { return artwork.image }
        return nil
    }

    private let backdrop = UIImageView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let failedIcon = UIImageView()
    private let favoriteMark = UIView()
    private let button = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = Radius.control
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true
        backgroundColor = .secondarySystemFill

        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        failedIcon.image = LucideIcon.uiImage(for: "photo.badge.exclamationmark")
        failedIcon.tintColor = .tertiaryLabel
        failedIcon.contentMode = .scaleAspectFit

        for view in [backdrop, imageView, spinner, failedIcon, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        favoriteMark.layer.shadowColor = UIColor.black.cgColor
        favoriteMark.layer.shadowOpacity = 0.12
        favoriteMark.layer.shadowRadius = 0.5
        favoriteMark.layer.shadowOffset = CGSize(width: 0, height: 0.5)
        favoriteMark.isUserInteractionEnabled = false
        favoriteMark.isAccessibilityElement = false
        addSubview(favoriteMark)

        let iconSize = LucideIcon.scaledDimension(
            IconSize.hero,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        )
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalTo: widthAnchor, multiplier: 256.0 / 180.0),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            failedIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            failedIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            failedIcon.widthAnchor.constraint(equalToConstant: iconSize),
            failedIcon.heightAnchor.constraint(equalToConstant: iconSize),
        ])

        button.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .primaryActionTriggered)
        button.accessibilityIdentifier = "circle-cover-lightbox-button"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CircleArtworkView, _) in
            view.updateBorder()
        }
        updateBorder()
        applyState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let favoriteColor, favoriteColor.isFavorite {
            favoriteMark.isHidden = false
            favoriteMark.backgroundColor = favoriteColor.uiColor
            favoriteMark.frame = CircleFavoriteMarkGeometry.rect(in: bounds.size)
            bringSubviewToFront(favoriteMark)
        } else {
            favoriteMark.isHidden = true
        }
    }

    private func updateBorder() {
        layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }

    private func applyState() {
        switch state {
        case .loading:
            backdrop.image = nil
            imageView.image = nil
            spinner.startAnimating()
            failedIcon.isHidden = true
            button.isHidden = true
        case .failed:
            backdrop.image = nil
            imageView.image = nil
            spinner.stopAnimating()
            failedIcon.isHidden = false
            button.isHidden = true
        case .loaded(let artwork):
            imageView.image = artwork.image
            backdrop.image = artwork.backdrop
            spinner.stopAnimating()
            failedIcon.isHidden = true
            button.isHidden = false
        }
        updateAccessibility()
    }

    private func updateAccessibility() {
        button.accessibilityLabel = String(localized: "Circle cut for \(accessibilityName)")
        button.accessibilityHint = String(localized: "Opens the image viewer")
    }

    // CIContext is thread-safe.
    private nonisolated(unsafe) static let ciContext = CIContext()

    /// The image grey, darker by 0.35 and blurred, as `FittedArtworkImage`
    /// draws it behind the fitted image.
    nonisolated static func backdrop(for image: UIImage) -> UIImage? {
        guard let input = CIImage(image: image) else { return nil }
        let color = CIFilter.colorControls()
        color.inputImage = input
        color.saturation = 0
        color.brightness = -0.35
        guard let toned = color.outputImage else { return nil }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = toned.clampedToExtent()
        // The SwiftUI blur radius is in points on a ~154 pt wide cut; the
        // image is in pixels, so scale it to the image's width.
        blur.radius = Float(12 * input.extent.width / 154)
        guard let blurred = blur.outputImage?.cropped(to: input.extent),
              let cgImage = ciContext.createCGImage(blurred, from: input.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Location card

/// The location card: the space code with the pin and the copy button on
/// its line, the day, the hall, the Japanese address, and "Show on map".
@MainActor
private final class CircleLocationCardView: UIView {
    var onOpenMap: () -> Void = {}
    var onCopy: () -> Void = {}

    private let pin = UIImageView()
    private let column = UIStackView()
    private let spaceLabel = UILabel()
    private let dayLabel = UILabel()
    private let hallLabel = UILabel()
    private let addressBlock = UIStackView()
    private let addressCaption = UILabel()
    private let addressLabel = UILabel()
    private let mapButton = PressableButton()
    private let mapTitle = UILabel()
    private let mapSpinner = UIActivityIndicatorView(style: .medium)
    private let copyButton = PressableButton()
    private var copyGeneration = 0
    private var copied = false
    private var address: ComiketSpaceAddress?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = Radius.card
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        accessibilityContainerType = .semanticGroup

        let accent = UIColor(named: "AccentColor") ?? tintColor!
        let iconScale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        let rowIcon = LucideIcon.scaledDimension(IconSize.row, scale: iconScale)

        pin.image = LucideIcon.uiImage(for: "mappin.and.ellipse")
        pin.tintColor = accent
        pin.contentMode = .scaleAspectFit
        pin.isAccessibilityElement = false
        pin.accessibilityElementsHidden = true

        spaceLabel.font = .textStyle(.headline, weight: .semibold, monospacedDigits: true)
        spaceLabel.textColor = .label
        spaceLabel.accessibilityIdentifier = "circle-location-venue"

        for label in [dayLabel, hallLabel, addressCaption] {
            label.font = UIFont.textStyle(.footnote, weight: .regular)
            label.textColor = .secondaryLabel
        }
        dayLabel.accessibilityIdentifier = "circle-location-day"
        addressCaption.text = String(localized: "Japanese address (for staff and signs)")
        for label in [spaceLabel, dayLabel, hallLabel, addressCaption, addressLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        applySpaceLineLimit()

        addressBlock.axis = .vertical
        addressBlock.alignment = .fill
        addressBlock.spacing = Spacing.xxSmall
        addressBlock.addArrangedSubview(addressCaption)
        addressBlock.addArrangedSubview(addressLabel)
        addressBlock.isAccessibilityElement = true
        addressBlock.accessibilityTraits = .staticText
        addressBlock.accessibilityIdentifier = "circle-location-japanese-address"
        // The block's top padding: an empty view of Spacing.xSmall above it.
        let addressSpacer = UIView()
        addressSpacer.heightAnchor.constraint(equalToConstant: Spacing.xSmall).isActive = true

        mapButton.tintColor = accent
        // A label of its own rather than the button's title: the title label
        // sat 1 pt lower than the SwiftUI text in the same 44 pt frame.
        mapTitle.numberOfLines = 0
        mapTitle.isAccessibilityElement = false
        mapTitle.translatesAutoresizingMaskIntoConstraints = false
        mapButton.addSubview(mapTitle)
        NSLayoutConstraint.activate([
            mapTitle.leadingAnchor.constraint(equalTo: mapButton.leadingAnchor),
            mapTitle.trailingAnchor.constraint(lessThanOrEqualTo: mapButton.trailingAnchor),
            mapTitle.centerYAnchor.constraint(equalTo: mapButton.centerYAnchor),
            mapTitle.topAnchor.constraint(greaterThanOrEqualTo: mapButton.topAnchor, constant: Spacing.small),
            mapTitle.bottomAnchor.constraint(lessThanOrEqualTo: mapButton.bottomAnchor, constant: -Spacing.small),
        ])
        mapButton.accessibilityHint = String(localized: "Shows this circle on the map")
        mapButton.accessibilityIdentifier = "circle-location-map-button"
        mapButton.addAction(UIAction { [weak self] _ in self?.onOpenMap() }, for: .primaryActionTriggered)
        mapButton.heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum).isActive = true
        mapSpinner.translatesAutoresizingMaskIntoConstraints = false
        mapButton.addSubview(mapSpinner)

        copyButton.accessibilityLabel = String(localized: "Copy circle location")
        copyButton.accessibilityHint = String(localized: "Copies the Japanese address for staff and signs")
        copyButton.accessibilityIdentifier = "circle-location-copy-button"
        copyButton.imageView?.contentMode = .scaleAspectFit
        copyButton.addAction(UIAction { [weak self] _ in self?.copyAddress() }, for: .primaryActionTriggered)

        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.xxSmall
        for view in [spaceLabel, dayLabel, hallLabel, addressSpacer, addressBlock, mapButton] {
            column.addArrangedSubview(view)
        }
        column.setCustomSpacing(0, after: hallLabel)
        column.setCustomSpacing(Spacing.xxSmall, after: addressSpacer)
        addressSpacerView = addressSpacer

        for view in [pin, column, copyButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let padding = Spacing.cardPadding
        let copyWidth = copyButton.widthAnchor.constraint(equalToConstant: HitArea.minimum)
        copyButtonWidth = copyWidth
        NSLayoutConstraint.activate([
            pin.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            pin.widthAnchor.constraint(equalToConstant: rowIcon),
            pin.heightAnchor.constraint(equalToConstant: rowIcon),
            pin.centerYAnchor.constraint(equalTo: spaceLabel.centerYAnchor),
            column.leadingAnchor.constraint(equalTo: pin.trailingAnchor, constant: Spacing.iconToText),
            // The pin and the copy button are centered on the space code's
            // line; the taller of them sets the top, as in an HStack.
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padding),
            pin.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padding),
            copyButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padding),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
            copyButton.leadingAnchor.constraint(equalTo: column.trailingAnchor, constant: Spacing.iconToText),
            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            copyButton.centerYAnchor.constraint(equalTo: spaceLabel.centerYAnchor),
            copyWidth,
            copyButton.heightAnchor.constraint(equalToConstant: HitArea.minimum),
            mapSpinner.centerYAnchor.constraint(equalTo: mapButton.centerYAnchor),
        ])
        let snug = column.topAnchor.constraint(equalTo: topAnchor, constant: padding)
        snug.priority = .defaultLow
        snug.isActive = true
        mapSpinnerLeading = mapSpinner.leadingAnchor.constraint(equalTo: mapButton.leadingAnchor)
        mapSpinnerLeading.isActive = true
        // Keeps the card at least as tall as the pin and copy button rows.
        heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum).isActive = true

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CircleLocationCardView, _) in
            view.updateBorder()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: CircleLocationCardView, _) in
            view.applySpaceLineLimit()
        }
        updateBorder()
    }

    /// One line, except at accessibility sizes: there one line between the
    /// pin and the copy button held "West …" and lost the space code.
    private func applySpaceLineLimit() {
        spaceLabel.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 1
    }

    private var addressSpacerView: UIView!
    private var copyButtonWidth: NSLayoutConstraint!
    private var mapSpinnerLeading: NSLayoutConstraint!

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var isJapaneseLocale: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("ja") == true
    }

    func update(_ content: CircleDetailHeaderContent, spaceLabel label: String) {
        address = content.address
        let spaceText = content.address?.formatted(.short) ?? label
        spaceLabel.text = NonBreaking.unit(spaceText)
        spaceLabel.accessibilityLabel = spaceText

        if let day = content.address?.day ?? content.day {
            dayLabel.isHidden = false
            if let dayDateText = content.dayDateText {
                dayLabel.text = String(localized: "Day \(day) · \(NonBreaking.spaces(dayDateText))")
            } else {
                dayLabel.text = String(localized: "Day \(day)")
            }
        } else {
            dayLabel.isHidden = true
        }

        hallLabel.text = content.hallGloss.map(NonBreaking.spaces)
        hallLabel.isHidden = content.hallGloss == nil

        if let address = content.address {
            addressBlock.isHidden = false
            addressSpacerView.isHidden = false
            addressCaption.isHidden = isJapaneseLocale
            addressLabel.text = address.venueLocationText
                .split(separator: " ")
                .map { NonBreaking.unit(String($0)) }
                .joined(separator: " ")
            addressLabel.font = isJapaneseLocale
                ? UIFont.textStyle(.footnote, weight: .regular)
                : UIFont.textStyle(.subheadline, weight: .regular)
            addressLabel.textColor = isJapaneseLocale ? .secondaryLabel : .label
            addressBlock.accessibilityLabel = [
                isJapaneseLocale ? nil : addressCaption.text,
                address.venueLocationText,
            ].compactMap(\.self).joined(separator: ", ")
            copyButton.isHidden = false
            copyButtonWidth.constant = HitArea.minimum
        } else {
            addressBlock.isHidden = true
            addressSpacerView.isHidden = true
            copyButton.isHidden = true
            copyButtonWidth.constant = 0
        }

        mapButton.isHidden = !content.canOpenMap
        updateMapButton(isOpening: content.isOpeningMap)
        updateCopyButton()
    }

    private func updateMapButton(isOpening: Bool) {
        let font = UIFont.textStyle(.subheadline, weight: .semibold)
        let accent = mapButton.tintColor ?? .tintColor
        let title = NSMutableAttributedString(
            string: String(localized: "Show on map"),
            attributes: [.font: font, .foregroundColor: accent]
        )
        if !isOpening {
            // The chevron is in the text run, so at accessibility sizes it
            // wraps with "map" instead of taking its own column.
            let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
            let dimension = LucideIcon.scaledDimension(IconSize.caption, scale: scale)
            if let glyph = LucideIcon.uiImage(for: "chevron.forward")?.withTintColor(accent) {
                let attachment = NSTextAttachment(image: glyph)
                attachment.bounds = CGRect(x: 0, y: 0, width: dimension, height: dimension)
                title.append(NSAttributedString(string: "\u{00A0}", attributes: [.font: font]))
                title.append(NSAttributedString(attachment: attachment))
            }
        }
        mapTitle.attributedText = title
        mapButton.accessibilityLabel = String(localized: "Show on map")
        mapButton.isEnabled = !isOpening
        if isOpening {
            mapSpinner.startAnimating()
            mapSpinnerLeading.constant = title.size().width + Spacing.xSmall
        } else {
            mapSpinner.stopAnimating()
        }
    }

    private func updateCopyButton() {
        let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        let dimension = LucideIcon.scaledDimension(IconSize.row, scale: scale)
        copyButton.setImage(Self.icon(copied ? "checkmark" : "doc.on.doc", dimension: dimension), for: .normal)
        copyButton.tintColor = copied ? .systemGreen : (UIColor(named: "AccentColor") ?? tintColor)
        copyButton.accessibilityValue = copied ? String(localized: "Copied") : nil
    }

    /// The drawn icons, by name and size: every update of the card sets the
    /// icon, and drawing it each time cost a few ms per push.
    private static var icons: [String: UIImage] = [:]

    private static func icon(_ name: String, dimension: CGFloat) -> UIImage? {
        let key = "\(name)@\(dimension)"
        if let icon = icons[key] { return icon }
        let icon = LucideIcon.uiImage(for: name)?.resized(to: CGSize(width: dimension, height: dimension))
        icons[key] = icon
        return icon
    }

    private func copyAddress() {
        guard let address else { return }
        UIPasteboard.general.string = address.canonicalText
        copied = true
        copyGeneration += 1
        UIView.transition(with: copyButton, duration: 0.2, options: .transitionCrossDissolve) {
            self.updateCopyButton()
        }
        onCopy()
        let generation = copyGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, copyGeneration == generation else { return }
            copied = false
            UIView.transition(with: copyButton, duration: 0.2, options: .transitionCrossDissolve) {
                self.updateCopyButton()
            }
        }
    }

    private func updateBorder() {
        layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }
}

/// A button that dims to 0.7 while pressed and to 0.45 when disabled, as
/// `ActionButtonStyle` draws it.
private final class PressableButton: UIButton {
    override var isHighlighted: Bool {
        didSet { updateAlpha() }
    }

    override var isEnabled: Bool {
        didSet { updateAlpha() }
    }

    private func updateAlpha() {
        let target: CGFloat = isEnabled ? (isHighlighted ? 0.7 : 1) : 0.45
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.alpha = target
        }
    }
}

private extension UIImage {
    func resized(to size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysTemplate)
    }
}

extension UIColor {
    /// `Color.hairline` in UIKit: the separator color at 0.24 of its own
    /// opacity (SwiftUI's `.opacity` multiplies, `withAlphaComponent` would
    /// replace it).
    static let hairline = UIColor { traits in
        let separator = UIColor.separator.resolvedColor(with: traits)
        var alpha: CGFloat = 0
        separator.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return separator.withAlphaComponent(alpha * 0.24)
    }
}
