import UIKit

/// `mapChromeSurface` in UIKit: Liquid Glass on iOS 26, and the regular
/// material with a hairline before it. Put the control's content in
/// `contentView`. The surface takes no touches; the control around it does.
@MainActor
final class MapChromeSurfaceView: UIVisualEffectView {
    enum Shape {
        /// Pills: the hall selector, the search field, the Go to Space button.
        case capsule
        /// 44 pt icon buttons.
        case circle
        /// Cards that hold rows: search results, the legend, dialogs.
        case panel
    }

    private let shape: Shape

    init(shape: Shape) {
        self.shape = shape
        if #available(iOS 26.0, *) {
            super.init(effect: UIGlassEffect(style: .regular))
            switch shape {
            case .capsule, .circle:
                cornerConfiguration = .capsule()
            case .panel:
                cornerConfiguration = .uniformCorners(radius: .fixed(Radius.panel))
            }
        } else {
            super.init(effect: UIBlurEffect(style: .systemMaterial))
            clipsToBounds = true
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.5
            layer.borderColor = UIColor.hairline.cgColor
        }
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if #unavailable(iOS 26.0) {
            layer.cornerRadius = shape == .panel ? Radius.panel : bounds.height / 2
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if #unavailable(iOS 26.0) {
            layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
        }
    }
}

extension LucideIcon {
    /// The side of a map chrome glyph: `IconSize.inline` scaled with Dynamic
    /// Type up to XXXL. The 44 pt controls keep their size over the map, so
    /// the glyph stops growing there (`MapChromeIconLabel`).
    static func mapChromeDimension(for traits: UITraitCollection) -> CGFloat {
        let category = traits.preferredContentSizeCategory
        let capped = category > .extraExtraExtraLarge ? .extraExtraExtraLarge : category
        let scale = UIFontMetrics(forTextStyle: .body)
            .scaledValue(for: 1, compatibleWith: UITraitCollection(preferredContentSizeCategory: capped))
        return scaledDimension(IconSize.inline, scale: scale)
    }
}

/// A 44 pt round map control with one glyph (`MapChromeIconLabel`): primary,
/// accent while active, tertiary while disabled. A button, so it can hold a
/// menu that a touch and hold opens.
@MainActor
final class MapChromeIconButton: UIButton {
    private let surface = MapChromeSurfaceView(shape: .circle)
    private let glyph = UIImageView()
    private var glyphSize: [NSLayoutConstraint] = []

    var icon: String {
        didSet { glyph.image = LucideIcon.uiImage(for: icon) }
    }

    var isActive = false {
        didSet { updateColor() }
    }

    override var isEnabled: Bool {
        didSet { updateColor() }
    }

    override var isHighlighted: Bool {
        didSet { glyph.alpha = isHighlighted ? 0.5 : 1 }
    }

    init(icon: String) {
        self.icon = icon
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.contentMode = .scaleAspectFit
        glyph.image = LucideIcon.uiImage(for: icon)
        surface.contentView.addSubview(glyph)
        let side = MapChromeLayout.controlSize
        glyphSize = [
            glyph.widthAnchor.constraint(equalToConstant: IconSize.inline),
            glyph.heightAnchor.constraint(equalToConstant: IconSize.inline),
        ]
        NSLayoutConstraint.activate(glyphSize + [
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        // SwiftUI keeps tints while a menu or a sheet is up.
        tintAdjustmentMode = .normal
        updateColor()
        updateGlyphSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateGlyphSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The constraints size the button; UIButton's own size comes from its
    /// unused title.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    private func updateColor() {
        glyph.tintColor =
            if !isEnabled { .tertiaryLabel } else if isActive { UIColor(named: "AccentColor") ?? .tintColor } else { .label }
        accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
    }

    private func updateGlyphSize() {
        let side = LucideIcon.mapChromeDimension(for: traitCollection)
        glyphSize.forEach { $0.constant = side }
    }
}

/// The hall selector: a glass pill with the building glyph and the shown
/// area, which opens the area menu (`SelectorLabel` in a `Menu`).
@MainActor
final class MapVenueMenuButton: UIButton {
    private let surface = MapChromeSurfaceView(shape: .capsule)
    private let glyph = UIImageView()
    private let label = UILabel()
    private var glyphSize: [NSLayoutConstraint] = []

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.contentMode = .scaleAspectFit
        glyph.image = LucideIcon.uiImage(for: "building.2")
        glyph.tintColor = UIColor(named: "AccentColor") ?? .tintColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIActionButton.controlFont
        label.adjustsFontForContentSizeCategory = true
        // A SwiftUI `Menu` tints its whole label, the `.primary` title too.
        label.textColor = UIColor(named: "AccentColor") ?? .tintColor
        // Single-line chrome: the bar gives the selector its own row before
        // the name would truncate.
        label.numberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        surface.contentView.addSubview(glyph)
        surface.contentView.addSubview(label)
        glyphSize = [
            glyph.widthAnchor.constraint(equalToConstant: IconSize.inline),
            glyph.heightAnchor.constraint(equalToConstant: IconSize.inline),
        ]
        NSLayoutConstraint.activate(glyphSize + [
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.medium),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: Spacing.small),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.medium),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
        ])
        showsMenuAsPrimaryAction = true
        tintAdjustmentMode = .normal
        accessibilityIdentifier = "map-venue-selector"
        updateGlyphSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateGlyphSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var title: String {
        get { label.text ?? "" }
        set {
            label.text = newValue
            accessibilityLabel = newValue
        }
    }

    override var isHighlighted: Bool {
        didSet { surface.contentView.alpha = isHighlighted ? 0.5 : 1 }
    }

    /// The constraints to the glyph and the label size the button; UIButton's
    /// own size comes from its unused title.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    private func updateGlyphSize() {
        let side = LucideIcon.scaledDimension(
            IconSize.inline,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
        )
        glyphSize.forEach { $0.constant = side }
    }
}

/// A stack view that takes no touches itself, only through its controls, so
/// the map gets the gaps between them.
class MapPassthroughStackView: UIStackView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}

/// A view that takes no touches itself, only through its subviews.
class MapPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}
