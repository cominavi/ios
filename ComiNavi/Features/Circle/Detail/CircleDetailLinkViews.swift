import Kingfisher
import UIKit

/// The X profile row as a link card under the pen name, in UIKit
/// (`CircleXProfileLink` in SwiftUI).
@MainActor
final class CircleXProfileCardView: UIControl {
    var onOpen: (URL) -> Void = { _ in }

    private let avatar = UIImageView()
    private let avatarPlaceholder = UIImageView()
    private let badge = UIView()
    private let badgeIcon = UIImageView()
    private let titleLabel = UILabel()
    private let handleLabel = UILabel()
    private let chevron = UIImageView()
    private var avatarSize: NSLayoutConstraint!
    private var placeholderSize: NSLayoutConstraint!
    private var badgeSize: NSLayoutConstraint!
    private var badgeIconSize: NSLayoutConstraint!
    private var chevronSize: NSLayoutConstraint!
    private var profile: CircleXProfile?
    private var prefersHandle = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = Radius.control
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5

        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = .secondarySystemFill
        avatar.layer.borderWidth = 0.5
        avatarPlaceholder.contentMode = .scaleAspectFit
        avatarPlaceholder.tintColor = .secondaryLabel
        avatarPlaceholder.image = LucideIcon.uiImage(for: "person.circle.fill")
        badge.backgroundColor = .systemBackground
        badge.layer.borderWidth = 0.5
        badgeIcon.image = IconifyBrandIcon.uiImage(for: "x")
        badgeIcon.tintColor = .label
        badgeIcon.contentMode = .scaleAspectFit

        titleLabel.font = UIActionButton.controlFont
        titleLabel.adjustsFontForContentSizeCategory = true
        handleLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        handleLabel.adjustsFontForContentSizeCategory = true
        handleLabel.textColor = .secondaryLabel
        handleLabel.lineBreakMode = .byTruncatingMiddle
        chevron.image = LucideIcon.uiImage(for: "chevron.forward")
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit

        let text = UIStackView(arrangedSubviews: [titleLabel, handleLabel])
        text.axis = .vertical
        text.spacing = Spacing.xxSmall
        text.alignment = .leading
        let row = UIStackView(arrangedSubviews: [avatar, text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Spacing.small
        row.isUserInteractionEnabled = false
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for view in [row, avatarPlaceholder, badge, badgeIcon] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(row)
        avatar.addSubview(avatarPlaceholder)
        addSubview(badge)
        badge.addSubview(badgeIcon)
        badge.isUserInteractionEnabled = false

        avatarSize = avatar.widthAnchor.constraint(equalToConstant: 40)
        placeholderSize = avatarPlaceholder.widthAnchor.constraint(equalToConstant: 25)
        badgeSize = badge.widthAnchor.constraint(equalToConstant: 16)
        badgeIconSize = badgeIcon.widthAnchor.constraint(equalToConstant: 9)
        chevronSize = chevron.widthAnchor.constraint(equalToConstant: IconSize.caption)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.medium),
            trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: Spacing.medium),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            avatarSize,
            placeholderSize,
            avatar.heightAnchor.constraint(equalTo: avatar.widthAnchor),
            avatarPlaceholder.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            avatarPlaceholder.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            avatarPlaceholder.heightAnchor.constraint(equalTo: avatarPlaceholder.widthAnchor),
            badgeSize,
            badge.heightAnchor.constraint(equalTo: badge.widthAnchor),
            badge.trailingAnchor.constraint(equalTo: avatar.trailingAnchor),
            badge.bottomAnchor.constraint(equalTo: avatar.bottomAnchor),
            badgeIconSize,
            badgeIcon.heightAnchor.constraint(equalTo: badgeIcon.widthAnchor),
            badgeIcon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            badgeIcon.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            chevronSize,
            chevron.heightAnchor.constraint(equalTo: chevron.widthAnchor),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .link
        accessibilityHint = String(localized: "Opens in your browser")
        accessibilityIdentifier = "circle-x-profile-row"
        addAction(UIAction { [weak self] _ in
            guard let url = self?.profile?.url else { return }
            self?.onOpen(url)
        }, for: .primaryActionTriggered)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (view: CircleXProfileCardView, _) in
            view.applyMetrics()
        }
        applyMetrics()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(profile: CircleXProfile, prefersHandle: Bool) {
        let avatarChanged = profile.avatarURL != self.profile?.avatarURL || self.profile == nil
        self.profile = profile
        self.prefersHandle = prefersHandle
        if prefersHandle {
            titleLabel.attributedText = nil
            titleLabel.text = "@\(profile.handle)"
            titleLabel.textColor = .label
            titleLabel.lineBreakMode = .byTruncatingMiddle
            handleLabel.isHidden = true
        } else {
            titleLabel.attributedText = Self.dimmedDisplayName(profile.displayName)
            titleLabel.lineBreakMode = .byTruncatingTail
            handleLabel.text = "@\(profile.handle)"
            handleLabel.isHidden = false
        }
        accessibilityLabel = String(localized: "X profile, \(profile.displayName), @\(profile.handle)")
        if avatarChanged { loadAvatar(profile.avatarURL) }
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }

    private func applyMetrics() {
        let size = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 40)
        avatarSize.constant = size
        badgeSize.constant = size * 0.4
        avatar.layer.cornerRadius = size / 2
        badge.layer.cornerRadius = size * 0.2
        let bodyScale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        // `LucideIcon(size:)` scales its size with Dynamic Type again.
        placeholderSize.constant = LucideIcon.scaledDimension(size * 0.62, scale: bodyScale)
        badgeIconSize.constant = LucideIcon.scaledDimension(9, scale: bodyScale)
        chevronSize.constant = LucideIcon.scaledDimension(IconSize.caption, scale: bodyScale)
        let hairline = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
        layer.borderColor = hairline
        avatar.layer.borderColor = hairline
        badge.layer.borderColor = hairline
        if let profile, !prefersHandle {
            titleLabel.attributedText = Self.dimmedDisplayName(profile.displayName)
        }
    }

    private func loadAvatar(_ url: URL?) {
        avatar.kf.cancelDownloadTask()
        avatar.image = nil
        avatarPlaceholder.isHidden = false
        guard let url = url?.highResolutionXProfileImageURL else { return }
        avatar.kf.setImage(
            with: url,
            options: [
                .targetCache(RemoteImagePipeline.cache(for: .profileImages)),
                .cacheOriginalImage,
                .diskCacheExpiration(.never),
                .waitForCache,
            ]
        ) { [weak self] result in
            if case .success = result { self?.avatarPlaceholder.isHidden = true }
        }
    }

    /// The name before an "@" in full color, the rest dimmed, as X shows a
    /// display name such as "Kasei @ Day 1".
    static func dimmedDisplayName(_ displayName: String) -> NSAttributedString {
        guard let atIndex = displayName.firstIndex(of: "@") else {
            return NSAttributedString(string: displayName, attributes: [.foregroundColor: UIColor.label])
        }
        let leading = displayName[..<atIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let trailing = displayName[atIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
        if leading.isEmpty {
            return NSAttributedString(string: trailing, attributes: [.foregroundColor: UIColor.secondaryLabel])
        }
        let text = NSMutableAttributedString(string: leading, attributes: [.foregroundColor: UIColor.label])
        text.append(NSAttributedString(string: " \(trailing)", attributes: [.foregroundColor: UIColor.secondaryLabel]))
        return text
    }
}

/// The circle's other links (pixiv, website, Circle.ms) as chips that wrap,
/// in UIKit (`CircleDetailExternalLinksRow` in SwiftUI).
@MainActor
final class CircleLinkChipsView: UIView {
    var onOpen: (URL) -> Void = { _ in }

    private var chips: [CircleLinkChip] = []
    private var links: [CircleExternalLink] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "circle-external-links"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(links: [CircleExternalLink]) {
        guard links != self.links else { return }
        self.links = links
        chips.forEach { $0.removeFromSuperview() }
        chips = links.map { link in
            let chip = CircleLinkChip(link: link)
            chip.addAction(UIAction { [weak self] _ in self?.onOpen(link.url) }, for: .primaryActionTriggered)
            addSubview(chip)
            return chip
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrangementWithFrames(width: bounds.width).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let (height, frames) = arrangementWithFrames(width: bounds.width)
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

    private var lastHeight: CGFloat = -1

    /// `CircleTagFlowLayout` with 8 pt between chips and no gap between
    /// rows: each chip already pads itself to a 44 pt target.
    private func arrangementWithFrames(width: CGFloat) -> (height: CGFloat, frames: [CGRect]) {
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

/// One link chip: `ChipButtonStyle` (neutral) in UIKit, a 32 pt capsule
/// inside a 44 pt target.
@MainActor
private final class CircleLinkChip: UIControl {
    private let capsule = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let kind: CircleExternalLink.Kind

    init(link: CircleExternalLink) {
        kind = link.kind
        super.init(frame: .zero)
        capsule.backgroundColor = .secondarySystemGroupedBackground
        capsule.layer.borderWidth = 0.5
        capsule.isUserInteractionEnabled = false
        addSubview(capsule)
        icon.contentMode = .scaleAspectFit
        icon.tintColor = .label
        icon.image = Self.image(for: link.kind)
        capsule.addSubview(icon)
        label.text = String(localized: link.title)
        label.font = UIActionButton.controlFont
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        capsule.addSubview(label)

        isAccessibilityElement = true
        accessibilityTraits = .link
        accessibilityLabel = String(localized: link.title)
        accessibilityValue = link.preview
        accessibilityHint = String(localized: "Opens in your browser")
        accessibilityIdentifier = link.accessibilityIdentifier
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (chip: CircleLinkChip, _) in
            chip.capsule.layer.borderColor = UIColor.hairline.resolvedColor(with: chip.traitCollection).cgColor
        }
        capsule.layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var iconDimension: CGFloat {
        LucideIcon.scaledDimension(IconSize.inline, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1))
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

    private static func image(for kind: CircleExternalLink.Kind) -> UIImage? {
        switch kind {
        case .xProfile: IconifyBrandIcon.uiImage(for: "x")
        case .pixiv: IconifyBrandIcon.uiImage(for: "pixiv")
        case .website: LucideIcon.uiImage(for: "globe")
        case .circlems: LucideIcon.uiImage(for: "doc.richtext")
        }
    }
}
