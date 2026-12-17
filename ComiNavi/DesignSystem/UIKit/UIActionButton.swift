import UIKit

/// `ActionButtonStyle` in UIKit: a labeled action with a Lucide icon,
/// 44 pt tall at least, filling the width it is given.
///
/// It is a `UIButton` so that it can carry a `menu`; it draws its own
/// content and never uses the button's title or image.
@MainActor
final class UIActionButton: UIButton {
    enum Style {
        case primary
        case secondary
        case tertiary
        /// A state that is on, such as "In Plan": accent text on an accent
        /// tint, so it reads apart from both the lime call to action and
        /// the plain secondary button.
        case tinted
    }

    var style: Style {
        didSet { applyRole() }
    }

    private let fill = UIView()
    private let content = UIStackView()
    private let iconView = UIImageView()
    private let titleView = UILabel()
    private var iconSize: NSLayoutConstraint!

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)

        fill.isUserInteractionEnabled = false
        fill.layer.cornerRadius = Radius.control
        fill.layer.cornerCurve = .continuous
        fill.layer.borderWidth = 0.5
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)

        iconView.contentMode = .scaleAspectFit
        titleView.font = Self.controlFont
        titleView.adjustsFontForContentSizeCategory = true
        titleView.numberOfLines = 0
        titleView.textAlignment = .center
        content.axis = .horizontal
        content.alignment = .center
        content.spacing = Self.iconSpacing
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(iconView)
        content.addArrangedSubview(titleView)
        addSubview(content)

        iconSize = iconView.widthAnchor.constraint(equalToConstant: Self.iconDimension)
        let padding = Spacing.large
        NSLayoutConstraint.activate([
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
            iconSize,
            iconView.heightAnchor.constraint(equalTo: iconView.widthAnchor),
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: padding),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -padding),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (button: UIActionButton, _) in
            button.iconSize.constant = Self.iconDimension
            button.applyRole()
        }
        applyRole()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setTitle(_ title: String, icon: String) {
        titleView.text = title
        iconView.image = LucideIcon.uiImage(for: icon)
        iconView.isHidden = false
        accessibilityLabel = title
    }

    /// A title without an icon, as `Button("…")` in `ActionButtonStyle`.
    func setTitle(_ title: String) {
        titleView.text = title
        iconView.image = nil
        iconView.isHidden = true
        accessibilityLabel = title
    }

    /// The width the content needs on one line, with the side padding.
    var idealWidth: CGFloat {
        let title = titleView.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        let icon = iconView.isHidden ? 0 : Self.iconDimension + Self.iconSpacing
        return ceil(Spacing.large * 2 + icon + title.width)
    }

    override func layoutSubviews() {
        // The title wraps only when the button is too narrow for it: a
        // multi-line label otherwise keeps the width of an earlier pass.
        let icon = iconView.isHidden ? 0 : Self.iconDimension + Self.iconSpacing
        let available = max(0, bounds.width - Spacing.large * 2 - icon)
        if titleView.preferredMaxLayoutWidth != available {
            titleView.preferredMaxLayoutWidth = available
            titleView.invalidateIntrinsicContentSize()
        }
        super.layoutSubviews()
    }

    override var isHighlighted: Bool {
        didSet { updateAlpha() }
    }

    override var isEnabled: Bool {
        didSet {
            updateAlpha()
            accessibilityTraits = isEnabled ? accessibilityTraits.subtracting(.notEnabled)
                : accessibilityTraits.union(.notEnabled)
        }
    }

    var isSelectedForAccessibility = false {
        didSet {
            accessibilityTraits = isSelectedForAccessibility
                ? accessibilityTraits.union(.selected) : accessibilityTraits.subtracting(.selected)
        }
    }

    private func applyRole() {
        let foreground: UIColor
        switch style {
        case .primary:
            foreground = UIColor(named: "OnAccentFill") ?? .black
            fill.backgroundColor = UIColor(named: "AccentFill")
            fill.layer.borderColor = UIColor.clear.cgColor
        case .secondary:
            foreground = .label
            // Resolved here: inside Liquid Glass the system color would
            // resolve against the glass and draw gray, not the card color.
            fill.backgroundColor = UIColor.secondarySystemGroupedBackground.resolvedColor(
                with: UITraitCollection { traits in
                    traits.userInterfaceStyle = traitCollection.userInterfaceStyle
                    traits.userInterfaceLevel = traitCollection.userInterfaceLevel
                    traits.accessibilityContrast = traitCollection.accessibilityContrast
                }
            )
            fill.layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
        case .tertiary:
            foreground = UIColor(named: "AccentColor") ?? tintColor
            fill.backgroundColor = .clear
            fill.layer.borderColor = UIColor.clear.cgColor
        case .tinted:
            foreground = UIColor(named: "AccentColor") ?? tintColor
            fill.backgroundColor = (UIColor(named: "AccentFill") ?? tintColor).withAlphaComponent(0.18)
            fill.layer.borderColor = UIColor.clear.cgColor
        }
        titleView.textColor = foreground
        iconView.tintColor = foreground
    }

    private func updateAlpha() {
        let target: CGFloat = isEnabled ? (isHighlighted ? 0.7 : 1) : 0.45
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.alpha = target
        }
    }

    /// `Font.control`: subheadline, semibold.
    static var controlFont: UIFont {
        .textStyle(.subheadline, weight: .semibold)
    }

    /// `LucideIcon`'s default 17 pt, scaled with Dynamic Type.
    static var iconDimension: CGFloat {
        LucideIcon.scaledDimension(
            LucideIcon.defaultSize,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        )
    }

    /// The gap between the icon and the title in SwiftUI's `Label`.
    static let iconSpacing: CGFloat = 8
}

/// `AdaptiveButtonRow` in UIKit: the buttons side by side at equal widths,
/// or a full-width column once a title would not fit on one line in its
/// share of the row.
@MainActor
final class UIAdaptiveButtonRow: UIView {
    private let stack = UIStackView()
    private let spacing: CGFloat

    init(spacing: CGFloat) {
        self.spacing = spacing
        super.init(frame: .zero)
        stack.spacing = spacing
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setButtons(_ buttons: [UIActionButton]) {
        let current = stack.arrangedSubviews
        guard current != buttons else { return }
        for view in current {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for button in buttons {
            stack.addArrangedSubview(button)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        let buttons = stack.arrangedSubviews.compactMap { $0 as? UIActionButton }
        let widest = buttons.map(\.idealWidth).max() ?? 0
        let count = CGFloat(max(buttons.count, 1))
        let share = (bounds.width - spacing * (count - 1)) / count
        let axis: NSLayoutConstraint.Axis = share >= widest ? .horizontal : .vertical
        if stack.axis != axis {
            stack.axis = axis
            // Side by side the buttons share the row equally; stacked, each
            // is as tall as its own title.
            stack.distribution = axis == .horizontal ? .fillEqually : .fill
            invalidateIntrinsicContentSize()
        }
        super.layoutSubviews()
    }
}
