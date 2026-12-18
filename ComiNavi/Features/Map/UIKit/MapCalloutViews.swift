import UIKit

/// The card at the top of the Map screen's trailing column, the genre
/// legend, at most `ReadableWidth.floatingCard` wide on a glass panel. The
/// callouts of the tapped features are a card at the bottom of the screen
/// (`MapFeatureCalloutView`).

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

extension UILabel {
    /// A Dynamic Type label that wraps, as the map's cards use.
    static func mapWrapping(_ font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.font = font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}

extension UIView {
    /// A one-pixel separator line, as the map's cards use.
    static func mapSeparator() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        return line
    }
}

// MARK: - Legend

/// The genre legend: a header that folds the list of genre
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

        let line = UIView.mapSeparator()
        divider.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: divider.topAnchor),
            line.bottomAnchor.constraint(equalTo: divider.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: divider.leadingAnchor, constant: Spacing.large),
            line.trailingAnchor.constraint(equalTo: divider.trailingAnchor, constant: -Spacing.large),
        ])

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let loadingLabel = UILabel.mapWrapping(.preferredFont(forTextStyle: .footnote), color: .secondaryLabel)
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
        // The list is as tall as its rows, at most 260 pt, and less where
        // the column has less room: a short list leaves no empty glass over
        // the map. Just below the labels' compression resistance: a taller
        // list scrolls, and its rows never shrink.
        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(lessThanOrEqualToConstant: 260),
            scroll.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor).withPriority(.defaultHigh - 1),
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
        let name = UILabel.mapWrapping(.textStyle(.footnote, weight: .semibold), color: .label)
        name.text = genre.name
        let count = UILabel.mapWrapping(.textStyle(.caption2, weight: .semibold), color: .secondaryLabel)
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

/// The trailing column of the Map screen: the legend over the level
/// switcher and the location buttons. It reports its frames to
/// `MapScreenState.chromeFrames`.
@MainActor
final class MapTrailingColumnView: MapPassthroughStackView {
    let controls: MapTrailingControlsView
    private let state: MapScreenState
    private var model: MapScreenModel { state.model }

    private let legend = MapLegendPanelView()

    init(state: MapScreenState) {
        self.state = state
        controls = MapTrailingControlsView(state: state)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        axis = .vertical
        alignment = .trailing
        spacing = Spacing.small
        addArrangedSubview(legend)
        addArrangedSubview(controls)
        legend.onToggle = { state.isMapLegendExpanded.toggle() }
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
    }

    /// The frames the map keeps its overview and markers clear of, in window
    /// coordinates.
    private func reportFrames() {
        guard window != nil else { return }
        var frames = state.chromeFrames
        frames.locationControls = controls.locationControlsFrame
        frames.trailingColumn = convert(bounds, to: nil)
        if frames != state.chromeFrames {
            state.chromeFrames = frames
        }
    }
}
