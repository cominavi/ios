import UIKit

/// `ChipButtonStyle` in UIKit: an icon and a one-line title in a 32 pt
/// capsule, inside a 44 pt target.
@MainActor
final class UIChip: UIControl {
    enum Tone {
        /// Grouped fill with a hairline, on a grouped background: links.
        case neutral
        /// A pale accent fill with no stroke: data values such as tags.
        case accentTint
    }

    private let capsule = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let tone: Tone
    /// The icon's design size before Dynamic Type scaling.
    private let iconSize: Double

    init(title: String, image: UIImage?, iconSize: Double, tone: Tone) {
        self.tone = tone
        self.iconSize = iconSize
        super.init(frame: .zero)
        capsule.isUserInteractionEnabled = false
        addSubview(capsule)
        icon.contentMode = .scaleAspectFit
        icon.tintColor = .label
        icon.image = image
        capsule.addSubview(icon)
        label.text = title
        label.font = UIActionButton.controlFont
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        capsule.addSubview(label)
        switch tone {
        case .neutral:
            capsule.backgroundColor = .secondarySystemGroupedBackground
            capsule.layer.borderWidth = 0.5
        case .accentTint:
            // 0.12: inside the 0.08–0.14 tint-fill range of the Color rules.
            capsule.backgroundColor = (UIColor(named: "AccentColor") ?? .tintColor).withAlphaComponent(0.12)
        }
        isAccessibilityElement = true
        accessibilityLabel = title
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (chip: UIChip, _) in
            chip.updateBorder()
        }
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// How a title wider than the chip is cut.
    var truncation: NSLineBreakMode {
        get { label.lineBreakMode }
        set { label.lineBreakMode = newValue }
    }

    private func updateBorder() {
        guard tone == .neutral else { return }
        capsule.layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }

    private var iconDimension: CGFloat {
        LucideIcon.scaledDimension(iconSize, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1))
    }

    private var capsuleHeight: CGFloat {
        max(32, ceil(max(label.font.lineHeight, iconDimension)) + 12)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        let width = Spacing.medium * 2 + iconDimension + Spacing.xSmall + text.width
        return CGSize(width: width, height: capsuleHeight + (HitArea.minimum - 32))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = capsuleHeight
        capsule.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        capsule.layer.cornerRadius = height / 2
        let dimension = iconDimension
        icon.frame = CGRect(x: Spacing.medium, y: (height - dimension) / 2, width: dimension, height: dimension)
        let labelX = icon.frame.maxX + Spacing.xSmall
        let labelHeight = ceil(label.font.lineHeight)
        label.frame = CGRect(
            x: labelX,
            y: (height - labelHeight) / 2,
            width: max(0, bounds.width - labelX - Spacing.medium),
            height: labelHeight
        )
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

/// Chips that wrap into rows, 8 pt apart, with no gap between rows: each
/// chip already pads itself to a 44 pt target (`CircleTagFlowLayout` with
/// a line spacing of 0). A chip wider than the row is cut to its width.
@MainActor
class UIChipFlowView: UIView {
    private(set) var chips: [UIChip] = []
    private var lastHeight: CGFloat = -1

    func setChips(_ chips: [UIChip]) {
        self.chips.forEach { $0.removeFromSuperview() }
        self.chips = chips
        chips.forEach { addSubview($0) }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrangement(width: bounds.width).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let (height, frames) = arrangement(width: bounds.width)
        for (chip, frame) in zip(chips, frames) {
            chip.frame = frame
        }
        if height != lastHeight {
            lastHeight = height
            invalidateIntrinsicContentSize()
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func arrangement(width: CGFloat) -> (height: CGFloat, frames: [CGRect]) {
        guard width > 0 else { return (chips.isEmpty ? 0 : HitArea.minimum, []) }
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for chip in chips {
            var size = chip.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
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
