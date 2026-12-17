import UIKit

/// The callout of the tapped event layer features or base map facilities:
/// one card docked at the bottom of the Map screen (cominavi/cominavi#106
/// W2.3+W2.4). It is as wide as the screen less its margins on an iPhone in
/// portrait, with the level switcher and the location buttons lifted over
/// it, and `ReadableWidth.floatingCard` wide at the bottom leading corner on
/// iPad and in landscape (`MapViewController` lays it out).
///
/// The surface is opaque, not glass: the colours of the map do not show
/// through the text, and the card adds no blur pass while the map moves.
/// A long detail scrolls inside `maxHeight`, so the close button stays in
/// view. A swipe down, the close button, a tap on the map and the VoiceOver
/// escape gesture close it.
@MainActor
final class MapFeatureCalloutView: UIView {
    /// Called once the card is open or closed, to move the controls.
    var onVisibilityChange: (_ isShown: Bool, _ animated: Bool) -> Void = { _, _ in }
    /// Called after each layout, when the card may have changed its size.
    var onLayout: () -> Void = {}
    /// The tallest the card can be; the view controller measures it.
    var maxHeight: CGFloat? {
        didSet { if maxHeight != oldValue { setNeedsLayout() } }
    }

    private let state: MapScreenState
    private var model: MapScreenModel { state.model }
    private let card = UIView()
    private let scroll = UIScrollView()
    private let list = UIStackView()
    private let close = MapCalloutCloseButton()
    private var scrollHeight: NSLayoutConstraint!
    private var details: [EventLayerFeatureDetail] = []
    private var timelineRows: [MapTimelineRow] = []
    private(set) var isShown = false
    /// New details: flash the scroll bar if they do not fit.
    private var needsScrollHint = false
    /// Rechecks the event features as the clock passes a time window, as
    /// the map does: a detail shows only while its feature draws.
    private var clock: Timer?

    private static let padding = Spacing.large
    private static let cornerRadius = Radius.panel

    init(state: MapScreenState) {
        self.state = state
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        // The shadow is on this view, along `shadowPath`; the card clips.
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 4)
        card.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground
        }
        card.layer.cornerRadius = Self.cornerRadius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        list.axis = .vertical
        list.spacing = Spacing.medium
        list.alignment = .fill
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(list)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        scroll.isAccessibilityElement = false
        scroll.accessibilityIdentifier = "map-event-feature-callout"
        close.accessibilityIdentifier = "map-event-feature-callout-close"
        close.addAction(UIAction { [weak self] _ in self?.closeCallout() }, for: .touchUpInside)
        card.addSubview(scroll)
        card.addSubview(close)
        scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        let pad = Self.padding
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollHeight,
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
            // The 44 pt target reaches to 6 pt from the corner; the visible
            // circle sits as far from the top as from the trailing edge.
            close.topAnchor.constraint(equalTo: card.topAnchor, constant: Spacing.xSmall + 2),
            close.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -(Spacing.xSmall + 2)),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])

        let swipe = UIPanGestureRecognizer(target: self, action: #selector(swipe(_:)))
        swipe.delegate = self
        addGestureRecognizer(swipe)

        updateBorder()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: State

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
        let showsEventFeatures = isReady && !state.selectedEventFeatureIDs.isEmpty
        let eventDetails = showsEventFeatures ? state.selectedEventFeatures(at: .now) : []
        let venueDetails = isReady && !state.selectedVenueFacilityIDs.isEmpty ? state.selectedVenueFacilities : []
        update(eventDetails + venueDetails)
        let focused = state.focusedEventFeatureID
        for row in timelineRows {
            row.dimmed = focused != nil && row.featureID != focused
        }
        if showsEventFeatures, clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
        } else if !showsEventFeatures {
            clock?.invalidate()
            clock = nil
        }
    }

    private func update(_ details: [EventLayerFeatureDetail]) {
        guard details != self.details else { return }
        let wasEmpty = self.details.isEmpty
        self.details = details
        guard !details.isEmpty else {
            setShown(false)
            return
        }
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        timelineRows = []
        // Several event features under one tap are one place with a time
        // line for the shown day, by time (cominavi/cominavi#106 W4.1).
        // A group of base map facilities has no times, so it stays a list.
        if details.count > 1, details.allSatisfy({ $0.information != nil }) {
            let heading = UILabel.mapWrapping(.textStyle(.title3, weight: .semibold), color: .label)
            heading.text = String(
                localized: "This Spot on Day \(state.eventLayerDay)",
                comment: "Heading of a map callout that lists, by time, what one tapped place is used for on the shown event day"
            )
            heading.accessibilityTraits = .header
            let header = UIStackView(arrangedSubviews: [heading])
            header.isLayoutMarginsRelativeArrangement = true
            header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: closeInset)
            list.addArrangedSubview(header)
            let rows = UIStackView()
            rows.axis = .vertical
            let sorted = details.sorted(by: EventLayerFeatureDetail.timeOrder)
            for (index, detail) in sorted.enumerated() {
                let row = MapTimelineRow(detail: detail, isLast: index == sorted.count - 1)
                // A tap on a row outlines only its feature on the map; a
                // second tap outlines them all again.
                row.onTap = { [weak self] in
                    guard let state = self?.state else { return }
                    state.focusedEventFeatureID = state.focusedEventFeatureID == detail.id ? nil : detail.id
                }
                timelineRows.append(row)
                rows.addArrangedSubview(row)
            }
            list.addArrangedSubview(rows)
        } else {
            for (index, detail) in details.enumerated() {
                if index > 0 { list.addArrangedSubview(UIView.mapSeparator()) }
                // The first entry leaves room for the close button.
                list.addArrangedSubview(MapFeatureDetailView(detail: detail, trailingInset: index == 0 ? closeInset : 0))
            }
        }
        // The event features of one callout come from one layer, so the
        // statement shows once, under their sources: the only date in the
        // callout (cominavi/cominavi#106 W2.2).
        if let information = details.lazy.compactMap(\.information).first {
            let label = UILabel.mapWrapping(.preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
            label.text = information
            label.accessibilityIdentifier = "map-event-feature-information"
            list.addArrangedSubview(label)
        }
        scroll.contentOffset = .zero
        needsScrollHint = true
        setNeedsLayout()
        if wasEmpty || !isShown {
            setShown(true)
        } else if window != nil, !UIAccessibility.isReduceMotionEnabled {
            // Another feature: the card grows or shrinks to it.
            UIView.animate(withDuration: 0.2) { self.superview?.layoutIfNeeded() }
        }
    }

    /// How far the first entry keeps from the trailing edge: the close
    /// button less the padding it shares.
    private var closeInset: CGFloat {
        HitArea.minimum + Spacing.xSmall + 2 - Self.padding + Spacing.xSmall
    }

    // MARK: Showing

    private var showGeneration = 0

    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        showGeneration += 1
        let generation = showGeneration
        let animated = window != nil
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let offscreen = CGAffineTransform(translationX: 0, y: reduceMotion ? 0 : bounds.height / 2 + Spacing.xLarge)
        if shown {
            isHidden = false
            onVisibilityChange(true, animated)
            superview?.layoutIfNeeded()
            if animated {
                alpha = 0
                transform = offscreen
                UIView.animate(
                    withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0
                ) {
                    self.alpha = 1
                    self.transform = .identity
                }
            }
            UIAccessibility.post(notification: .layoutChanged, argument: list.arrangedSubviews.first)
        } else {
            clock?.invalidate()
            clock = nil
            let finish = {
                guard self.showGeneration == generation else { return }
                self.isHidden = true
                self.alpha = 1
                self.transform = .identity
            }
            guard animated else {
                finish()
                onVisibilityChange(false, false)
                return
            }
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
                self.alpha = 0
                self.transform = offscreen
            } completion: { _ in
                finish()
            }
            onVisibilityChange(false, true)
        }
    }

    private func closeCallout() {
        state.selectedEventFeatureIDs = []
        state.selectedVenueFacilityIDs = []
    }

    override func accessibilityPerformEscape() -> Bool {
        closeCallout()
        return true
    }

    // MARK: Swipe down

    @objc private func swipe(_ gesture: UIPanGestureRecognizer) {
        let translation = max(0, gesture.translation(in: self).y)
        switch gesture.state {
        case .changed:
            transform = CGAffineTransform(translationX: 0, y: translation)
        case .ended:
            let velocity = gesture.velocity(in: self).y
            if translation > min(80, bounds.height / 3) || velocity > 800 {
                closeCallout()
            } else {
                fallthrough
            }
        case .cancelled, .failed:
            UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                self.transform = .identity
            }
        default:
            break
        }
    }

    // MARK: Layout

    private func updateBorder() {
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.24).resolvedColor(with: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.cornerRadius).cgPath
        // As tall as the details, and no taller than `maxHeight`; longer
        // details scroll.
        list.layoutIfNeeded()
        let content = list.systemLayoutSizeFitting(
            CGSize(width: scroll.bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let available = maxHeight.map { max(HitArea.minimum, $0 - 2 * Self.padding) } ?? .greatestFiniteMagnitude
        let height = min(content, available)
        let scrolls = content > available
        // A detail that does not fit shows its scroll bar once, so the
        // rest is not taken for missing.
        if scrolls, !scroll.isScrollEnabled || needsScrollHint {
            needsScrollHint = false
            DispatchQueue.main.async { self.scroll.flashScrollIndicators() }
        }
        scroll.isScrollEnabled = scrolls
        if abs(scrollHeight.constant - height) > 0.5 {
            scrollHeight.constant = height
            super.layoutSubviews()
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.cornerRadius).cgPath
        }
        onLayout()
    }
}

extension MapFeatureCalloutView: UIGestureRecognizerDelegate {
    /// Only a downward drag, and in a scrolling detail only from its top.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gesture)
        }
        let velocity = pan.velocity(in: self)
        guard velocity.y > abs(velocity.x) else { return false }
        return !scroll.isScrollEnabled || scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 0.5
    }
}

// MARK: - Close button

/// The close button of the callout: a filled 30 pt circle with a bold
/// xmark, in a 44 pt target (cominavi/cominavi#106 W2.5).
@MainActor
final class MapCalloutCloseButton: UIControl {
    private let circle = UIView()
    private let glyph = UIImageView(image: LucideIcon.uiImage(for: "xmark"))
    private var glyphSize: [NSLayoutConstraint] = []

    static let circleSide: CGFloat = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        circle.backgroundColor = .tertiarySystemFill
        circle.layer.cornerRadius = Self.circleSide / 2
        circle.isUserInteractionEnabled = false
        circle.translatesAutoresizingMaskIntoConstraints = false
        glyph.tintColor = .label
        glyph.contentMode = .scaleAspectFit
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(circle)
        circle.addSubview(glyph)
        glyphSize = [
            glyph.widthAnchor.constraint(equalToConstant: IconSize.caption),
            glyph.heightAnchor.constraint(equalToConstant: IconSize.caption),
        ]
        NSLayoutConstraint.activate(glyphSize + [
            widthAnchor.constraint(equalToConstant: HitArea.minimum),
            heightAnchor.constraint(equalToConstant: HitArea.minimum),
            circle.widthAnchor.constraint(equalToConstant: Self.circleSide),
            circle.heightAnchor.constraint(equalToConstant: Self.circleSide),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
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
        didSet { circle.alpha = isHighlighted ? 0.5 : 1 }
    }

    /// 14 pt at the default size, and no larger than the circle allows.
    private func updateGlyphSize() {
        let side = min(
            Self.circleSide - 12,
            LucideIcon.scaledDimension(
                IconSize.caption,
                scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
            )
        )
        glyphSize.forEach { $0.constant = side }
    }
}

// MARK: - Entry

/// One feature of the callout: a kind chip, the title, the tickets and the
/// time, and the official source, which opens in the browser.
@MainActor
private final class MapFeatureDetailView: UIStackView {
    private let sourceURL: URL?

    init(detail: EventLayerFeatureDetail, trailingInset: CGFloat) {
        sourceURL = detail.sourceURL
        super.init(frame: .zero)
        axis = .vertical
        alignment = .leading
        spacing = Spacing.xSmall
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: trailingInset)
        let body = UIFont.preferredFont(forTextStyle: .subheadline)
        let meta = UIFont.preferredFont(forTextStyle: .footnote)

        let kind = MapKindChip()
        kind.text = detail.kind
        addArrangedSubview(kind)
        setCustomSpacing(Spacing.small, after: kind)
        let title = UILabel.mapWrapping(.textStyle(.title3, weight: .semibold), color: .label)
        title.text = detail.title
        title.accessibilityTraits = .header
        addArrangedSubview(title)
        for ticket in detail.tickets {
            let label = UILabel.mapWrapping(body, color: .label)
            label.text = ticket
            addArrangedSubview(label)
        }
        if let when = detail.when {
            let label = UILabel.mapWrapping(body, color: .label)
            label.text = when
            addArrangedSubview(label)
        }

        let sourceText = String(
            localized: "Source: \(detail.source)",
            comment: "On the event map: the official source of a feature, e.g. Source: comiket.co.jp, p. 18"
        )
        if detail.sourceURL != nil {
            // A label, not a button: a wrapped button title can draw past
            // its leading edge. The accent color and the underline of a
            // SwiftUI `Link`.
            let link = UILabel.mapWrapping(meta, color: UIColor(named: "AccentColor") ?? .tintColor)
            link.attributedText = NSAttributedString(
                string: sourceText,
                attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
            )
            link.isUserInteractionEnabled = true
            link.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openSource)))
            link.accessibilityTraits = .link
            link.accessibilityIdentifier = "map-event-feature-source"
            addArrangedSubview(link)
        } else {
            let label = UILabel.mapWrapping(meta, color: .secondaryLabel)
            label.text = sourceText
            addArrangedSubview(label)
        }
        setCustomSpacing(Spacing.small, after: arrangedSubviews[arrangedSubviews.count - 2])
        arrangedSubviews.forEach { $0.setContentCompressionResistancePriority(.required, for: .vertical) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func openSource() {
        guard let sourceURL else { return }
        UIApplication.shared.open(sourceURL)
    }
}

/// One row of the time line: a dot on a rail, the time window, the title,
/// what the feature is, its tickets and its source.
@MainActor
private final class MapTimelineRow: UIView {
    let featureID: String
    var onTap: () -> Void = {}
    /// Another row is the one the map outlines.
    var dimmed = false {
        didSet {
            guard dimmed != oldValue else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) {
                self.alpha = self.dimmed ? 0.45 : 1
            }
        }
    }
    private let sourceURL: URL?
    private let dot = UIView()
    private let rail = UIView()
    private let time: UILabel

    private static let dotSide: CGFloat = 10
    private static let railWidth: CGFloat = 2

    init(detail: EventLayerFeatureDetail, isLast: Bool) {
        featureID = detail.id
        sourceURL = detail.sourceURL
        time = UILabel.mapWrapping(.textStyle(.subheadline, weight: .semibold, monospacedDigits: true), color: .label)
        super.init(frame: .zero)
        let meta = UIFont.preferredFont(forTextStyle: .footnote)
        time.text = detail.windowText
        let title = UILabel.mapWrapping(.preferredFont(forTextStyle: .headline), color: .label)
        title.text = detail.title
        let kind = UILabel.mapWrapping(meta, color: .secondaryLabel)
        kind.text = detail.kind
        let content = UIStackView(arrangedSubviews: [time, title, kind])
        content.axis = .vertical
        content.alignment = .leading
        content.spacing = Spacing.xxSmall
        for ticket in detail.tickets {
            let label = UILabel.mapWrapping(meta, color: .label)
            label.text = ticket
            content.addArrangedSubview(label)
        }
        let sourceText = String(
            localized: "Source: \(detail.source)",
            comment: "On the event map: the official source of a feature, e.g. Source: comiket.co.jp, p. 18"
        )
        let source = UILabel.mapWrapping(meta, color: detail.sourceURL == nil ? .secondaryLabel : UIColor(named: "AccentColor") ?? .tintColor)
        if detail.sourceURL != nil {
            source.attributedText = NSAttributedString(
                string: sourceText,
                attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
            )
            source.isUserInteractionEnabled = true
            source.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openSource)))
            source.accessibilityTraits = .link
            source.accessibilityIdentifier = "map-event-feature-source"
        } else {
            source.text = sourceText
        }
        content.addArrangedSubview(source)
        content.setCustomSpacing(Spacing.xSmall, after: content.arrangedSubviews[content.arrangedSubviews.count - 2])
        content.translatesAutoresizingMaskIntoConstraints = false

        dot.backgroundColor = UIColor(named: "AccentColor") ?? .tintColor
        dot.layer.cornerRadius = Self.dotSide / 2
        dot.translatesAutoresizingMaskIntoConstraints = false
        rail.backgroundColor = .separator
        rail.isHidden = isLast
        rail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rail)
        addSubview(dot)
        addSubview(content)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: Self.dotSide),
            dot.heightAnchor.constraint(equalToConstant: Self.dotSide),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor),
            dot.centerYAnchor.constraint(equalTo: time.centerYAnchor),
            rail.widthAnchor.constraint(equalToConstant: Self.railWidth),
            rail.centerXAnchor.constraint(equalTo: dot.centerXAnchor),
            rail.topAnchor.constraint(equalTo: dot.bottomAnchor, constant: Spacing.xSmall),
            rail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xxSmall),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: isLast ? 0 : -Spacing.large),
            content.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: Spacing.medium),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        content.arrangedSubviews.forEach { $0.setContentCompressionResistancePriority(.required, for: .vertical) }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        title.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Show on map")) { [weak self] _ in
                self?.onTap()
                return true
            },
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func tap() {
        onTap()
    }

    @objc private func openSource() {
        guard let sourceURL else { return }
        UIApplication.shared.open(sourceURL)
    }
}

/// What a feature is, on a small filled capsule over its title.
@MainActor
private final class MapKindChip: UILabel {
    private static let insets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .textStyle(.footnote, weight: .semibold)
        adjustsFontForContentSizeCategory = true
        textColor = .secondaryLabel
        numberOfLines = 0
        backgroundColor = .tertiarySystemFill
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: Self.insets))
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
        let insets = Self.insets
        let rect = super.textRect(forBounds: bounds.inset(by: insets), limitedToNumberOfLines: lines)
        return rect.inset(by: UIEdgeInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.height / 2, Radius.small)
    }
}
