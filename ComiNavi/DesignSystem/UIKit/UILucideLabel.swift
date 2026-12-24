import UIKit

extension NSLayoutConstraint {
    /// The constraint at `priority`, for building it inline.
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}

/// `LucideLabel` in UIKit: a 17 pt Lucide glyph, scaled with Dynamic Type,
/// 8 pt before a title that wraps. The glyph is centered on the title's
/// first line. One accessibility element whose label is the title.
@MainActor
final class UILucideLabel: UIView {
    private let icon = UIImageView()
    private let label = UILabel()
    private var iconSize: NSLayoutConstraint!
    private var iconCenter: NSLayoutConstraint!

    init(icon name: String, font: UIFont) {
        super.init(frame: .zero)
        icon.image = LucideIcon.uiImage(for: name)
        icon.contentMode = .scaleAspectFit
        label.font = font
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        for view in [icon, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        iconSize = icon.widthAnchor.constraint(equalToConstant: Self.iconDimension)
        iconCenter = icon.centerYAnchor.constraint(equalTo: label.topAnchor, constant: label.font.lineHeight / 2)
        NSLayoutConstraint.activate([
            iconSize,
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconCenter,
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Spacing.small),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            icon.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
        // Whichever reaches higher sets the top, lower the bottom.
        for view in [icon, label] {
            view.topAnchor.constraint(equalTo: topAnchor).withPriority(.defaultLow).isActive = true
            view.bottomAnchor.constraint(equalTo: bottomAnchor).withPriority(.defaultLow).isActive = true
        }
        // Over those two, so they never make the title taller than its text.
        label.setContentHuggingPriority(.defaultLow + 1, for: .vertical)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UILucideLabel, _) in
            view.iconSize.constant = Self.iconDimension
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static var iconDimension: CGFloat {
        LucideIcon.scaledDimension(LucideIcon.defaultSize, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1))
    }

    var text: String? {
        get { label.text }
        set {
            label.text = newValue
            accessibilityLabel = newValue
        }
    }

    var textColor: UIColor {
        get { label.textColor }
        set { label.textColor = newValue }
    }

    override var tintColor: UIColor! {
        didSet { icon.tintColor = tintColor }
    }

    override var forFirstBaselineLayout: UIView { label }
    override var forLastBaselineLayout: UIView { label }

    /// The title's first baseline, from this view's top, at the size that
    /// fits. A glyph taller than the first line reaches above it.
    var firstBaselineY: CGFloat {
        max(0, (Self.iconDimension - label.font.lineHeight) / 2) + label.font.ascender
    }

    /// The glyph and the gap after it, which do not shrink.
    private var fixedWidth: CGFloat { Self.iconDimension + Spacing.small }

    /// The size at most `size.width` wide; the title wraps to fit.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = label.sizeThatFits(CGSize(width: max(0, size.width - fixedWidth), height: .greatestFiniteMagnitude))
        let firstLine = label.font.lineHeight
        // The glyph is centered on the first line and may reach above it.
        let iconTop = min(0, firstLine / 2 - Self.iconDimension / 2)
        let iconBottom = firstLine / 2 + Self.iconDimension / 2
        let height = max(text.height, iconBottom) - iconTop
        return CGSize(width: fixedWidth + text.width, height: height)
    }

    override func layoutSubviews() {
        // Here and not in the trait handler: at a new text size, that runs
        // before the label has its new font.
        let firstLineCenter = label.font.lineHeight / 2
        if iconCenter.constant != firstLineCenter { iconCenter.constant = firstLineCenter }
        super.layoutSubviews()
        let width = max(0, bounds.width - fixedWidth)
        if label.preferredMaxLayoutWidth != width {
            label.preferredMaxLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
    }
}

/// `StatusBadge` with the warning tone in UIKit: orange caption text on a
/// pale orange capsule, one line at its full width.
@MainActor
final class UIStatusBadge: UIView {
    enum Tone {
        /// Grey fill, secondary text.
        case neutral
        /// Orange text on a pale orange fill.
        case warning
    }

    private let label = UILabel()

    init(tone: Tone = .warning) {
        super.init(frame: .zero)
        switch tone {
        case .neutral:
            backgroundColor = .tertiarySystemFill
            label.textColor = .secondaryLabel
        case .warning:
            backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
            label.textColor = .systemOrange
        }
        label.font = .textStyle(.caption2, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xxSmall),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xxSmall),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(title: String) {
        label.text = title
        accessibilityLabel = title
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    override var forFirstBaselineLayout: UIView { label }
    override var forLastBaselineLayout: UIView { label }
}

/// A `.tertiaryAction` link in UIKit: an accent `LucideLabel` in the
/// control font, 8 pt above and below, at least 44 pt tall, no fill.
@MainActor
final class UITertiaryLinkButton: UIControl {
    private let content: UILucideLabel

    init(title: String, icon: String) {
        content = UILucideLabel(icon: icon, font: UIActionButton.controlFont)
        super.init(frame: .zero)
        let accent = UIColor(named: "AccentColor") ?? .tintColor
        content.text = title
        content.textColor = accent
        content.tintColor = accent
        content.isUserInteractionEnabled = false
        content.isAccessibilityElement = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            heightAnchor.constraint(equalTo: content.heightAnchor, constant: 2 * Spacing.small).withPriority(.defaultLow),
        ])
        tintAdjustmentMode = .normal
        isAccessibilityElement = true
        accessibilityTraits = .link
        accessibilityLabel = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The size at most `size.width` wide: the title wraps, 8 pt above and
    /// below it, at least 44 pt tall.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let content = content.sizeThatFits(size)
        return CGSize(width: content.width, height: max(HitArea.minimum, content.height + 2 * Spacing.small))
    }

    /// The title's first baseline, from this view's top, at the size that
    /// `sizeThatFits` gives for `size`. Calculated: after a change of the
    /// text size, the layout is still the one of the old size.
    func titleBaselineY(fitting size: CGSize) -> CGFloat {
        (sizeThatFits(size).height - content.sizeThatFits(size).height) / 2 + content.firstBaselineY
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}
