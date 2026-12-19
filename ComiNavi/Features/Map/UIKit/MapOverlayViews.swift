import UIKit

/// The layers the Map screen draws over the whole map in UIKit: the manual
/// compass and the location access prompt.

// MARK: - Compass

/// The compass over the map in manual mode: a ring and a pointer that turns
/// with the heading, at most 280 pt, in the middle of the screen. It takes
/// no touches.
@MainActor
final class MapManualCompassView: UIView {
    private let state: MapScreenState
    private let ring = CAShapeLayer()
    private let pointer = UIImageView(image: LucideIcon.uiImage(for: "location.north.fill"))
    private var pointerSize: [NSLayoutConstraint] = []

    init(state: MapScreenState) {
        self.state = state
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 8
        layer.addSublayer(ring)
        pointer.contentMode = .scaleAspectFit
        pointer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pointer)
        pointerSize = [
            pointer.widthAnchor.constraint(equalToConstant: 104),
            pointer.heightAnchor.constraint(equalToConstant: 104),
        ]
        NSLayoutConstraint.activate(pointerSize + [
            pointer.centerXAnchor.constraint(equalTo: centerXAnchor),
            pointer.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Compass")
        accessibilityIdentifier = "manual-compass-overlay"
        applyColors()
        updatePointerSize()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.applyColors() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updatePointerSize()
        }
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A ring 8 pt inside the frame, stroked on its line, as
        // `Circle().stroke(lineWidth: 8).padding(8)`.
        let side = min(bounds.width, bounds.height) - 16
        let rect = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        ring.frame = bounds
        ring.path = UIBezierPath(ovalIn: rect).cgPath
    }

    private func applyColors() {
        ring.strokeColor = UIColor.systemBlue.withAlphaComponent(0.34).resolvedColor(with: traitCollection).cgColor
        pointer.tintColor = UIColor.systemBlue.withAlphaComponent(0.48)
    }

    private func updatePointerSize() {
        let side = LucideIcon.scaledDimension(
            104, scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
        )
        pointerSize.forEach { $0.constant = side }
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
        let heading = state.locationService.headingDegrees
        let rotation = heading.map {
            MapCameraMath.headingIndicatorRotation(headingDegrees: $0, mapRotation: state.mapRotation)
        } ?? 0
        pointer.transform = CGAffineTransform(rotationAngle: rotation)
        pointer.alpha = heading == nil ? 0.18 : 1
        accessibilityValue = heading.map { "\(Int($0.rounded()))°" }
            ?? String(localized: "Waiting for compass heading")
    }
}

// MARK: - Location access

/// What GPS mode shows when location access is off: a dimmed map under a
/// card that offers Settings or Manual Mode.
@MainActor
final class MapPermissionOverlayView: UIView {
    var onOpenSettings: () -> Void = {}
    var onUseManualMode: () -> Void = {}

    private let card = UIView()
    /// The card's shadow, outside the card only: under the glass it would
    /// show through and gray the card.
    private let shadow = UIView()
    private let shadowMask = CAShapeLayer()
    private let surface = MapChromeSurfaceView(shape: .panel)
    private let icon = UIImageView(image: LucideIcon.uiImage(for: "location.slash"))
    private var iconSize: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        // The card is modal: VoiceOver does not reach the chrome under the dim.
        accessibilityViewIsModal = true
        let dim = UIView()
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        dim.isAccessibilityElement = false
        dim.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dim)

        icon.tintColor = UIColor(named: "AccentColor") ?? .tintColor
        icon.contentMode = .scaleAspectFit
        let title = UILabel()
        title.text = String(localized: "Location Access Is Off")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.textAlignment = .center
        title.numberOfLines = 0
        title.accessibilityTraits = [.staticText, .header]
        let message = UILabel()
        message.text = String(
            localized: "Turn on location access in Settings to use GPS Mode, or continue in Manual Mode."
        )
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        let text = UIStackView(arrangedSubviews: [title, message])
        text.axis = .vertical
        text.spacing = Spacing.small

        let settings = UIActionButton(style: .primary)
        settings.setTitle(String(localized: "Open Settings"))
        settings.accessibilityIdentifier = "gps-location-permission-settings"
        settings.addAction(UIAction { [weak self] _ in self?.onOpenSettings() }, for: .touchUpInside)
        let manual = UIActionButton(style: .secondary)
        manual.setTitle(String(localized: "Manual Mode"))
        manual.accessibilityIdentifier = "gps-location-permission-manual"
        manual.addAction(UIAction { [weak self] _ in self?.onUseManualMode() }, for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [settings, manual])
        buttons.axis = .vertical
        buttons.spacing = Spacing.medium

        let stack = UIStackView(arrangedSubviews: [icon, text, buttons])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Spacing.large
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Floating map chrome is the one place where a shadow is allowed.
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.shadowOpacity = 0.18
        shadow.layer.shadowRadius = 9
        shadow.layer.shadowOffset = CGSize(width: 0, height: 8)
        shadowMask.fillRule = .evenOdd
        shadow.layer.mask = shadowMask
        shadow.isUserInteractionEnabled = false
        shadow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shadow)
        card.translatesAutoresizingMaskIntoConstraints = false
        surface.isUserInteractionEnabled = true
        card.addSubview(surface)
        // At the largest text sizes the card is taller than the screen: its
        // content scrolls, and no text is cut.
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        scroll.addSubview(stack)
        surface.contentView.addSubview(scroll)
        addSubview(card)
        card.accessibilityContainerType = .semanticGroup
        card.accessibilityIdentifier = "gps-location-permission-recovery"
        card.shouldGroupAccessibilityChildren = true

        iconSize = [
            icon.widthAnchor.constraint(equalToConstant: IconSize.hero),
            icon.heightAnchor.constraint(equalToConstant: IconSize.hero),
        ]
        let pad = Spacing.xxLarge
        NSLayoutConstraint.activate(iconSize + [
            dim.topAnchor.constraint(equalTo: topAnchor),
            dim.bottomAnchor.constraint(equalTo: bottomAnchor),
            dim.leadingAnchor.constraint(equalTo: leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: trailingAnchor),
            shadow.topAnchor.constraint(equalTo: card.topAnchor),
            shadow.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            shadow.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            shadow.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            text.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            surface.topAnchor.constraint(equalTo: card.topAnchor),
            surface.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            // Just below the labels' compression resistance: a taller card
            // scrolls, and its labels never shrink.
            scroll.frameLayoutGuide.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor)
                .withPriority(.defaultHigh - 1),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: pad),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -pad),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -pad),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.floatingCard),
            card.widthAnchor.constraint(equalToConstant: ReadableWidth.floatingCard).withPriority(.defaultHigh),
            card.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor, constant: pad),
            card.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor, constant: pad),
            card.bottomAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor, constant: -pad),
        ])
        updateIconSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateIconSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let outline = UIBezierPath(roundedRect: shadow.bounds, cornerRadius: Radius.panel)
        shadow.layer.shadowPath = outline.cgPath
        // Everything around the card, where the shadow falls, less the card.
        let around = UIBezierPath(rect: shadow.bounds.insetBy(dx: -60, dy: -60))
        around.append(outline)
        shadowMask.frame = shadow.bounds
        shadowMask.path = around.cgPath
    }

    private func updateIconSize() {
        let side = LucideIcon.scaledDimension(
            IconSize.hero,
            scale: UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traitCollection)
        )
        iconSize.forEach { $0.constant = side }
    }
}
