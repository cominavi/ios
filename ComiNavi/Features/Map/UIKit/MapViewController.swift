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
/// floating chrome. The map and the chrome not yet ported are SwiftUI
/// (`MapCanvasLayer`, `MapChromeIsland`); each observes `MapScreenState` on
/// its own, so a change redraws only the layer that reads it.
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
    private let compass = MapChromeIsland()
    private let trailingColumn: MapTrailingColumnView
    private let permission = MapChromeIsland()

    init(state: MapScreenState, wrapEnvironment: @escaping (AnyView) -> AnyView) {
        self.state = state
        self.wrapEnvironment = wrapEnvironment
        topChrome = MapTopChromeView(state: state)
        trailingColumn = MapTrailingColumnView(state: state)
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
        compass.attach(to: self)
        view.addSubview(topChrome)
        topChrome.attach(to: self, wrapEnvironment: wrapEnvironment)
        topChrome.onGoToSpace = { [weak self] in self?.state.showsDestinationPicker = true }
        view.addSubview(trailingColumn)
        view.addSubview(permission)
        permission.attach(to: self)
        // The overlay is a picture, not a control.
        compass.isUserInteractionEnabled = false

        // Each layer covers the screen and places itself, as in the SwiftUI
        // screen's ZStack.
        let layers: [UIView] = [canvas.view!, compass, permission]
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
        ])

        let state = state
        canvas.rootView = wrapEnvironment(AnyView(MapCanvasLayer(state: state)))
        let wrap = wrapEnvironment
        compass.setContent(MapCompassIslandContent(state: state)) { wrap(AnyView($0.mapCompassPlacement())) }
        permission.setContent(
            MapPermissionIslandContent(state: state) { [weak self] in self?.onOpenSettings() }
        ) { wrap($0) }
    }

    /// The top chrome takes the day banner from the SwiftUI parent.
    func update(eventDaySelector: CatalogEventDayBanner?) {
        loadViewIfNeeded()
        topChrome.update(eventDaySelector: eventDaySelector)
    }
}

/// The manual compass while it is on, else nothing.
private struct MapCompassIslandContent: View {
    let state: MapScreenState

    var body: some View {
        if state.locationMode == .manual, state.isManualCompassEnabled {
            MapManualCompassLayer(state: state)
        }
    }
}

/// The location access overlay while GPS mode needs it, else nothing.
private struct MapPermissionIslandContent: View {
    let state: MapScreenState
    let onOpenSettings: () -> Void

    var body: some View {
        if state.requiresLocationPermissionRecovery {
            MapPermissionLayer(state: state, onOpenSettings: onOpenSettings)
        }
    }
}

