import Observation
import UIKit

/// Favorite settings on the circle page: the saved status with its label badge, the label colors,
/// and the private note.
@MainActor
final class CircleFavoriteSettingsSection: UICardSection, UITextViewDelegate {
    private let statusRow = FavoriteStatusRow()
    private let colorsTitle = UILabel()
    private let colorsFlow = FavoriteColorFlowView()
    private var colorButtons: [BookmarkColor: FavoriteColorButton] = [:]
    private let noteTitle = UILabel()
    private let note = PrivateNoteView()

    private var model: CircleUserPlanModel?
    private var labels: FavoriteColorLabelStore?

    init() {
        super.init(title: String(localized: "Favorite settings"))
        for label in [colorsTitle, noteTitle] {
            label.font = UIActionButton.controlFont
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        colorsTitle.text = String(localized: "Label color")
        noteTitle.text = String(localized: "Private note")

        var buttons: [UIView] = []
        for color in BookmarkColor.selectableColors {
            let button = FavoriteColorButton(color: color)
            button.addAction(UIAction { [weak self] _ in self?.model?.selectColor(color) }, for: .touchUpInside)
            colorButtons[color] = button
            buttons.append(button)
        }
        colorsFlow.setItems(buttons)

        note.textView.delegate = self

        let colors = Self.group(colorsTitle, colorsFlow)
        let noteGroup = Self.group(noteTitle, note)
        let column = UIStackView(arrangedSubviews: [statusRow, colors, noteGroup])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.large
        card.setContent(column)

        accessibilityIdentifier = "circle-user-plan-section"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static func group(_ title: UIView, _ content: UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [title, content])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Spacing.small
        return stack
    }

    func update(model: CircleUserPlanModel, labels: FavoriteColorLabelStore) {
        let isNew = model !== self.model || labels !== self.labels
        self.model = model
        self.labels = labels
        if isNew { observe() }
    }

    /// Follows the model and the custom labels, which change on their own.
    private func observe() {
        guard let model, let labels else { return }
        withObservationTracking {
            render(model: model, labels: labels)
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, model === self.model else { return }
                self.observe()
            }
        }
    }

    private func render(model: CircleUserPlanModel, labels: FavoriteColorLabelStore) {
        let selected = model.selectedColor
        statusRow.update(color: selected, label: selected.flatMap { labels.customLabels[$0] })
        for (color, button) in colorButtons {
            button.update(label: labels.customLabels[color], isSelected: selected == color)
        }
        // A custom label widens its button.
        colorsFlow.itemsDidResize()
        // Typing changes the memo; only a change from elsewhere (a load)
        // replaces the text under the caret.
        if !note.textView.isFirstResponder, note.textView.text != model.memo {
            note.textView.text = model.memo
            note.invalidateIntrinsicContentSize()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { model?.flushMemo() }
    }

    // MARK: UITextViewDelegate

    func textViewDidChange(_ textView: UITextView) {
        model?.memo = textView.text
        model?.memoDidChange()
        note.invalidateIntrinsicContentSize()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        note.isEditing = true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        note.isEditing = false
        model?.flushMemo()
    }
}

// MARK: - Color buttons

/// The label colors in rows that wrap, 8 pt apart: a custom label widens
/// its button, and on a narrow screen a scrolling row hid the last colors
/// with no sign that more were there. Each button pads itself to a 44 pt
/// target, so rows have no gap.
@MainActor
private final class FavoriteColorFlowView: UIView {
    private var items: [UIView] = []
    private var lastHeight: CGFloat = -1

    func setItems(_ items: [UIView]) {
        self.items.forEach { $0.removeFromSuperview() }
        self.items = items
        for item in items {
            item.translatesAutoresizingMaskIntoConstraints = true
            addSubview(item)
        }
        itemsDidResize()
    }

    func itemsDidResize() {
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrangement(width: bounds.width).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let (height, frames) = arrangement(width: bounds.width)
        for (item, frame) in zip(items, frames) {
            item.frame = frame
        }
        if height != lastHeight {
            lastHeight = height
            invalidateIntrinsicContentSize()
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        itemsDidResize()
    }

    private func arrangement(width: CGFloat) -> (height: CGFloat, frames: [CGRect]) {
        guard width > 0 else { return (items.isEmpty ? 0 : HitArea.minimum, []) }
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for item in items {
            var size = item.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + Spacing.small
            rowHeight = max(rowHeight, size.height)
        }
        return (y + rowHeight, frames)
    }
}

// MARK: - Status row

/// The star, "Saved to favorites" with its explanation, and the selected
/// label's badge, on the title's first baseline. At accessibility sizes the
/// badge goes under the text: beside it, the badge squeezed the title until
/// "Saved" broke inside the word.
@MainActor
private final class FavoriteStatusRow: UIView {
    private let star = UIImageView(image: LucideIcon.uiImage(for: "star.fill"))
    private let title = UILabel()
    private let subtitle = UILabel()
    private let badge = FavoriteColorBadge(size: .compact)
    private var starSize: NSLayoutConstraint!
    private var badgeBaseline: NSLayoutConstraint?
    private var textTrailingToEdge: NSLayoutConstraint!
    private var textTrailingToBadge: NSLayoutConstraint!
    private var badgeTrailing: NSLayoutConstraint!
    private var badgeBelowText: [NSLayoutConstraint] = []
    private var color: BookmarkColor?

    override init(frame: CGRect) {
        super.init(frame: frame)
        star.tintColor = UIColor(named: "AccentColor") ?? .tintColor
        star.contentMode = .scaleAspectFit
        title.text = String(localized: "Saved to favorites")
        title.font = .textStyle(.headline)
        subtitle.text = String(localized: "Choose a label color for this favorite.")
        subtitle.font = .textStyle(.subheadline)
        subtitle.textColor = .secondaryLabel
        for label in [title, subtitle] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        let text = UIStackView(arrangedSubviews: [title, subtitle])
        text.axis = .vertical
        text.alignment = .fill
        text.spacing = Spacing.xxSmall
        for view in [star, text, badge] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        starSize = star.widthAnchor.constraint(equalToConstant: Self.starDimension)
        textTrailingToEdge = text.trailingAnchor.constraint(equalTo: trailingAnchor)
        textTrailingToBadge = badge.leadingAnchor.constraint(equalTo: text.trailingAnchor, constant: Spacing.iconToText)
        badgeTrailing = badge.trailingAnchor.constraint(equalTo: trailingAnchor)
        badgeBelowText = [
            badge.leadingAnchor.constraint(equalTo: text.leadingAnchor),
            badge.topAnchor.constraint(equalTo: text.bottomAnchor, constant: Spacing.small),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ]
        NSLayoutConstraint.activate([
            starSize,
            star.heightAnchor.constraint(equalTo: star.widthAnchor),
            star.leadingAnchor.constraint(equalTo: leadingAnchor),
            // An image's baseline is its bottom edge.
            star.bottomAnchor.constraint(equalTo: title.firstBaselineAnchor),
            text.leadingAnchor.constraint(equalTo: star.trailingAnchor, constant: Spacing.iconToText),
            text.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            star.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            badge.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
        // Whichever reaches highest sets the top, whichever reaches lowest
        // the bottom, as in an HStack.
        for view in [star, text, badge] as [UIView] {
            view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor).isActive = true
            let top = view.topAnchor.constraint(equalTo: topAnchor)
            top.priority = .defaultLow
            top.isActive = true
            let bottom = view.bottomAnchor.constraint(equalTo: bottomAnchor)
            bottom.priority = .defaultLow
            bottom.isActive = true
        }
        isAccessibilityElement = true
        accessibilityIdentifier = "circle-favorite-status"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: FavoriteStatusRow, _) in
            row.starSize.constant = Self.starDimension
            row.placeBadge()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static var starDimension: CGFloat {
        LucideIcon.scaledDimension(IconSize.row, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1))
    }

    func update(color: BookmarkColor?, label: String?) {
        self.color = color
        badge.isHidden = color == nil
        if let color { badge.update(color: color, label: label) }
        placeBadge()
        accessibilityLabel = [
            title.text, subtitle.text, color == nil ? nil : badge.accessibilityLabel,
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private func placeBadge() {
        let isStacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let isBeside = color != nil && !isStacked
        badge.maximumWidth = isStacked ? .greatestFiniteMagnitude : FavoriteColorBadge.defaultMaximumWidth
        // Under the text a long label may still pass the row's width: then
        // the row's edge wins and the label is cut at its tail.
        badge.setContentCompressionResistancePriority(isStacked ? .defaultHigh : .required, for: .horizontal)
        // Deactivate before activating, so the two placements never hold
        // the badge at once.
        NSLayoutConstraint.deactivate([textTrailingToBadge, badgeTrailing] + badgeBelowText)
        badgeBaseline?.isActive = false
        textTrailingToEdge.isActive = !isBeside
        if isBeside {
            badgeBaseline = badge.baselineAnchor.constraint(equalTo: title.firstBaselineAnchor)
            NSLayoutConstraint.activate([textTrailingToBadge, badgeTrailing, badgeBaseline!])
        } else if color != nil {
            NSLayoutConstraint.activate(badgeBelowText)
        } else {
            // Hidden, but still placed, so the layout stays unambiguous.
            badgeTrailing.isActive = true
        }
    }
}

// MARK: - Badge

/// `FavoriteColorLabelBadge` in UIKit: a filled circle, or the custom
/// label's text in a capsule of the color.
@MainActor
final class FavoriteColorBadge: UIView {
    enum Size {
        case compact
        case control

        var baseHeight: CGFloat {
            switch self {
            case .compact: FavoriteColorLabelMetrics.baseHeight
            case .control: FavoriteColorLabelMetrics.controlBaseHeight
            }
        }

        var basePadding: CGFloat {
            switch self {
            case .compact: 7
            case .control: 10
            }
        }

        var textStyle: UIFont.TextStyle {
            switch self {
            case .compact: .caption2
            case .control: .caption1
            }
        }
    }

    /// One line, cut at the tail beyond this width.
    static let defaultMaximumWidth: CGFloat = 140

    var maximumWidth = FavoriteColorBadge.defaultMaximumWidth {
        didSet { if maximumWidth != oldValue { invalidateIntrinsicContentSize() } }
    }

    private let badgeSize: Size
    private let label = UILabel()
    private let stroke = CAShapeLayer()
    private var hasText = false

    init(size: Size) {
        badgeSize = size
        super.init(frame: .zero)
        label.font = .textStyle(badgeSize.textStyle, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center
        addSubview(label)
        stroke.fillColor = nil
        stroke.strokeColor = UIColor.black.withAlphaComponent(0.14).cgColor
        stroke.lineWidth = 0.5
        layer.addSublayer(stroke)
        isAccessibilityElement = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (badge: FavoriteColorBadge, _) in
            badge.invalidateIntrinsicContentSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The text's baseline for a label, the bottom edge for a circle, as
    /// SwiftUI aligns them.
    var baselineAnchor: NSLayoutYAxisAnchor {
        hasText ? label.firstBaselineAnchor : bottomAnchor
    }

    func update(color: BookmarkColor, label text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = trimmed?.isEmpty == false ? trimmed : nil
        hasText = shown != nil
        backgroundColor = color.uiColor
        label.text = shown
        label.textColor = color.favoriteLabelForegroundColor
        label.isHidden = shown == nil
        accessibilityLabel = shown ?? String(localized: color.displayName)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private var circleHeight: CGFloat {
        UIFontMetrics(forTextStyle: badgeSize.textStyle).scaledValue(for: badgeSize.baseHeight, compatibleWith: traitCollection)
    }

    private var padding: CGFloat {
        UIFontMetrics(forTextStyle: badgeSize.textStyle).scaledValue(for: badgeSize.basePadding, compatibleWith: traitCollection)
    }

    override var intrinsicContentSize: CGSize {
        guard hasText else { return CGSize(width: circleHeight, height: circleHeight) }
        let text = label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        // One line, cut at the tail beyond 140 pt. A badge fits its text:
        // a full 140 pt beside "Saved to favorites" squeezed the title into
        // three lines on a narrow screen.
        let width = min(maximumWidth, text.width + 2 * padding)
        return CGSize(width: width, height: max(circleHeight, text.height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let lineHeight = ceil(label.font.lineHeight)
        label.frame = CGRect(
            x: padding,
            y: (bounds.height - lineHeight) / 2,
            width: max(0, bounds.width - 2 * padding),
            height: lineHeight
        )
        stroke.frame = bounds
        stroke.path = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    }
}

// MARK: - Color button

/// `FavoriteColorLabelSelectionButton` in UIKit: a control-size badge in
/// a 44 pt target, ringed and checked when selected.
@MainActor
private final class FavoriteColorButton: UIControl {
    private let color: BookmarkColor
    private let badge = FavoriteColorBadge(size: .control)
    private let ring = CAShapeLayer()
    private let check = UIImageView()
    private let checkBackground = UIView()
    private var isChosen = false

    init(color: BookmarkColor) {
        self.color = color
        super.init(frame: .zero)
        badge.isUserInteractionEnabled = false
        badge.isAccessibilityElement = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        ring.fillColor = nil
        layer.addSublayer(ring)
        checkBackground.backgroundColor = UIColor(named: "AccentColor") ?? .tintColor
        checkBackground.layer.borderWidth = 2
        checkBackground.isUserInteractionEnabled = false
        addSubview(checkBackground)
        check.image = UIImage(systemName: "checkmark")
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: .textStyle(.caption2, weight: .bold))
        check.tintColor = .white
        checkBackground.addSubview(check)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.small),
            badge.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.small),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.small),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.small),
            widthAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "circle-favorite-color-\(color.rawValue)"
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (button: FavoriteColorButton, _) in
            button.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(label: String?, isSelected: Bool) {
        isChosen = isSelected
        badge.update(color: color, label: label)
        accessibilityLabel = badge.accessibilityLabel
        accessibilityValue = String(localized: isSelected ? "Selected" : "Not selected")
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        checkBackground.isHidden = !isSelected
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frame = badge.frame
        // The ring: 2 pt in the primary color 3 pt outside the badge when
        // selected, else 1 pt of separator on its edge; centered on the path.
        let ringRect = isChosen ? frame.insetBy(dx: -3, dy: -3) : frame
        ring.path = UIBezierPath(roundedRect: ringRect, cornerRadius: ringRect.height / 2).cgPath
        ring.lineWidth = isChosen ? 2 : 1
        ring.strokeColor = (isChosen ? UIColor.label : UIColor.separator.withAlphaComponent(0.45))
            .resolvedColor(with: traitCollection).cgColor
        // The check: 4 pt around the glyph, its top-trailing corner on the
        // badge's, moved 5 pt out each way.
        let glyph = check.intrinsicContentSize
        let side = min(glyph.width, glyph.height) + 8
        let box = CGSize(width: glyph.width + 8, height: glyph.height + 8)
        let origin = CGPoint(x: frame.maxX - box.width + 5, y: frame.minY - 5)
        checkBackground.frame = CGRect(
            x: origin.x + (box.width - side) / 2,
            y: origin.y + (box.height - side) / 2,
            width: side,
            height: side
        )
        checkBackground.layer.cornerRadius = side / 2
        checkBackground.layer.borderColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
        check.frame = CGRect(
            x: (side - glyph.width) / 2,
            y: (side - glyph.height) / 2,
            width: glyph.width,
            height: glyph.height
        )
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Private note

/// The private note's editor: a tertiary-grouped box with a hairline that
/// turns to a 1.5 pt accent line while editing, at least 92 pt of text area
/// plus 8 pt of padding all round.
@MainActor
private final class PrivateNoteView: UIView {
    let textView = UITextView()
    private let border = CAShapeLayer()

    var isEditing = false {
        didSet { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemGroupedBackground
        layer.cornerRadius = Radius.control
        layer.cornerCurve = .continuous
        border.fillColor = nil
        layer.addSublayer(border)
        textView.font = .textStyle(.body)
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.accessibilityIdentifier = "circle-private-note"
        textView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.small),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.small),
            textView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.small),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.small),
            textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 92),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PrivateNoteView, _) in
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        textView.invalidateIntrinsicContentSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A stroke inside the edge, as `strokeBorder`.
        let width: CGFloat = isEditing ? 1.5 : 0.5
        let inset = bounds.insetBy(dx: width / 2, dy: width / 2)
        border.frame = bounds
        border.path = UIBezierPath(roundedRect: inset, cornerRadius: Radius.control - width / 2).cgPath
        border.lineWidth = width
        border.strokeColor = (isEditing ? (UIColor(named: "AccentColor") ?? .tintColor) : .hairline)
            .resolvedColor(with: traitCollection).cgColor
    }
}
