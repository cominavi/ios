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
        get { trailingControls.haptics }
        set { trailingControls.haptics = newValue }
    }

    private let wrapEnvironment: (AnyView) -> AnyView
    private let topChrome: MapTopChromeView
    private let canvas = UIHostingController(rootView: AnyView(EmptyView()))
    private let compass = MapChromeIsland()
    private let trailingControls: MapTrailingControlsView
    /// The legend and the callouts, above `trailingControls`.
    private let trailingCallouts = MapChromeIsland()
    private let calloutsInset = MapTrailingCalloutsInset()
    private var calloutsFrame: CGRect = .zero
    private let permission = MapChromeIsland()

    init(state: MapScreenState, wrapEnvironment: @escaping (AnyView) -> AnyView) {
        self.state = state
        self.wrapEnvironment = wrapEnvironment
        topChrome = MapTopChromeView(state: state)
        trailingControls = MapTrailingControlsView(state: state)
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
        view.addSubview(trailingCallouts)
        trailingCallouts.attach(to: self)
        view.addSubview(trailingControls)
        view.addSubview(permission)
        permission.attach(to: self)
        trailingControls.onFramesChange = { [weak self] in self?.reportTrailingFrames() }
        // The overlay is a picture, not a control.
        compass.isUserInteractionEnabled = false

        // Each layer covers the screen and places itself, as in the SwiftUI
        // screen's ZStack.
        let layers: [UIView] = [canvas.view!, compass, trailingCallouts, permission]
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
            trailingControls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -MapChromeLayout.edgeInset),
            trailingControls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -MapChromeLayout.edgeInset),
            trailingControls.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor),
            trailingControls.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor),
        ])

        let state = state
        canvas.rootView = wrapEnvironment(AnyView(MapCanvasLayer(state: state)))
        let wrap = wrapEnvironment
        compass.setContent(MapCompassIslandContent(state: state)) { wrap(AnyView($0.mapCompassPlacement())) }
        let inset = calloutsInset
        trailingCallouts.setContent(
            MapTrailingCalloutsIslandContent(state: state) { [weak self] frame in
                self?.calloutsFrame = frame
                self?.reportTrailingFrames()
            }
        ) { wrap(AnyView(MapTrailingCalloutsPlacement(inset: inset, content: $0))) }
        permission.setContent(
            MapPermissionIslandContent(state: state) { [weak self] in self?.onOpenSettings() }
        ) { wrap($0) }
    }

    /// The trailing column's frames for the map's insets and obstacles, and
    /// the room the callouts keep above the buttons.
    private func reportTrailingFrames() {
        let controls = trailingControls.locationControlsFrame
        let below = trailingControls.columnFrame
        guard !below.isEmpty else { return }
        var frames = state.chromeFrames
        frames.locationControls = controls
        frames.belowCallouts = below
        frames.trailingColumn = calloutsFrame.isEmpty ? below : below.union(calloutsFrame)
        if frames != state.chromeFrames {
            state.chromeFrames = frames
        }
        let bottom = view.bounds.maxY - view.safeAreaInsets.bottom - below.minY + Spacing.small
        if abs(calloutsInset.bottom - bottom) > 0.5 {
            calloutsInset.bottom = bottom
        }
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

/// How far above the bottom of the safe area the callouts end: over the
/// level switcher and the location buttons, 8 pt apart.
@MainActor
@Observable
private final class MapTrailingCalloutsInset {
    var bottom: CGFloat = 0
}

/// `mapTrailingChromePlacement()` for the callouts alone: they end where the
/// UIKit buttons start.
private struct MapTrailingCalloutsPlacement: View {
    let inset: MapTrailingCalloutsInset
    let content: AnyView

    var body: some View {
        content
            .padding(.trailing, MapChromeLayout.edgeInset)
            .safeAreaPadding(.bottom, inset.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

/// The legend and the open callouts in the trailing column's stack, which
/// reports its frame.
private struct MapTrailingCalloutsIslandContent: View {
    let state: MapScreenState
    let onFrameChange: (CGRect) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.small) {
            MapTrailingCallouts(state: state)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            onFrameChange(frame)
        }
    }
}
