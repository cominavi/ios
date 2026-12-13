import UIKit

/// The cards at the top of the Map screen's trailing column in UIKit
/// (`MapTrailingCallouts`): the genre legend, the facility callout and the
/// callouts of the base map facilities and of the event layer features.
/// Each is at most `ReadableWidth.floatingCard` wide, on a glass panel.

// MARK: - Card

/// A glass panel at most `ReadableWidth.floatingCard` wide that takes as
/// much of that as the column gives it, as `.frame(maxWidth:)` around
/// wrapping text does. The content goes in `contentView`.
@MainActor
class MapCalloutCard: UIView {
    let contentView = UIView()
    private let surface = MapChromeSurfaceView(shape: .panel)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        // The content sits in the glass's content view, which resolves its
        // colors as SwiftUI's glass does; the surface passes its touches on.
        surface.isUserInteractionEnabled = true
        surface.clipsToBounds = true
        contentView.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(contentView)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.floatingCard),
            widthAnchor.constraint(equalToConstant: ReadableWidth.floatingCard).withPriority(.defaultHigh),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// A 44 pt close button with a 14 pt secondary xmark, as on the callouts.
@MainActor
final class MapCalloutCloseButton: UIControl {
    private let glyph = UIImageView(image: LucideIcon.uiImage(for: "xmark"))
    private var glyphSize: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        glyph.tintColor = .secondaryLabel
        glyph.contentMode = .scaleAspectFit
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)
        glyphSize = [
            glyph.widthAnchor.constraint(equalToConstant: IconSize.caption),
            glyph.heightAnchor.constraint(equalToConstant: IconSize.caption),
        ]
        NSLayoutConstraint.activate(glyphSize + [
            widthAnchor.constraint(equalToConstant: HitArea.minimum),
            heightAnchor.constraint(equalToConstant: HitArea.minimum),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Close")
        updateGlyphSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateGlyphSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { glyph.alpha = isHighlighted ? 0.5 : 1 }
    }

    private func updateGlyphSize() {
        let side = LucideIcon.scaledDimension(
            IconSize.caption,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
        )
        glyphSize.forEach { $0.constant = side }
    }
}

private func wrappingLabel(_ font: UIFont, color: UIColor) -> UILabel {
    let label = UILabel()
    label.font = font
    label.adjustsFontForContentSizeCategory = true
    label.textColor = color
    label.numberOfLines = 0
    return label
}

private func separator() -> UIView {
    let line = UIView()
    line.backgroundColor = .separator
    line.translatesAutoresizingMaskIntoConstraints = false
    line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
    return line
}

// MARK: - Facility

/// A tapped facility on the raster map: its glyph, name and summary, and a
/// close button (`MapFacilityCallout`).
@MainActor
final class MapFacilityCalloutView: MapCalloutCard {
    var onClose: () -> Void = {}

    private let icon = UIImageView()
    private let name = wrappingLabel(UIActionButton.controlFont, color: .label)
    private let summary = wrappingLabel(.preferredFont(forTextStyle: .footnote), color: .secondaryLabel)
    private let text = UIStackView()
    private let close = MapCalloutCloseButton()

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.contentMode = .scaleAspectFit
        icon.tintColor = .label
        icon.isAccessibilityElement = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        text.axis = .vertical
        text.spacing = Spacing.xxSmall
        text.alignment = .leading
        text.addArrangedSubview(name)
        text.addArrangedSubview(summary)
        text.isAccessibilityElement = true
        text.accessibilityTraits = .staticText
        text.accessibilityIdentifier = "map-facility-callout"
        close.accessibilityIdentifier = "map-facility-callout-close"
        close.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [icon, text, close])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Spacing.medium
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: IconSize.row),
            icon.heightAnchor.constraint(equalToConstant: IconSize.row),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.small),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.small),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.large),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    func update(_ facility: BigSightFacilityLocation) {
        icon.image = facility.kind.icon.assetName.flatMap { UIImage(named: $0)?.withRenderingMode(.alwaysTemplate) }
        icon.isHidden = icon.image == nil
        name.text = facility.name
        summary.text = facility.summary
        text.accessibilityLabel = [facility.name, facility.summary].joined(separator: ", ")
    }
}

// MARK: - Event feature

/// The detail of the tapped event layer features or base map facilities
/// (`MapEventFeatureCallout`): what each is, its tickets and time, and its
/// official source, which opens in the browser. A long detail scrolls
/// inside `maxHeight`, so the close button stays in view.
@MainActor
final class MapEventFeatureCalloutView: MapCalloutCard {
    var onClose: () -> Void = {}
    /// The space between the top panel and the controls under the callout.
    var maxHeight: CGFloat? {
        didSet { if maxHeight != oldValue { setNeedsLayout() } }
    }

    private let scroll = UIScrollView()
    private let list = UIStackView()
    private let close = MapCalloutCloseButton()
    private var scrollHeight: NSLayoutConstraint!
    private var details: [EventLayerFeatureDetail] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        list.axis = .vertical
        list.spacing = Spacing.small
        list.alignment = .fill
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(list)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        scroll.isAccessibilityElement = false
        scroll.accessibilityIdentifier = "map-event-feature-callout"
        close.accessibilityIdentifier = "map-event-feature-callout-close"
        close.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scroll)
        contentView.addSubview(close)
        scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            scrollHeight,
            scroll.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.small),
            scroll.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.small),
            scroll.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.large),
            close.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: Spacing.medium),
            close.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            close.topAnchor.constraint(equalTo: scroll.topAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
    }

    func update(_ details: [EventLayerFeatureDetail]) {
        guard details != self.details else { return }
        self.details = details
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, detail) in details.enumerated() {
            if index > 0 { list.addArrangedSubview(separator()) }
            list.addArrangedSubview(MapFeatureDetailView(detail: detail))
        }
        // The event features of one callout come from one layer, so the
        // statement shows once, under their sources.
        if let information = details.lazy.compactMap(\.information).first {
            let label = wrappingLabel(.preferredFont(forTextStyle: .caption1), color: .label)
            label.text = information
            label.accessibilityIdentifier = "map-event-feature-information"
            list.addArrangedSubview(label)
        }
        scroll.contentOffset = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // As tall as the details, and no taller than `maxHeight`; longer
        // details scroll.
        list.layoutIfNeeded()
        let content = list.systemLayoutSizeFitting(
            CGSize(width: scroll.bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let available = maxHeight.map { $0 - 2 * Spacing.small } ?? .greatestFiniteMagnitude
        let height = min(content, available)
        scroll.isScrollEnabled = content > available
        if abs(scrollHeight.constant - height) > 0.5 {
            scrollHeight.constant = height
            super.layoutSubviews()
        }
    }
}

/// One feature of the event callout (`FeatureDetail`).
@MainActor
private final class MapFeatureDetailView: UIStackView {
    private let sourceURL: URL?

    init(detail: EventLayerFeatureDetail) {
        sourceURL = detail.sourceURL
        super.init(frame: .zero)
        axis = .vertical
        alignment = .leading
        spacing = Spacing.xxSmall
        let meta = UIFont.preferredFont(forTextStyle: .footnote)
        let caption = UIFont.preferredFont(forTextStyle: .caption1)

        let kind = wrappingLabel(meta, color: .secondaryLabel)
        kind.text = detail.kind
        addArrangedSubview(kind)
        let title = wrappingLabel(UIActionButton.controlFont, color: .label)
        title.text = detail.title
        addArrangedSubview(title)
        for ticket in detail.tickets {
            let label = wrappingLabel(meta, color: .label)
            label.text = ticket
            addArrangedSubview(label)
        }
        if let when = detail.when {
            let label = wrappingLabel(meta, color: .label)
            label.text = when
            addArrangedSubview(label)
        }

        let source = UIStackView()
        source.axis = .vertical
        source.alignment = .leading
        source.spacing = Spacing.xxSmall
        let sourceText = String(
            localized: "Source: \(detail.source)",
            comment: "On the event map: the official source of a feature, e.g. Source: comiket.co.jp, p. 18"
        )
        if detail.sourceURL != nil {
            let link = UIButton(type: .system)
            var configuration = UIButton.Configuration.plain()
            configuration.contentInsets = .zero
            configuration.titleLineBreakMode = .byWordWrapping
            configuration.attributedTitle = AttributedString(
                sourceText,
                attributes: AttributeContainer([
                    .font: meta,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ])
            )
            configuration.titleAlignment = .leading
            // A SwiftUI `Link` takes the accent color.
            configuration.baseForegroundColor = UIColor(named: "AccentColor") ?? .tintColor
            link.configuration = configuration
            link.tintAdjustmentMode = .normal
            link.contentHorizontalAlignment = .leading
            link.tintColor = UIColor(named: "AccentColor") ?? .tintColor
            link.accessibilityTraits = .link
            link.accessibilityIdentifier = "map-event-feature-source"
            link.addAction(UIAction { [weak self] _ in self?.openSource() }, for: .touchUpInside)
            source.addArrangedSubview(link)
        } else {
            let label = wrappingLabel(meta, color: .secondaryLabel)
            label.text = sourceText
            source.addArrangedSubview(label)
        }
        if let note = detail.sourceNote {
            let label = wrappingLabel(caption, color: .secondaryLabel)
            label.numberOfLines = 3
            label.text = note
            source.addArrangedSubview(label)
        }
        let checked = wrappingLabel(caption, color: .secondaryLabel)
        checked.text = String(
            localized: "Checked \(detail.checkedOnText)",
            comment: "On the event map: the date a person last checked a feature against its source, e.g. Checked Dec 6, 2026"
        )
        source.addArrangedSubview(checked)
        addArrangedSubview(source)
        setCustomSpacing(Spacing.xxSmall * 2, after: arrangedSubviews[arrangedSubviews.count - 2])
        arrangedSubviews.forEach { $0.setContentCompressionResistancePriority(.required, for: .vertical) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func openSource() {
        guard let sourceURL else { return }
        UIApplication.shared.open(sourceURL)
    }
}

// MARK: - Legend

/// The genre legend (`MapLegendView`): a header that folds the list of genre
/// colors, each with its swatch and number of table spaces.
@MainActor
final class MapLegendPanelView: MapCalloutCard {
    var onToggle: () -> Void = {}

    private let stack = UIStackView()
    private let header = MapLegendHeader()
    private let divider = UIView()
    private let loading = UIStackView()
    private let scroll = UIScrollView()
    private let rows = UIStackView()
    private var genres: [MapLegendGenre] = []
    private var isExpanded = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        header.addAction(UIAction { [weak self] _ in self?.onToggle() }, for: .touchUpInside)

        let line = separator()
        divider.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: divider.topAnchor),
            line.bottomAnchor.constraint(equalTo: divider.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: divider.leadingAnchor, constant: Spacing.large),
            line.trailingAnchor.constraint(equalTo: divider.trailingAnchor, constant: -Spacing.large),
        ])

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let loadingLabel = wrappingLabel(.preferredFont(forTextStyle: .footnote), color: .secondaryLabel)
        loadingLabel.text = String(localized: "Loading genre colors…")
        loading.addArrangedSubview(spinner)
        loading.addArrangedSubview(loadingLabel)
        loading.spacing = Spacing.small
        loading.alignment = .center
        loading.isLayoutMarginsRelativeArrangement = true
        loading.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: Spacing.large, leading: Spacing.large, bottom: Spacing.large, trailing: Spacing.large
        )

        rows.axis = .vertical
        rows.spacing = Spacing.small
        rows.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(rows)
        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = true
        scroll.isAccessibilityElement = false
        scroll.accessibilityContainerType = .semanticGroup
        scroll.accessibilityLabel = String(localized: "Genre colors")
        scroll.accessibilityIdentifier = "map-legend-items"
        // A scroll view takes all the height its frame allows, as SwiftUI's
        // `ScrollView` with `.frame(maxHeight: 260)` does, short lists too;
        // less where the column has less room.
        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(lessThanOrEqualToConstant: 260),
            scroll.heightAnchor.constraint(equalToConstant: 260).withPriority(.defaultHigh),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Spacing.medium),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.medium),
            rows.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: Spacing.large),
            rows.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -Spacing.large),
        ])

        for view in [header, divider, loading, scroll] as [UIView] {
            stack.addArrangedSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    func update(placements: [CatalogMapGenrePlacement], isExpanded: Bool) {
        let genres = MapLegendGenre.genres(from: placements)
        if genres != self.genres {
            self.genres = genres
            rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
            genres.forEach { rows.addArrangedSubview(MapLegendRow(genre: $0)) }
            setNeedsLayout()
        }
        guard isExpanded != self.isExpanded || header.isExpanded != isExpanded || divider.isHidden == isExpanded
        else { return }
        let animate = window != nil && !UIAccessibility.isReduceMotionEnabled && self.isExpanded != isExpanded
        self.isExpanded = isExpanded
        header.isExpanded = isExpanded
        let apply = {
            self.divider.isHidden = !isExpanded
            self.loading.isHidden = !isExpanded || !genres.isEmpty
            self.scroll.isHidden = !isExpanded || genres.isEmpty
            self.scroll.alpha = isExpanded ? 1 : 0
            self.superview?.layoutIfNeeded()
        }
        if animate {
            UIView.animate(withDuration: 0.2, animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        loading.isHidden = !isExpanded || !genres.isEmpty
        scroll.isHidden = !isExpanded || genres.isEmpty
    }
}

/// "Genre overlay" with the paintbrush and the fold chevron.
@MainActor
private final class MapLegendHeader: UIControl {
    var isExpanded = true {
        didSet {
            chevron.image = LucideIcon.uiImage(for: isExpanded ? "chevron.down" : "chevron.up")
            accessibilityLabel = String(localized: isExpanded ? "Hide genre legend" : "Show genre legend")
        }
    }

    private let row = UIStackView()
    private let chevron = UIImageView(image: LucideIcon.uiImage(for: "chevron.down"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The same glyph as the genre button in the top chrome.
        let brush = UIImageView(image: LucideIcon.uiImage(for: "paintbrush"))
        brush.tintColor = UIColor(named: "AccentColor") ?? .tintColor
        brush.contentMode = .scaleAspectFit
        let title = UILabel()
        title.text = String(localized: "Genre overlay")
        title.font = UIActionButton.controlFont
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.numberOfLines = 0
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        chevron.tintColor = .secondaryLabel
        chevron.contentMode = .scaleAspectFit
        for view in [brush, title, chevron] as [UIView] {
            row.addArrangedSubview(view)
        }
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Spacing.small
        row.setCustomSpacing(Spacing.medium, after: title)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let inline = UIActionButton.iconDimension
        let caption = LucideIcon.scaledDimension(
            IconSize.caption, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        )
        NSLayoutConstraint.activate([
            brush.widthAnchor.constraint(equalToConstant: inline),
            brush.heightAnchor.constraint(equalToConstant: inline),
            chevron.widthAnchor.constraint(equalToConstant: caption),
            chevron.heightAnchor.constraint(equalToConstant: caption),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.large),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.large),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            // No taller than the row or the 44 pt target.
            heightAnchor.constraint(equalToConstant: 0).withPriority(.defaultLow - 1),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "map-legend-toggle"
        accessibilityLabel = String(localized: "Hide genre legend")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { row.alpha = isHighlighted ? 0.5 : 1 }
    }
}

/// A genre of the legend: its name and its number of table spaces.
struct MapLegendGenre: Equatable {
    let id: Int
    let name: String
    let spaceCount: Int

    /// One entry per genre, by name.
    static func genres(from placements: [CatalogMapGenrePlacement]) -> [MapLegendGenre] {
        Dictionary(grouping: placements, by: \.genreID)
            .compactMap { genreID, placements in
                placements.first.map {
                    MapLegendGenre(id: genreID, name: $0.genreName, spaceCount: placements.count)
                }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The genre's color on the map.
    var color: UIColor {
        UIColor(hue: CGFloat((id * 67) % 360) / 360, saturation: 0.58, brightness: 0.92, alpha: 1)
    }
}

/// A genre's swatch, name and number of table spaces (`GenreLegendRow`).
@MainActor
private final class MapLegendRow: UIStackView {
    init(genre: MapLegendGenre) {
        super.init(frame: .zero)
        axis = .horizontal
        alignment = .top
        spacing = Spacing.medium

        // 34 × 24 pt: the swatch keeps the proportion of a table on the map.
        let swatch = UIView()
        swatch.backgroundColor = genre.color.withAlphaComponent(0.72)
        swatch.layer.borderColor = genre.color.cgColor
        swatch.layer.borderWidth = 1
        swatch.layer.cornerRadius = Radius.xSmall
        swatch.layer.cornerCurve = .continuous
        swatch.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            swatch.widthAnchor.constraint(equalToConstant: 34),
            swatch.heightAnchor.constraint(equalToConstant: 24),
        ])
        let name = wrappingLabel(.textStyle(.footnote, weight: .semibold), color: .label)
        name.text = genre.name
        let count = wrappingLabel(.textStyle(.caption2, weight: .semibold), color: .secondaryLabel)
        count.text = String(localized: "\(genre.spaceCount) table spaces")
        let text = UIStackView(arrangedSubviews: [name, count])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Spacing.xxSmall
        addArrangedSubview(swatch)
        addArrangedSubview(text)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "\(genre.name), \(genre.spaceCount) table spaces")
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

// MARK: - Column

/// The trailing column of the Map screen in UIKit (`MapTrailingChrome`): the
/// legend and the open callouts over the level switcher and the location
/// buttons. It reports its frames to `MapScreenState.chromeFrames`.
@MainActor
final class MapTrailingColumnView: MapPassthroughStackView {
    let controls: MapTrailingControlsView
    private let state: MapScreenState
    private var model: MapScreenModel { state.model }

    private let legend = MapLegendPanelView()
    private let facility = MapFacilityCalloutView()
    private let venueFacilities = MapEventFeatureCalloutView()
    private let eventFeatures = MapEventFeatureCalloutView()
    /// Rechecks the event features as the clock passes a time window, as
    /// the map does: a detail shows only while its feature draws.
    private var clock: Timer?

    init(state: MapScreenState) {
        self.state = state
        controls = MapTrailingControlsView(state: state)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        axis = .vertical
        alignment = .trailing
        spacing = Spacing.small
        for view in [legend, facility, venueFacilities, eventFeatures, controls] as [UIView] {
            addArrangedSubview(view)
        }
        legend.onToggle = { state.isMapLegendExpanded.toggle() }
        facility.onClose = { state.selectedFacility = nil }
        venueFacilities.onClose = { state.selectedVenueFacilityIDs = [] }
        eventFeatures.onClose = { state.selectedEventFeatureIDs = [] }
        // The buttons lay out after the column; their frames count then.
        controls.onLayout = { [weak self] in self?.reportFrames() }
        observe()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportFrames()
    }

    private func observe() {
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observe()
            }
        }
    }

    private func render() {
        let isReady = model.phase == .ready
        let showsLegend = model.scope == .venue && model.showsGenreOverlay
        legend.isHidden = !(isReady && showsLegend)
        if !legend.isHidden {
            legend.update(placements: model.genrePlacements, isExpanded: state.isMapLegendExpanded)
        }

        if let selected = state.selectedFacility, isReady {
            facility.update(selected)
            facility.isHidden = false
        } else {
            facility.isHidden = true
        }

        let maxHeight = calloutMaxHeight(showsLegend: showsLegend)
        let venueDetails = isReady && !state.selectedVenueFacilityIDs.isEmpty ? state.selectedVenueFacilities : []
        venueFacilities.isHidden = venueDetails.isEmpty
        venueFacilities.update(venueDetails)
        venueFacilities.maxHeight = maxHeight

        let showsEventFeatures = isReady && !state.selectedEventFeatureIDs.isEmpty
        let eventDetails = showsEventFeatures ? state.selectedEventFeatures(at: .now) : []
        eventFeatures.isHidden = eventDetails.isEmpty
        eventFeatures.update(eventDetails)
        eventFeatures.maxHeight = maxHeight
        if showsEventFeatures, clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
        } else if !showsEventFeatures {
            clock?.invalidate()
            clock = nil
        }
    }

    /// The tallest a callout can be: the space between the top panel and the
    /// controls under it, less the legend (`MapChromeFrames`). The legend's
    /// own frame is measured here; the rest comes from the state.
    private func calloutMaxHeight(showsLegend: Bool) -> CGFloat? {
        var frames = state.chromeFrames
        frames.legend = showsLegend && !legend.isHidden && window != nil ? legend.convert(legend.bounds, to: nil) : .zero
        return frames.calloutMaxHeight(showsLegend: showsLegend)
    }

    /// The frames the map keeps its overview and markers clear of, in window
    /// coordinates.
    private func reportFrames() {
        guard window != nil else { return }
        var frames = state.chromeFrames
        frames.locationControls = controls.locationControlsFrame
        frames.belowCallouts = controls.columnFrame
        frames.trailingColumn = convert(bounds, to: nil)
        frames.legend = legend.isHidden ? frames.legend : legend.convert(legend.bounds, to: nil)
        if frames != state.chromeFrames {
            state.chromeFrames = frames
        }
    }
}
