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

    /// Without chrome, the row alone: no fill, no hairline, no padding, as
    /// above an item list post.
    private let hasChrome: Bool

    init(chrome: Bool = true) {
        hasChrome = chrome
        super.init(frame: .zero)
        if chrome {
            backgroundColor = .secondarySystemGroupedBackground
            layer.cornerRadius = Radius.control
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.5
        }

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
        if chrome {
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.medium),
                trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: Spacing.medium),
                row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
                row.centerYAnchor.constraint(equalTo: centerYAnchor),
                heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            ])
        } else {
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor),
                row.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        NSLayoutConstraint.activate([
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
        if chrome { accessibilityIdentifier = "circle-x-profile-row" }
        addAction(UIAction { [weak self] _ in
            guard let url = self?.profile?.url else { return }
            self?.onOpen(url)
        }, for: .touchUpInside)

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
            // Beside the cut on a narrow screen the chip is about 90 pt
            // wide for text: shrink the handle before it loses its middle.
            titleLabel.adjustsFontSizeToFitWidth = true
            titleLabel.minimumScaleFactor = 0.7
            handleLabel.isHidden = true
        } else {
            titleLabel.attributedText = Self.dimmedDisplayName(profile.displayName)
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.adjustsFontSizeToFitWidth = false
            handleLabel.text = "@\(profile.handle)"
            handleLabel.isHidden = false
        }
        applyLineLimits()
        accessibilityLabel = String(localized: "X profile, \(profile.displayName), @\(profile.handle)")
        if avatarChanged { loadAvatar(profile.avatarURL) }
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }

    /// At accessibility sizes a display name wraps: on one line beside the
    /// avatar it kept a single character ("の…").
    private func applyLineLimits() {
        let wraps = !prefersHandle && traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleLabel.numberOfLines = wraps ? 0 : 1
        titleLabel.lineBreakMode = wraps ? .byWordWrapping : (prefersHandle ? .byTruncatingMiddle : .byTruncatingTail)
    }

    private func applyMetrics() {
        // The avatar grows with the text up to 64 pt. Past that it took a
        // third of the row at the largest sizes and left the name and the
        // handle a few characters.
        let size = min(UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 40), 64)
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
        if hasChrome { layer.borderColor = hairline }
        avatar.layer.borderColor = hairline
        badge.layer.borderColor = hairline
        if let profile, !prefersHandle {
            titleLabel.attributedText = Self.dimmedDisplayName(profile.displayName)
        }
        applyLineLimits()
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
final class CircleLinkChipsView: UIChipFlowView {
    var onOpen: (URL) -> Void = { _ in }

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
        setChips(links.map { link in
            let chip = UIChip(
                title: String(localized: link.title),
                image: Self.image(for: link.kind),
                iconSize: IconSize.inline,
                tone: .neutral
            )
            chip.accessibilityTraits = .link
            chip.accessibilityValue = link.preview
            chip.accessibilityHint = String(localized: "Opens in your browser")
            chip.accessibilityIdentifier = link.accessibilityIdentifier
            chip.addAction(UIAction { [weak self] _ in self?.onOpen(link.url) }, for: .touchUpInside)
            return chip
        })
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
