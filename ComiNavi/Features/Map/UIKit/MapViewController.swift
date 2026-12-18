import SwiftUI
import UIKit

/// The SwiftUI entry to `MapViewController`, for `MapView`. SwiftUI keeps
/// the sheets, the alert and the tasks;
/// this representable is the screen's content. Give it `.ignoresSafeArea()`:
/// UIKit then places every control against the safe area itself.
struct MapHostedPage: UIViewControllerRepresentable {
    let state: MapScreenState
    let eventDaySelector: CatalogEventDayBanner?
    let onOpenSettings: () -> Void

    @Environment(AppPowerPolicy.self) private var powerPolicy

    func makeUIViewController(context: Context) -> MapViewController {
        // A hosted SwiftUI tree starts from a fresh environment: the values
        // the app root injects (ComiNaviApp) do not reach it.
        let haptics = context.environment.appHapticFeedback
        let powerPolicy = powerPolicy
        let controller = MapViewController(state: state) { view in
            AnyView(view.environment(\.appHapticFeedback, haptics).environment(powerPolicy))
        }
        controller.haptics = haptics
        return controller
    }

    func updateUIViewController(_ controller: MapViewController, context: Context) {
        controller.onOpenSettings = onOpenSettings
        controller.update(eventDaySelector: eventDaySelector)
    }
}

/// The Map screen in UIKit (cominavi/cominavi#102): the map under the
/// floating chrome. The chrome is UIKit; the map is still SwiftUI
/// (`MapCanvasLayer`). Each layer observes `MapScreenState` on its own, so a
/// change redraws only the layer that reads it.
final class MapViewController: UIViewController {
    let state: MapScreenState
    var onOpenSettings: () -> Void = {}
    var haptics: AppHapticFeedback? {
        get { trailingColumn.controls.haptics }
        set { trailingColumn.controls.haptics = newValue }
    }

    private let wrapEnvironment: (AnyView) -> AnyView
    private let topChrome: MapTopChromeView
    private let canvas = UIHostingController(rootView: AnyView(EmptyView()))
    private let compass: MapManualCompassView
    private let trailingColumn: MapTrailingColumnView
    private let callout: MapFeatureCalloutView
    private let permission = MapPermissionOverlayView()
    /// The column rests on the bottom margin, or on a callout that spans
    /// the width of an iPhone in portrait.
    private var columnOnMargin: NSLayoutConstraint!
    private var columnOverCallout: NSLayoutConstraint!
    /// The callout spans the width (iPhone in portrait), or is a card at
    /// the bottom leading corner (iPad, landscape).
    private var wideCallout: [NSLayoutConstraint] = []
    private var cornerCallout: [NSLayoutConstraint] = []
    /// In iPhone portrait the trailing column stands under the selectors:
    /// at the largest text sizes the open legend would reach over them.
    private var columnUnderSelectors: NSLayoutConstraint!
    /// The keyboard's top in this view, or `nil` while it is down.
    private var keyboardTop: CGFloat?

    init(state: MapScreenState, wrapEnvironment: @escaping (AnyView) -> AnyView) {
        self.state = state
        self.wrapEnvironment = wrapEnvironment
        topChrome = MapTopChromeView(state: state)
        trailingColumn = MapTrailingColumnView(state: state)
        callout = MapFeatureCalloutView(state: state)
        compass = MapManualCompassView(state: state)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground

        // The map fills the screen, under the bars, as in the SwiftUI screen.
        addChild(canvas)
        canvas.view.backgroundColor = .clear
        canvas.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas.view)
        canvas.didMove(toParent: self)

        view.addSubview(compass)
        view.addSubview(topChrome)
        topChrome.attach(to: self, wrapEnvironment: wrapEnvironment)
        topChrome.onGoToSpace = { [weak self] in self?.state.showsDestinationPicker = true }
        view.addSubview(trailingColumn)
        view.addSubview(callout)
        callout.onVisibilityChange = { [weak self] _, animated in
            self?.updateCalloutLayout(animated: animated)
        }
        callout.onLayout = { [weak self] in self?.reportCalloutFrame() }
        view.addSubview(permission)
        permission.onOpenSettings = { [weak self] in self?.onOpenSettings() }
        permission.onUseManualMode = { [weak self] in self?.state.presentManualLocationPicker() }

        // The map and the location access prompt cover the screen, as in
        // the SwiftUI screen's ZStack.
        let layers: [UIView] = [canvas.view!, permission]
        NSLayoutConstraint.activate(layers.flatMap { layer in
            [
                layer.topAnchor.constraint(equalTo: view.topAnchor),
                layer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                layer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                layer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ]
        })

        // The screen's edge inset, 8 pt under the
        // top of the safe area.
        let safe = view.safeAreaLayoutGuide
        let edge = MapChromeLayout.edgeInset
        columnOnMargin = trailingColumn.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -edge)
        columnOverCallout = trailingColumn.bottomAnchor.constraint(equalTo: callout.topAnchor, constant: -Spacing.small)
        wideCallout = [
            callout.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -edge),
        ]
        cornerCallout = [
            callout.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.floatingCard),
            callout.widthAnchor.constraint(equalToConstant: ReadableWidth.floatingCard).withPriority(.defaultHigh),
            callout.trailingAnchor.constraint(lessThanOrEqualTo: trailingColumn.leadingAnchor, constant: -Spacing.small),
        ]
        NSLayoutConstraint.activate([
            callout.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: edge),
            callout.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -edge),
        ])
        NSLayoutConstraint.activate([
            topChrome.topAnchor.constraint(equalTo: safe.topAnchor, constant: Spacing.small),
            topChrome.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: MapChromeLayout.edgeInset),
            topChrome.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -MapChromeLayout.edgeInset),
            // The edge inset from the
            // trailing and bottom safe area, which leaves out the keyboard,
            // as the UIKit compass beside the buttons does.
            trailingColumn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -MapChromeLayout.edgeInset),
            columnOnMargin,
            trailingColumn.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor),
            trailingColumn.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor),
            // In the middle of the safe area, 280 pt or less.
            compass.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            compass.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            compass.widthAnchor.constraint(equalTo: compass.heightAnchor),
            compass.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            compass.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            compass.heightAnchor.constraint(lessThanOrEqualTo: safe.heightAnchor),
            compass.widthAnchor.constraint(equalToConstant: 280).withPriority(.defaultHigh),
        ])
        columnUnderSelectors = trailingColumn.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor)
        columnUnderSelectors.isActive = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        observeOverlays()
        updateCalloutLayout(animated: false)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
            (self: Self, _) in
            self.updateCalloutLayout(animated: false)
        }

        let state = state
        canvas.rootView = wrapEnvironment(AnyView(MapCanvasLayer(state: state)))
    }

    /// Shows the compass while manual mode has it on, and the location
    /// access prompt while GPS mode needs it.
    private func observeOverlays() {
        withObservationTracking {
            compass.isHidden = !(state.locationMode == .manual && state.isManualCompassEnabled)
            permission.isHidden = !state.requiresLocationPermissionRecovery
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeOverlays()
            }
        }
    }

    /// An iPhone in portrait has the room for a card across the screen
    /// only; the controls then stand over it.
    private var isCalloutWide: Bool {
        traitCollection.horizontalSizeClass == .compact && traitCollection.verticalSizeClass == .regular
    }

    private func updateCalloutLayout(animated: Bool) {
        let wide = isCalloutWide
        NSLayoutConstraint.deactivate(wide ? cornerCallout : wideCallout)
        NSLayoutConstraint.activate(wide ? wideCallout : cornerCallout)
        let lifts = wide && callout.isShown
        // The two column bottoms conflict: the old one goes first, or the
        // layout engine breaks a constraint while both are active.
        NSLayoutConstraint.deactivate([lifts ? columnOnMargin : columnOverCallout])
        NSLayoutConstraint.activate([lifts ? columnOverCallout : columnOnMargin])
        guard animated, view.window != nil else {
            view.setNeedsLayout()
            return
        }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        UIView.animate(
            withDuration: reduceMotion ? 0.2 : 0.35, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.view.layoutIfNeeded()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The search panel ends above the trailing controls when they stand
        // under it (iPhone in portrait): the results give up rows, and the Go
        // to Space button stays in sight. In landscape the controls stand
        // beside the selectors and the panel.
        let column = trailingColumn.frame
        let search = view.convert(topChrome.searchArea.bounds, from: topChrome.searchArea)
        let standsUnder = column.minY > search.minY && column.minX < search.maxX && column.maxX > search.minX
        // It also ends above the keyboard.
        let bottoms = [standsUnder ? column.minY : nil, keyboardTop].compactMap { $0 }
        topChrome.limitSearch(toBottom: bottoms.min().map { $0 - Spacing.small }, in: view)
        let selectors = view.convert(topChrome.selectorsArea.bounds, from: topChrome.selectorsArea)
        let columnTop = isCalloutWide ? selectors.maxY + Spacing.small : view.safeAreaInsets.top
        if abs(columnUnderSelectors.constant - columnTop) > 0.5 {
            columnUnderSelectors.constant = columnTop
        }
        callout.maxHeight = calloutMaxHeight()
        reportCalloutFrame()
    }

    /// The tallest the callout can be: half the screen, and no more than the
    /// room under the selectors, less the controls when they stand over it.
    private func calloutMaxHeight() -> CGFloat {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let bottom = safe.maxY - MapChromeLayout.edgeInset
        var top = safe.minY
        if let window = view.window, !state.chromeFrames.selectors.isEmpty {
            top = max(top, view.convert(state.chromeFrames.selectors, from: window).maxY + Spacing.small)
        }
        var room = bottom - top
        if isCalloutWide {
            let controls = trailingColumn.controls.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
            room -= controls + Spacing.small
        }
        return max(HitArea.minimum * 2, min(room, safe.height / 2))
    }

    /// The callout is an obstacle that the map keeps labels and markers out
    /// of while it is open (`MapChromeFrames.callout`).
    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = view.window
        else { return }
        let frame = view.convert(window.convert(end, from: nil), from: nil)
        let top: CGFloat? = frame.minY < view.bounds.maxY - 1 ? frame.minY : nil
        guard top != keyboardTop else { return }
        keyboardTop = top
        view.setNeedsLayout()
    }

    private func reportCalloutFrame() {
        guard view.window != nil else { return }
        let frame = callout.isShown ? callout.convert(callout.bounds, to: nil) : .zero
        if state.chromeFrames.callout != frame {
            state.chromeFrames.callout = frame
        }
    }

    /// The top chrome takes the day banner from the SwiftUI parent.
    func update(eventDaySelector: CatalogEventDayBanner?) {
        loadViewIfNeeded()
        topChrome.update(eventDaySelector: eventDaySelector)
    }
}
