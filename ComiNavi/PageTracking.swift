import SwiftUI

/// One registry per WindowGroup scene. Discovery and tab selection own the
/// root. Mounted destinations contribute only while their tab is selected.
@MainActor
final class PageTracker {
    static weak var focused: PageTracker?
    private struct Layer {
        let id: UUID
        let screen: ProductScreen
        let tab: AppTab?
        let presentation: PageContext.Presentation
        let instance: Int
    }
    private var layers: [Layer] = []
    private var root = PageContext(screen: .unknown, tab: nil)
    private var previous: (screen: ProductScreen, tab: AppTab?, id: UUID?, instance: Int)?
    private var lastPage: PageContext?
    private var scheduled = false
    private var active = false
    private let emit: (PageContext) -> Void

    init(emit: @escaping (PageContext) -> Void = { Telemetry.shared.show($0) }) {
        self.emit = emit
    }

    func activate(_ value: Bool) {
        active = value
        if value {
            Self.focused = self
            Telemetry.shared.foreground()
            if let lastPage { Telemetry.shared.show(lastPage, restoring: true) }
            schedule()
        } else if Self.focused === self {
            Self.focused = nil
            Telemetry.shared.show(PageContext(screen: .unknown, tab: nil), restoring: true)
        }
    }

    func select(_ screen: ProductScreen, tab: AppTab?) {
        if root.tab != nil && tab == nil { layers.removeAll() }
        root = PageContext(screen: screen, tab: tab)
        schedule()
    }

    func present(_ id: UUID, screen: ProductScreen, tab: AppTab?,
                 as presentation: PageContext.Presentation, instance: Int = 0) {
        let layer = Layer(id: id, screen: screen, tab: tab, presentation: presentation, instance: instance)
        if let index = layers.firstIndex(where: { $0.id == id }) {
            layers[index] = layer
        } else {
            layers.append(layer)
        }
        schedule()
    }

    func dismiss(_ id: UUID) {
        layers.removeAll { $0.id == id }
        schedule()
    }

    // Settle SwiftUI's disappear / appear pair before projecting a transition.
    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in self?.settle() }
    }

    func settle() {
        scheduled = false
        guard active, root.screen != .unknown else { return }
        let top = layers.last { $0.tab == nil || $0.tab == root.tab }
        let screen = top?.screen ?? root.screen
        let instance = top?.instance ?? 0
        if let previous, previous.screen == screen, previous.tab == root.tab,
           previous.id == top?.id, previous.instance == instance { return }
        let context = PageContext(screen: screen, tab: root.tab,
                                  presentation: top?.presentation ?? .root,
                                  entry: previous?.screen ?? .unknown)
        previous = (screen, root.tab, top?.id, instance)
        Self.focused = self
        lastPage = context
        emit(context)
    }
}

extension EnvironmentValues {
    @Entry var pageTracker: PageTracker? = nil
    @Entry var pageTab: AppTab? = nil
}

private struct PageMarker: ViewModifier {
    @Environment(\.pageTracker) private var scene
    @Environment(\.pageTab) private var tab
    @State private var id = UUID()
    @State private var owner: PageTracker?
    let screen: ProductScreen?
    let presentation: PageContext.Presentation
    let instance: Int
    let hosted: Bool

    func body(content: Content) -> some View {
        content.onAppear {
            owner = scene ?? (hosted ? PageTracker.focused : nil)
            update()
        }
        .onChange(of: screen) { update() }
        .onChange(of: instance) { update() }
        .onDisappear {
            owner?.dismiss(id)
            owner = nil
        }
    }

    private func update() {
        if let screen {
            owner?.present(id, screen: screen, tab: tab, as: presentation, instance: instance)
        } else {
            owner?.dismiss(id)
        }
    }
}

extension View {
    func trackPage(_ screen: ProductScreen?, _ presentation: PageContext.Presentation = .push,
                   instance: Int = 0, hosted: Bool = false) -> some View {
        modifier(PageMarker(screen: screen, presentation: presentation, instance: instance, hosted: hosted))
    }
}
