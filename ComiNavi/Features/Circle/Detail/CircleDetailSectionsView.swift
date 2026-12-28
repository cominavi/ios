import SwiftUI
import UIKit

/// The circle page's sections under the header. The ones not yet in UIKit
/// arrive as SwiftUI views and are shown in islands.
struct CircleDetailSectionsContent {
    var sharedPlans: AnyView?
    var tags: [String]
    var onOpenTag: (String) -> Void
    /// Favorite settings, for a favorite circle.
    var userPlan: (model: CircleUserPlanModel, labels: FavoriteColorLabelStore)?
    /// Public reports that the circle will not attend; the notice shows the
    /// first.
    var withdrawal: [CatalogAttendanceClaim]
    /// The post that says the circle attends, when it has no item list post.
    var attendancePost: CatalogAttendanceClaim?
    /// The item list posts.
    var shinagaki: [CatalogShinagakiPost]
    /// The items read from the posts' pictures, by post.
    var itemLists: [String: ShinagakiItemList]
    var itemPlan: CircleItemPlan?
    /// Shows a post's match confidence sheet.
    var onShowConfidence: (CatalogShinagakiPost) -> Void
    var about: CircleDetailAbout?
    var hasLoadedDetails: Bool
    var onShowDataSources: () -> Void

    /// True once details have loaded and the circle has no tags, post or
    /// About text, so the page explains the gap instead of ending blank.
    var showsEmptyState: Bool {
        hasLoadedDetails && tags.isEmpty && shinagaki.isEmpty && attendancePost == nil && about == nil
    }
}

/// The About section's text: the publication, the description, the memo.
struct CircleDetailAbout: Equatable {
    var publication: String?
    var description: String?
    var memo: String?
}

/// The sections, 24 pt apart, with 20 pt under the last.
@MainActor
final class CircleDetailSectionsView: UIView {
    var wrapEnvironment: (AnyView) -> AnyView = { $0 } {
        didSet { shinagaki?.wrapEnvironment = wrapEnvironment }
    }
    /// Presents the item list's sheets.
    var present: (UIViewController) -> Void = { _ in } {
        didSet { shinagaki?.present = present }
    }

    private let stack = UIStackView()
    private let sharedPlans = SwiftUIIsland()
    // The sections a circle may not have are built the first time they
    // show, not on every push: a hidden view still costs its creation and
    // its constraints.
    private var tags: CircleDetailTagsSection?
    private var userPlan: CircleFavoriteSettingsSection?
    private var withdrawal: CircleWithdrawalNoticeView?
    private var attendancePost: CircleAttendancePostSection?
    private var shinagaki: CircleShinagakiSectionView?
    private var about: CircleDetailAboutSection?
    private var emptyState: UIInlineBanner?
    private let dataSources = CircleDetailDataSourcesButton()
    private var onShowDataSources: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Spacing.sectionGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: Spacing.xLarge),
        ])
        // A plain UIControl sends touchUpInside, never primaryActionTriggered.
        dataSources.addAction(UIAction { [weak self] _ in self?.onShowDataSources() }, for: .touchUpInside)
        for view in [sharedPlans.view, dataSources] {
            stack.addArrangedSubview(view)
        }
        for island in [sharedPlans] {
            setUpSpacing(island)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Adds the islands' controllers to `parent`.
    func attach(to parent: UIViewController) {
        for island in [sharedPlans] {
            island.attach(to: parent)
        }
    }

    func update(_ content: CircleDetailSectionsContent) {
        show(content.sharedPlans, in: sharedPlans)
        section(\.tags, shows: !content.tags.isEmpty, make: CircleDetailTagsSection.init)?
            .update(tags: content.tags, onOpen: content.onOpenTag)
        if let plan = content.userPlan {
            section(\.userPlan, shows: true, make: CircleFavoriteSettingsSection.init)?
                .update(model: plan.model, labels: plan.labels)
        } else {
            section(\.userPlan, shows: false, make: CircleFavoriteSettingsSection.init)
        }
        let claim = section(\.withdrawal, shows: !content.withdrawal.isEmpty, make: CircleWithdrawalNoticeView.init)
        if let first = content.withdrawal.first { claim?.update(first) }
        let attendance = section(
            \.attendancePost,
            shows: content.attendancePost != nil,
            make: CircleAttendancePostSection.init
        )
        if let post = content.attendancePost { attendance?.update(post) }
        if let shinagaki = section(\.shinagaki, shows: !content.shinagaki.isEmpty, make: {
            let view = CircleShinagakiSectionView()
            view.wrapEnvironment = wrapEnvironment
            view.present = present
            return view
        }) {
            shinagaki.onShowConfidence = content.onShowConfidence
            shinagaki.update(posts: content.shinagaki, itemLists: content.itemLists, plan: content.itemPlan)
        }
        let about = section(\.about, shows: content.about != nil, make: CircleDetailAboutSection.init)
        if let text = content.about { about?.update(text) }
        section(\.emptyState, shows: content.showsEmptyState) {
            let banner = UIInlineBanner(
                message: String(localized: "No item list or tags for this circle yet."),
                icon: "info.circle"
            )
            banner.accessibilityIdentifier = "circle-detail-empty-state"
            return banner
        }
        onShowDataSources = content.onShowDataSources
    }

    /// The section in `slot`, shown or hidden. It is built and put in its
    /// place in the stack the first time it shows; until then it is nil.
    @discardableResult
    private func section<Section: UIView>(
        _ slot: ReferenceWritableKeyPath<CircleDetailSectionsView, Section?>,
        shows: Bool,
        make: () -> Section
    ) -> Section? {
        if self[keyPath: slot] == nil, shows {
            let view = make()
            self[keyPath: slot] = view
            // The order of the sections; the ones not yet built are nil.
            let order: [UIView?] = [
                sharedPlans.view, tags, userPlan, withdrawal, attendancePost,
                shinagaki, about, emptyState, dataSources,
            ]
            let index = order.compactMap(\.self).firstIndex(of: view) ?? stack.arrangedSubviews.count
            stack.insertArrangedSubview(view, at: index)
        }
        let view = self[keyPath: slot]
        view?.isHidden = !shows
        return view
    }

    /// An island whose SwiftUI draws nothing (the shared plan sections of a
    /// circle in no plan) has no height and, as in a VStack, no gap after it.
    private func setUpSpacing(_ island: SwiftUIIsland) {
        // Islands start with no height.
        stack.setCustomSpacing(0, after: island.view)
        var previousHeight: CGFloat = 0
        island.onHeightChange = { [weak self, weak island] height in
            guard let self, let island else { return }
            let spacing: CGFloat = height < 0.5 ? 0 : Spacing.sectionGap
            stack.setCustomSpacing(spacing, after: island.view)
            let delta = height + spacing - previousHeight
            previousHeight = height + spacing
            // Adding or undoing from an item list changes the plan section
            // above it. Keep the same rows under the reader's finger.
            guard let shinagaki, let scroll = enclosingScrollView, window != nil,
                  shinagaki.convert(CGPoint.zero, to: scroll).y < scroll.contentOffset.y + scroll.adjustedContentInset.top
            else { return }
            scroll.contentOffset.y += delta
        }
    }

    private func show(_ view: AnyView?, in island: SwiftUIIsland) {
        island.view.isHidden = view == nil
        if let view { island.setContent(wrapEnvironment(view)) }
    }
}

// MARK: - Section

/// `CircleDetailSection` in UIKit: a title over a card.
@MainActor
class UICardSection: UIView {
    let card = UICardView()
    private let titleLabel = UILabel()

    init(title: String, contentPadding: CGFloat = Spacing.cardPadding) {
        super.init(frame: .zero)
        titleLabel.text = title
        titleLabel.font = .textStyle(.title3, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        card.padding = contentPadding
        let stack = UIStackView(arrangedSubviews: [titleLabel, card])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Spacing.medium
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
}

/// `.surface(.card)` in UIKit: the grouped fill, a 16 pt continuous corner,
/// a hairline, and padding around `content`.
@MainActor
class UICardView: UIView {
    let content = UIView()
    var padding: CGFloat = Spacing.cardPadding {
        didSet { insets.forEach { $0.constant = padding } }
    }

    private var insets: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = Radius.card
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        insets = [
            content.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: padding),
            bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: padding),
        ]
        NSLayoutConstraint.activate(insets)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: UICardView, _) in
            view.layer.borderColor = UIColor.hairline.resolvedColor(with: view.traitCollection).cgColor
        }
        layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Pins `view` to the padded content area.
    func setContent(_ view: UIView) {
        content.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: content.topAnchor),
            view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
    }
}

// MARK: - Tags

/// The circle's tags as accent-tinted chips that wrap. A tag opens the
/// page of circles with it.
@MainActor
private final class CircleDetailTagsSection: UICardSection {
    private let flow = UIChipFlowView()
    private var tags: [String] = []
    private var onOpen: (String) -> Void = { _ in }

    init() {
        super.init(title: String(localized: "Tags"))
        card.setContent(flow)
        accessibilityIdentifier = "circle-tags-section"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(tags: [String], onOpen: @escaping (String) -> Void) {
        self.onOpen = onOpen
        guard tags != self.tags else { return }
        self.tags = tags
        let image = LucideIcon.uiImage(for: "tag")
        flow.setChips(tags.map { tag in
            // A tag is a data value: one line, cut in the middle.
            let chip = UIChip(title: tag, image: image, iconSize: IconSize.caption, tone: .accentTint)
            chip.truncation = .byTruncatingMiddle
            chip.accessibilityTraits = .button
            chip.accessibilityHint = String(localized: "Shows circles with this tag")
            chip.addAction(UIAction { [weak self] _ in self?.onOpen(tag) }, for: .touchUpInside)
            return chip
        })
    }
}

// MARK: - About

/// The About section: the publication as a labeled value, then the
/// description and the memo, which can be selected and copied.
@MainActor
private final class CircleDetailAboutSection: UICardSection {
    private let rows = UIStackView()
    private let publication = UILabeledValueView(label: String(localized: "Publication"))
    private let descriptionText = UISelectableText()
    private let memoText = UISelectableText()
    private var current: CircleDetailAbout?

    init() {
        super.init(title: String(localized: "About"))
        rows.axis = .vertical
        rows.alignment = .fill
        rows.spacing = Spacing.medium
        descriptionText.font = .textStyle(.body)
        descriptionText.textColor = .label
        memoText.font = .textStyle(.subheadline)
        memoText.textColor = .secondaryLabel
        for view in [publication, descriptionText, memoText] {
            rows.addArrangedSubview(view)
        }
        card.setContent(rows)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ about: CircleDetailAbout) {
        guard about != current else { return }
        current = about
        publication.isHidden = about.publication == nil
        publication.value = about.publication ?? ""
        descriptionText.isHidden = about.description == nil
        descriptionText.text = about.description
        memoText.isHidden = about.memo == nil
        memoText.text = about.memo
    }
}

/// `LabeledContent` outside a form: the label on the leading side, the
/// value in secondary color on the trailing side. When both do not fit on
/// one line, the narrower takes at most half the width, as an HStack shares
/// it, and both wrap. At accessibility sizes the value goes under the label:
/// side by side, "Publication" broke as "Publi-cation" beside a column of
/// two or three characters a line.
@MainActor
final class UILabeledValueView: UIView {
    private let labelView = UILabel()
    private let valueView = UILabel()
    /// The gap between the label and the value: the spacer's minimum length.
    private let gap: CGFloat = 8

    var value: String {
        get { valueView.text ?? "" }
        set {
            valueView.text = newValue
            accessibilityLabel = "\(labelView.text ?? ""), \(newValue)"
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    init(label: String) {
        super.init(frame: .zero)
        for view in [labelView, valueView] {
            view.font = .textStyle(.body)
            view.adjustsFontForContentSizeCategory = true
            view.numberOfLines = 0
            addSubview(view)
        }
        labelView.attributedText = Self.hyphenated(label)
        labelView.textColor = .label
        valueView.textColor = .secondaryLabel
        // The value sits at the trailing edge; its lines align leading,
        // as `Text` does by default.
        valueView.textAlignment = .natural
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: layout(width: bounds.width).height)
    }

    private var lastWidth: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        let result = layout(width: bounds.width)
        labelView.frame = result.label
        valueView.frame = result.value
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        invalidateIntrinsicContentSize()
    }

    private func layout(width: CGFloat) -> (label: CGRect, value: CGRect, height: CGFloat) {
        guard width > 0 else { return (.zero, .zero, 0) }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
            let labelHeight = labelView.sizeThatFits(fitting).height
            let valueHeight = valueView.sizeThatFits(fitting).height
            let valueY = labelHeight + Spacing.xxSmall
            return (
                CGRect(x: 0, y: 0, width: width, height: labelHeight),
                CGRect(x: 0, y: valueY, width: width, height: valueHeight),
                valueY + valueHeight
            )
        }
        let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let labelIdeal = labelView.sizeThatFits(unlimited).width
        let valueIdeal = valueView.sizeThatFits(unlimited).width
        let available = width - gap
        var labelWidth = labelIdeal
        var valueWidth = valueIdeal
        if labelIdeal + valueIdeal > available {
            // The less flexible child is offered half first and keeps what
            // it needs of it; the other takes the rest.
            if labelIdeal <= valueIdeal {
                labelWidth = min(labelIdeal, available / 2)
                valueWidth = available - labelWidth
            } else {
                valueWidth = min(valueIdeal, available / 2)
                labelWidth = available - valueWidth
            }
        }
        let labelHeight = labelView.sizeThatFits(CGSize(width: labelWidth, height: .greatestFiniteMagnitude)).height
        let valueFits = valueView.sizeThatFits(CGSize(width: valueWidth, height: .greatestFiniteMagnitude))
        let valueX = width - valueFits.width
        // An HStack centers its children vertically.
        let height = max(labelHeight, valueFits.height)
        return (
            CGRect(x: 0, y: (height - labelHeight) / 2, width: labelWidth, height: labelHeight),
            CGRect(x: valueX, y: (height - valueFits.height) / 2, width: valueFits.width, height: valueFits.height),
            height
        )
    }

    private static func hyphenated(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.usesDefaultHyphenation = true
        return NSAttributedString(string: text, attributes: [.paragraphStyle: style])
    }
}

/// Text that offers Copy on a long press, as `.textSelection(.enabled)`
/// does on iOS. A label, not a text view, so it draws and measures as
/// SwiftUI's `Text` does.
@MainActor
final class UISelectableText: UILabel, UIEditMenuInteractionDelegate {
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    init() {
        super.init(frame: .zero)
        numberOfLines = 0
        adjustsFontForContentSizeCategory = true
        // A description can be thousands of characters, taller than the
        // screen; draw it off the main thread.
        layer.drawsAsynchronously = true
        isUserInteractionEnabled = true
        addInteraction(editMenu)
        addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(showMenu(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var canBecomeFirstResponder: Bool { true }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(copy(_:))
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = text
    }

    @objc private func showMenu(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        becomeFirstResponder()
        let point = gesture.location(in: self)
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }
}

// MARK: - Banner and footer

/// `InlineBanner` in UIKit: an icon on the first line of a secondary
/// message, in a card.
@MainActor
final class UIInlineBanner: UICardView {
    enum Tone {
        case info
        case warning
    }

    init(message: String, icon: String, tone: Tone = .info) {
        super.init(frame: .zero)
        let iconView = UIImageView(image: LucideIcon.uiImage(for: icon))
        iconView.tintColor = tone == .warning ? .systemOrange : .secondaryLabel
        iconView.contentMode = .scaleAspectFit
        let label = UILabel()
        label.text = message
        label.font = .textStyle(.subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        let row = UIView()
        for view in [iconView, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        let size = iconView.widthAnchor.constraint(equalToConstant: Self.iconDimension)
        NSLayoutConstraint.activate([
            size,
            iconView.heightAnchor.constraint(equalTo: iconView.widthAnchor),
            iconView.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            // The icon's bottom sits on the message's first baseline.
            iconView.bottomAnchor.constraint(equalTo: label.firstBaselineAnchor),
            iconView.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: Spacing.iconToText),
            label.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            label.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
        // Whichever of the two reaches higher sets the row's top.
        for view in [iconView, label] {
            let snug = view.topAnchor.constraint(equalTo: row.topAnchor)
            snug.priority = .defaultLow
            snug.isActive = true
        }
        setContent(row)
        isAccessibilityElement = true
        accessibilityLabel = message
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (_: UIInlineBanner, _) in
            size.constant = Self.iconDimension
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static var iconDimension: CGFloat {
        LucideIcon.scaledDimension(IconSize.inline, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1))
    }
}

/// The page's footer link to where the circle's information came from: a
/// tertiary action with a database glyph, centered.
@MainActor
private final class CircleDetailDataSourcesButton: UIControl {
    private let row = UIStackView()

    init() {
        super.init(frame: .zero)
        let accent = UIColor(named: "AccentColor") ?? .tintColor
        let icon = UIImageView(image: LucideIcon.uiImage(for: "database"))
        icon.tintColor = accent
        icon.contentMode = .scaleAspectFit
        let dimension = LucideIcon.scaledDimension(
            IconSize.caption,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        )
        let label = UILabel()
        label.text = String(localized: "Data sources")
        label.font = .textStyle(.footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = accent
        row.addArrangedSubview(icon)
        row.addArrangedSubview(label)
        row.spacing = Spacing.xSmall
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: dimension),
            icon.heightAnchor.constraint(equalToConstant: dimension),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            heightAnchor.constraint(greaterThanOrEqualTo: row.heightAnchor, constant: 2 * Spacing.small),
        ])
        tintAdjustmentMode = .normal
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Data sources")
        accessibilityHint = String(localized: "Shows where this circle's information came from")
        accessibilityIdentifier = "circle-data-sources-button"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Withdrawal notice

/// A public report that the circle will not attend, in a red-tinted card:
/// the title with the report's confidence, what it means, and a link to
/// the post.
@MainActor
private final class CircleWithdrawalNoticeView: UIView {
    private let title = UILucideLabel(icon: "person.crop.circle.badge.xmark", font: .textStyle(.headline))
    private let confidence = UIStatusBadge()
    private let message = UILabel()
    private let evidence = UITertiaryLinkButton(
        title: String(localized: "View attendance evidence on X"),
        icon: "arrow.up.right"
    )
    private let border = CAShapeLayer()
    private var postURL: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // A destructive-status card: the red tint replaces the grouped fill.
        backgroundColor = UIColor.systemRed.withAlphaComponent(0.08)
        layer.cornerRadius = Radius.card
        layer.cornerCurve = .continuous
        border.fillColor = nil
        border.lineWidth = 0.5
        layer.addSublayer(border)

        title.text = String(localized: "Reported not attending")
        title.tintColor = .systemRed
        title.textColor = .systemRed
        message.text = String(localized: "A public X post says this allocated circle will not attend. Its official catalog placement remains shown.")
        message.font = .textStyle(.subheadline)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.numberOfLines = 0
        evidence.accessibilityHint = String(localized: "Opens the original public post")
        evidence.addAction(UIAction { [weak self] _ in
            if let url = self?.postURL { UIApplication.shared.open(url) }
        }, for: .touchUpInside)

        let header = UIView()
        for view in [title, confidence] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
        }
        confidence.setContentCompressionResistancePriority(.required, for: .horizontal)
        confidence.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            confidence.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: Spacing.small),
            confidence.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
            // The title takes the free width, so the badge sits at the end.
            confidence.trailingAnchor.constraint(equalTo: header.trailingAnchor).withPriority(.defaultHigh),
            confidence.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
        ])
        for view in [title, confidence] as [UIView] {
            view.topAnchor.constraint(greaterThanOrEqualTo: header.topAnchor).isActive = true
            view.bottomAnchor.constraint(lessThanOrEqualTo: header.bottomAnchor).isActive = true
            view.topAnchor.constraint(equalTo: header.topAnchor).withPriority(.defaultLow).isActive = true
            view.bottomAnchor.constraint(equalTo: header.bottomAnchor).withPriority(.defaultLow).isActive = true
        }

        let linkRow = UIView()
        evidence.translatesAutoresizingMaskIntoConstraints = false
        linkRow.addSubview(evidence)
        NSLayoutConstraint.activate([
            evidence.topAnchor.constraint(equalTo: linkRow.topAnchor),
            evidence.bottomAnchor.constraint(equalTo: linkRow.bottomAnchor),
            evidence.leadingAnchor.constraint(equalTo: linkRow.leadingAnchor),
            evidence.trailingAnchor.constraint(lessThanOrEqualTo: linkRow.trailingAnchor),
        ])

        let column = UIStackView(arrangedSubviews: [header, message, linkRow])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.small
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.cardPadding),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.cardPadding),
            trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: Spacing.cardPadding),
            bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: Spacing.cardPadding),
        ])
        accessibilityIdentifier = "circle-withdrawal-notice"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CircleWithdrawalNoticeView, _) in
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ claim: CatalogAttendanceClaim) {
        postURL = claim.postURL
        confidence.update(title: String(localized: claim.confidence.title))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A stroke inside the edge, as `strokeBorder`.
        border.frame = bounds
        border.path = UIBezierPath(
            roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
            cornerRadius: Radius.card - 0.25
        ).cgPath
        border.strokeColor = UIColor.systemRed.withAlphaComponent(0.24).resolvedColor(with: traitCollection).cgColor
    }
}
