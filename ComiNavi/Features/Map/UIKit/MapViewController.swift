import SwiftUI
import UIKit

/// The SwiftUI entry to `MapViewController`, for `MapView` with
/// `MapUIKitSwitch` on. SwiftUI keeps the sheets, the alert and the tasks;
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
    private let permission = MapPermissionOverlayView()

    init(state: MapScreenState, wrapEnvironment: @escaping (AnyView) -> AnyView) {
        self.state = state
        self.wrapEnvironment = wrapEnvironment
        topChrome = MapTopChromeView(state: state)
        trailingColumn = MapTrailingColumnView(state: state)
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

        // `mapTopChromePlacement()`: the screen's edge inset, 8 pt under the
        // top of the safe area.
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topChrome.topAnchor.constraint(equalTo: safe.topAnchor, constant: Spacing.small),
            topChrome.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: MapChromeLayout.edgeInset),
            topChrome.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -MapChromeLayout.edgeInset),
            // `mapTrailingChromePlacement()`: the edge inset from the
            // trailing and bottom safe area, which leaves out the keyboard,
            // as the UIKit compass beside the buttons does.
            trailingColumn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -MapChromeLayout.edgeInset),
            trailingColumn.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -MapChromeLayout.edgeInset),
            trailingColumn.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor),
            trailingColumn.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor),
            // `mapCompassPlacement()` and `.frame(maxWidth: 280, maxHeight:
            // 280)`: in the middle of the safe area, 280 pt or less.
            compass.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            compass.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            compass.widthAnchor.constraint(equalTo: compass.heightAnchor),
            compass.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            compass.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            compass.heightAnchor.constraint(lessThanOrEqualTo: safe.heightAnchor),
            compass.widthAnchor.constraint(equalToConstant: 280).withPriority(.defaultHigh),
        ])
        observeOverlays()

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

    /// The top chrome takes the day banner from the SwiftUI parent.
    func update(eventDaySelector: CatalogEventDayBanner?) {
        loadViewIfNeeded()
        topChrome.update(eventDaySelector: eventDaySelector)
    }
}
