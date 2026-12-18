import SwiftUI
import UIKit

/// The top of the Map screen: the day banner, the
/// hall selector and the tools, and search under them. The day banner is
/// the app's shared SwiftUI component, so it is hosted.
///
/// One row in iPhone landscape (compact width and height), two rows
/// otherwise; at accessibility sizes the hall selector takes its own row and
/// the tools move below it. Gaps between the controls pass touches to the
/// map.
@MainActor
final class MapTopChromeView: MapPassthroughView {
    /// Width of the column on iPad and other regular-width layouts; the map
    /// stays visible beside it instead of under a full-width bar.
    private static let regularColumnWidth: CGFloat = 380

    private let state: MapScreenState
    private var model: MapScreenModel { state.model }
    /// The search panel asks for the Go to Space sheet.
    var onGoToSpace: () -> Void = {}

    private let column = MapPassthroughStackView()
    private let selectors = MapPassthroughStackView()
    private let bannerRow = MapPassthroughView()
    private let banner = UIHostingController(rootView: AnyView(EmptyView()))
    private let bar = MapPassthroughStackView()
    private let toolsRow = MapPassthroughStackView()
    private let tools = MapPassthroughStackView()
    private let venueMenu = MapVenueMenuButton()
    private let genreButton = MapChromeIconButton(icon: "paintbrush")
    private let searchButton = MapChromeIconButton(icon: "magnifyingglass")
    private let search = MapPassthroughView()
    /// The search panel's area under the selectors.
    var searchArea: UIView { search }
    /// The day banner and the hall selector with the tools, over the
    /// search panel.
    var selectorsArea: UIView { selectors }

    /// Ends the open search panel at `bottom` (in `view`'s coordinates), or
    /// lets it take its full height.
    func limitSearch(toBottom bottom: CGFloat?, in view: UIView) {
        (search.subviews.first as? MapSearchPanelView)?.limit(toBottom: bottom, in: view)
    }
    private var regularWidth: NSLayoutConstraint!
    /// In the single row, the banner's ideal width: the row gives it that
    /// and the hall selector takes what is left.
    private var bannerIdealWidth: NSLayoutConstraint!
    private var wrapEnvironment: (AnyView) -> AnyView = { $0 }
    private var isSearchShown = false

    init(state: MapScreenState) {
        self.state = state
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.small
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        banner.safeAreaRegions = []
        banner.sizingOptions = .intrinsicContentSize
        banner.view.backgroundColor = .clear
        banner.view.translatesAutoresizingMaskIntoConstraints = false
        bannerRow.addSubview(banner.view)
        bannerIdealWidth = bannerRow.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            banner.view.topAnchor.constraint(equalTo: bannerRow.topAnchor),
            banner.view.bottomAnchor.constraint(equalTo: bannerRow.bottomAnchor),
            banner.view.leadingAnchor.constraint(equalTo: bannerRow.leadingAnchor),
            banner.view.trailingAnchor.constraint(lessThanOrEqualTo: bannerRow.trailingAnchor),
        ])

        selectors.spacing = Spacing.small
        bar.spacing = Spacing.small
        toolsRow.axis = .horizontal
        toolsRow.spacing = Spacing.small
        tools.axis = .horizontal
        tools.spacing = Spacing.small
        tools.alignment = .center
        tools.setContentHuggingPriority(.required, for: .horizontal)
        venueMenu.setContentHuggingPriority(.required, for: .horizontal)
        tools.addArrangedSubview(genreButton)
        tools.addArrangedSubview(searchButton)

        genreButton.accessibilityIdentifier = "map-genre-button"
        genreButton.addTarget(self, action: #selector(toggleGenreOverlay), for: .touchUpInside)
        searchButton.accessibilityIdentifier = "map-search-button"
        searchButton.addTarget(self, action: #selector(toggleSearch), for: .touchUpInside)

        search.isHidden = true

        regularWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.regularColumnWidth)
        let fullWidth = column.widthAnchor.constraint(equalTo: widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            fullWidth,
        ])

        arrange()
        registerForTraitChanges([
            UITraitHorizontalSizeClass.self,
            UITraitVerticalSizeClass.self,
            UITraitPreferredContentSizeCategory.self,
        ]) { (self: Self, _) in
            self.arrange()
        }
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Adds the hosted pieces' controllers to `parent`.
    func attach(to parent: UIViewController, wrapEnvironment: @escaping (AnyView) -> AnyView) {
        self.wrapEnvironment = wrapEnvironment
        parent.addChild(banner)
        banner.didMove(toParent: parent)
    }

    /// The day banner from the SwiftUI parent.
    func update(eventDaySelector: CatalogEventDayBanner?) {
        bannerRow.isHidden = eventDaySelector == nil
        guard let eventDaySelector else { return }
        let isSingleRow = traitCollection.horizontalSizeClass == .compact
            && traitCollection.verticalSizeClass == .compact
        // Two statuses at most in the single row: "Past event" and "Demo".
        let selector = isSingleRow ? eventDaySelector.style(.inline(statusLimit: 2)) : eventDaySelector
        banner.rootView = wrapEnvironment(AnyView(selector))
        if isSingleRow {
            let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            bannerIdealWidth.constant = banner.sizeThatFits(in: unlimited).width
        }
        bannerIdealWidth.isActive = isSingleRow
        lastSelector = eventDaySelector
    }

    private var lastSelector: CatalogEventDayBanner?

    // MARK: Layout

    /// Puts the rows together for the current size classes and text size.
    /// A fixed choice, not a measured one: on iOS 27 a `ViewThatFits` around
    /// this bar measured its variants without end and kept the main thread
    /// busy on launch.
    private func arrange() {
        for stack in [column, selectors, bar, toolsRow] {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        let isSingleRow = traitCollection.horizontalSizeClass == .compact
            && traitCollection.verticalSizeClass == .compact
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            // The hall name keeps a full-width row; the tools sit below it
            // at the trailing edge.
            bar.axis = .vertical
            bar.alignment = .leading
            toolsRow.addArrangedSubview(Self.spacer())
            toolsRow.addArrangedSubview(tools)
            bar.addArrangedSubview(venueMenu)
            bar.addArrangedSubview(toolsRow)
            toolsRow.widthAnchor.constraint(equalTo: bar.widthAnchor).isActive = true
        } else {
            bar.axis = .horizontal
            bar.alignment = .center
            bar.addArrangedSubview(venueMenu)
            bar.addArrangedSubview(Self.spacer())
            bar.addArrangedSubview(tools)
        }
        if isSingleRow {
            selectors.axis = .horizontal
            selectors.alignment = .center
            bannerRow.setContentHuggingPriority(.required, for: .horizontal)
            bannerRow.setContentCompressionResistancePriority(.required, for: .horizontal)
        } else {
            selectors.axis = .vertical
            selectors.alignment = .fill
            bannerRow.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        selectors.addArrangedSubview(bannerRow)
        selectors.addArrangedSubview(bar)
        column.addArrangedSubview(selectors)
        column.addArrangedSubview(search)
        regularWidth.isActive = traitCollection.horizontalSizeClass == .regular
        if let lastSelector { update(eventDaySelector: lastSelector) }
    }

    /// `Spacer(minLength: 0)`: takes the room the controls leave.
    private static func spacer() -> UIView {
        let spacer = MapPassthroughView()
        spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        return spacer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportFrames()
    }

    /// The measured chrome the map keeps its overview and markers clear of,
    /// in window coordinates (`MapChromeFrames`).
    private func reportFrames() {
        guard window != nil else { return }
        let selectorsFrame = selectors.convert(selectors.bounds, to: nil)
        let panelFrame = column.convert(column.bounds, to: nil)
        if state.chromeFrames.selectors != selectorsFrame {
            state.chromeFrames.selectors = selectorsFrame
        }
        if state.chromeFrames.panel != panelFrame {
            state.chromeFrames.panel = panelFrame
        }
    }

    // MARK: State

    private func observe() {
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            // `onChange` runs before the new value is stored.
            Task { @MainActor [weak self] in
                self?.observe()
            }
        }
    }

    private func render() {
        venueMenu.title = selectedHallName
        venueMenu.menu = venueMenuContent()

        // The genre overlay exists only inside a hall.
        genreButton.isHidden = model.scope != .venue
        genreButton.isActive = model.showsGenreOverlay
        genreButton.accessibilityLabel = String(
            localized: model.showsGenreOverlay ? "Hide genre overlay" : "Show genre overlay"
        )

        let isSearchPresented = model.isSearchPresented
        searchButton.icon = isSearchPresented ? "xmark" : "magnifyingglass"
        searchButton.accessibilityLabel = String(
            localized: isSearchPresented ? "Close map search" : "Search circles"
        )
        if isSearchPresented != isSearchShown {
            isSearchShown = isSearchPresented
            showSearch(isSearchPresented)
        }
    }

    /// A new panel each time search opens, as SwiftUI's `if` makes one: it
    /// takes the kept query and focuses the field when it appears.
    private func showSearch(_ isShown: Bool) {
        search.subviews.forEach { $0.removeFromSuperview() }
        search.isHidden = !isShown
        guard isShown else { return }
        let panel = MapSearchPanelView(model: model) { [weak self] in self?.onGoToSpace() }
        search.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: search.topAnchor),
            panel.bottomAnchor.constraint(equalTo: search.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: search.trailingAnchor),
        ])
    }

    private var selectedHallName: String {
        guard model.scope == .venue else { return String(localized: "Campus") }
        return model.halls.first(where: { $0.externalMapId == model.selectedMapID })
            .map(BigSightVenue.localizedHallName(for:))
            ?? String(localized: "Venue")
    }

    /// The campus and every hall, the shown one checked. A hall's catalog
    /// name is its subtitle, so it can be matched against printed catalogs
    /// and signs. Choosing the shown area does nothing.
    private func venueMenuContent() -> UIMenu {
        let model = model
        let shownMapID = model.scope == .venue ? model.selectedMapID : nil
        var actions = [
            UIAction(title: String(localized: "Campus"), state: shownMapID == nil ? .on : .off) { _ in
                guard shownMapID != nil else { return }
                model.showCampus()
            },
        ]
        for hall in model.halls {
            let mapID = hall.externalMapId
            let action = UIAction(
                title: BigSightVenue.localizedHallName(for: hall),
                subtitle: hall.name,
                state: shownMapID == mapID ? .on : .off
            ) { _ in
                guard shownMapID != mapID else { return }
                model.select(mapID: mapID)
            }
            action.accessibilityLabel = BigSightVenue.localizedHallName(for: hall)
            actions.append(action)
        }
        return UIMenu(children: actions)
    }

    @objc private func toggleGenreOverlay() {
        model.toggleGenreOverlay()
    }

    @objc private func toggleSearch() {
        model.setSearchPresented(!model.isSearchPresented)
    }
}
