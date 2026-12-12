import SwiftUI
import UIKit

/// The bottom of the Map screen's trailing column in UIKit: the level
/// switcher over the location buttons (`MapTrailingChrome`'s lower stack).
/// The legend and the callouts above it are SwiftUI for now.
@MainActor
final class MapTrailingControlsView: MapPassthroughStackView {
    private let state: MapScreenState
    private var model: MapScreenModel { state.model }
    /// Plays the copy confirmation, as the SwiftUI screen's environment does.
    var haptics: AppHapticFeedback?
    /// Called after a layout with the frames, in window coordinates.
    var onFramesChange: () -> Void = {}

    private let levels = MapLevelSwitcherView()
    private let locationRow = MapPassthroughStackView()
    private let whereAmI = MapChromeIconButton(icon: "location.viewfinder")
    private let destinationButton = MapChromeIconButton(icon: "mappin.and.ellipse")
    private var copiedDestination = false
    private var copiedAt: Date?

    init(state: MapScreenState) {
        self.state = state
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        axis = .vertical
        alignment = .trailing
        spacing = Spacing.small

        locationRow.axis = .horizontal
        locationRow.spacing = MapChromeLayout.controlSpacing
        locationRow.addArrangedSubview(whereAmI)
        locationRow.addArrangedSubview(destinationButton)
        addArrangedSubview(levels)
        addArrangedSubview(locationRow)

        let model = model
        levels.onSelect = { level in model.select(level: level) }

        // A tap shows or finds the user's position; touch and hold opens the
        // location options.
        whereAmI.addTarget(self, action: #selector(locate), for: .touchUpInside)
        whereAmI.showsMenuAsPrimaryAction = false
        whereAmI.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.locationMenuElements() ?? [])
            },
        ])
        whereAmI.accessibilityHint = String(localized: "Shows your location. Touch and hold for location options.")

        destinationButton.addTarget(self, action: #selector(showDestinationActions), for: .touchUpInside)
        destinationButton.accessibilityHint = String(localized: "Shows actions for the pinned space")
        destinationButton.accessibilityIdentifier = "find-table-button"

        observe()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onFramesChange()
    }

    /// The location buttons, in window coordinates.
    var locationControlsFrame: CGRect {
        window == nil ? .zero : locationRow.convert(locationRow.bounds, to: nil)
    }

    /// The level switcher and the location buttons, in window coordinates.
    var columnFrame: CGRect {
        window == nil ? .zero : convert(bounds, to: nil)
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
        // Every level, whatever part of the venue is on screen, so no hall is
        // ever out of reach (cominavi/cominavi#70 decision 7). Only the
        // vector map has levels.
        levels.isHidden = !(model.showsLevelControl && model.campusScene != nil)
        if !levels.isHidden {
            levels.selectedLevel = model.venueLevel
        }

        let location = model.locatedUser
        let mode = state.locationMode
        whereAmI.isActive = location != nil || mode == .gps
        whereAmI.accessibilityLabel = location.map { String(localized: "You are near \($0.spaceCode)") }
            ?? String(localized: "Where am I?")
        whereAmI.accessibilityValue = String(localized: mode.title)
        whereAmI.accessibilityIdentifier = location == nil ? "where-am-i-button" : "current-location-button"

        // The pin only appears once a space is pinned; search and the Go to
        // Space flow are the ways to pin one.
        let destination = model.destination
        destinationButton.isHidden = destination == nil
        if destination?.selectedAt != copiedAt {
            copiedDestination = false
        }
        destinationButton.icon = copiedDestination ? "checkmark" : "mappin.and.ellipse"
        destinationButton.isActive = destination != nil
        destinationButton.accessibilityLabel = destinationLabel
    }

    private var destinationLabel: String {
        model.destination.map { String(localized: "Destination \($0.address.formatted(.short))") }
            ?? String(localized: "Go to Space")
    }

    // MARK: Location

    @objc private func locate() {
        state.locateOrRecenter()
    }

    /// The location mode, the compass overlay in manual mode, and Set My
    /// Location, built when the menu opens.
    private func locationMenuElements() -> [UIMenuElement] {
        let state = state
        let mode = state.locationMode
        let modes = [MapLocationMode.manual, .gps].map { option in
            let action = UIAction(
                title: String(localized: option.title),
                image: LucideIcon.uiImage(for: option.icon),
                state: option == mode ? .on : .off
            ) { _ in
                guard option != state.locationMode else { return }
                switch option {
                case .manual: state.selectManualLocationMode()
                case .gps: state.requestGPSLocationMode()
                }
            }
            action.accessibilityIdentifier = option == .manual ? "location-mode-manual" : "location-mode-gps"
            return action
        }
        var options: [UIMenuElement] = []
        if mode == .manual {
            let compass = UIAction(
                title: String(localized: "Show Compass Overlay"),
                image: LucideIcon.uiImage(for: "safari"),
                state: state.isManualCompassEnabled ? .on : .off
            ) { _ in
                state.isManualCompassEnabled.toggle()
            }
            compass.accessibilityIdentifier = "manual-compass-overlay-toggle"
            options.append(compass)
        }
        let setLocation = UIAction(
            title: String(localized: "Set My Location…"),
            image: LucideIcon.uiImage(for: "location.viewfinder")
        ) { _ in
            state.presentManualLocationPicker()
        }
        setLocation.accessibilityIdentifier = "location-set-manually"
        options.append(setLocation)
        return [
            // An inline picker: no section title, as SwiftUI's `Picker(.inline)`.
            UIMenu(options: .displayInline, children: modes),
            UIMenu(options: .displayInline, children: options),
        ]
    }

    // MARK: Destination

    @objc private func showDestinationActions() {
        guard let destination = model.destination, let presenter = window?.rootViewController?.topmostPresented
        else { return }
        let sheet = UIAlertController(title: destinationLabel, message: nil, preferredStyle: .actionSheet)
        let state = state
        sheet.addAction(UIAlertAction(title: String(localized: "Go to Another Space"), style: .default) { _ in
            state.showsDestinationPicker = true
        })
        let copy = UIAlertAction(title: String(localized: "Copy circle location"), style: .default) { [weak self] _ in
            self?.copy(destination)
        }
        copy.accessibilityIdentifier = "copy-destination-button"
        sheet.addAction(copy)
        let clear = UIAlertAction(title: String(localized: "Clear destination"), style: .destructive) { _ in
            state.model.clearDestination()
        }
        clear.accessibilityIdentifier = "clear-destination-button"
        sheet.addAction(clear)
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = destinationButton
        sheet.popoverPresentationController?.sourceRect = destinationButton.bounds
        presenter.present(sheet, animated: true)
    }

    private func copy(_ destination: MapDestination) {
        let shared = SharedComiketLocation(
            eventNumber: model.eventNumber,
            sceneID: destination.sceneID,
            tableID: destination.tableID,
            subspace: destination.subspace
        )
        UIPasteboard.general.string =
            shared?.clipboardText(locationText: destination.canonicalLocationText)
                ?? destination.canonicalLocationText
        copiedDestination = true
        copiedAt = destination.selectedAt
        haptics?.play(.copyConfirmation)
        render()
    }
}

private extension UIViewController {
    /// The controller on top of everything this one presents.
    var topmostPresented: UIViewController {
        presentedViewController?.topmostPresented ?? self
    }
}

/// The level switcher of the vector map (`MapLevelSwitcher`): 4F, 2F and 1F
/// stacked as the floors are, the shown level filled, in one glass capsule.
/// One VoiceOver button per level.
@MainActor
final class MapLevelSwitcherView: UIView {
    var onSelect: (Int) -> Void = { _ in }
    var selectedLevel: Int = 1 {
        didSet {
            guard selectedLevel != oldValue else { return }
            buttons.forEach { $0.isSelected = $0.level == selectedLevel }
            feedback.selectionChanged()
        }
    }

    private let surface = MapChromeSurfaceView(shape: .capsule)
    private let stack = UIStackView()
    private var buttons: [MapLevelButton] = []
    private let feedback = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(stack)
        // The buttons sit in the glass's content view; the surface passes
        // their touches on.
        surface.isUserInteractionEnabled = true
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor),
        ])
        for level in VenueLevels.switcherOrder {
            let button = MapLevelButton(level: level)
            button.isSelected = level == selectedLevel
            button.addAction(UIAction { [weak self] _ in self?.onSelect(level) }, for: .touchUpInside)
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        accessibilityLabel = String(localized: "Floor", comment: "VoiceOver name of the map's level switcher")
        accessibilityIdentifier = "map-level-switcher"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// One level of the switcher: its name in a 44 pt square, on the accent
/// fill inset by 4 pt while shown.
@MainActor
private final class MapLevelButton: UIControl {
    let level: Int
    private let fill = UIView()
    private let label = UILabel()

    init(level: Int) {
        self.level = level
        super.init(frame: .zero)
        fill.backgroundColor = UIColor(named: "AccentFill")
        fill.isUserInteractionEnabled = false
        fill.translatesAutoresizingMaskIntoConstraints = false
        // Inset by 4 pt, concentric with the 44 pt capsule.
        fill.layer.cornerRadius = HitArea.minimum / 2 - Spacing.xSmall
        addSubview(fill)
        label.text = VenueLevels.name(level)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        let side = HitArea.minimum
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
            fill.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xSmall),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xSmall),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.xSmall),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.xSmall),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        // The capsule keeps the map controls' fixed 44 pt width, so the text
        // stops growing at XXXL; a long press shows it large at the
        // accessibility sizes.
        showsLargeContentViewer = true
        largeContentTitle = VenueLevels.name(level)
        addInteraction(UILargeContentViewerInteraction())
        isAccessibilityElement = true
        accessibilityLabel = VenueLevels.accessibilityName(level)
        accessibilityIdentifier = "map-level-\(level)"
        updateFont()
        updateSelection()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.updateFont()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isSelected: Bool {
        didSet { updateSelection() }
    }

    override var isHighlighted: Bool {
        didSet { label.alpha = isHighlighted ? 0.5 : 1 }
    }

    private func updateSelection() {
        fill.isHidden = !isSelected
        label.textColor = isSelected ? UIColor(named: "OnAccentFill") : .label
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    /// `Font.control` with monospaced digits, at most XXXL.
    private func updateFont() {
        let category = traitCollection.preferredContentSizeCategory
        let capped = category > .extraExtraExtraLarge ? .extraExtraExtraLarge : category
        label.font = .textStyle(
            .subheadline,
            weight: .semibold,
            monospacedDigits: true,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: capped)
        )
    }
}
