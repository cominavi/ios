import SwiftUI
import UIKit

/// The rows of a Plan or Circle screen, as values (design §5.2.1). The
/// list container diffs them by ID and redraws only the rows that changed.
struct SharedPlanListContent: Equatable {
    struct Section: Equatable {
        enum Kind: Equatable {
            /// A grouped card: a circle and its items, a notice group.
            case card
            /// A header-only section: day or hall (§5.2.5). No card.
            case header
        }

        let id: String
        let kind: Kind
        let rows: [Row]
    }

    struct Row: Equatable, Identifiable {
        let id: String
        let content: RowContent
        /// Shows the system disclosure chevron and highlights when tapped.
        let isNavigable: Bool
        /// Makes the whole cell, chevron included, one VoiceOver button.
        var accessibility: SharedPlanRowAccessibility?
    }

    var sections: [Section] = []
    /// Rows to scroll to the top once, by ID.
    var scrollTarget: String?
    /// What the rows show, such as the lens. When it changes, the list is
    /// rebuilt at once, without animation (§7.4).
    var layoutKey = ""

    var isEmpty: Bool { sections.allSatisfy(\.rows.isEmpty) }
}

/// What one row draws.
enum SharedPlanRowContent: Equatable {
    case item(SharedPlanItemRowData)
    case circle(SharedPlanCircleRowData)
    case dayHeader(title: String, subtitle: String)
    case hallHeader(String)
    case notice(SharedPlanNoticeRowData)
    /// One line of text with an optional leading glyph, such as "Also wanted
    /// here: 2 more" or "Nothing wanted yet · Add an Item".
    case line(SharedPlanLineRowData)
    /// A view the screen supplies, such as the Circle screen's header or
    /// notes field.
    case custom(id: String, version: Int)
}

typealias RowContent = SharedPlanRowContent

/// A custom row that VoiceOver reads as one button over its whole cell,
/// such as the Circle screen's header, so focus outlines the card the user
/// sees and not only the text inside it.
struct SharedPlanRowAccessibility: Equatable {
    let label: String
    let identifier: String
}

struct SharedPlanNoticeRowData: Equatable {
    enum Tone: Equatable {
        case neutral
        case decision
        case warning
    }

    let symbol: String
    let tone: Tone
    let text: String
    /// A button on the row's trailing edge, such as "Switch to C105".
    let buttonTitle: String?
}

struct SharedPlanLineRowData: Equatable {
    let symbol: String?
    let text: String
    let isAccent: Bool
    let isSecondary: Bool
    /// Red, for an action that removes something.
    var isDestructive = false
}

/// What a list asks its screen for.
@MainActor
struct SharedPlanListHandlers {
    var select: (String) -> Void = { _ in }
    var itemActions: (SharedPlanItemRowData) -> SharedPlanItemRowActions = { _ in SharedPlanItemRowActions() }
    var noticeButton: (String) -> Void = { _ in }
    var leadingSwipe: (String) -> [SharedPlanRowAction] = { _ in [] }
    var trailingSwipe: (String) -> [SharedPlanRowAction] = { _ in [] }
    var contextMenu: (String) -> [SharedPlanRowAction] = { _ in [] }
    var cut: (Int) -> UIImage? = { _ in nil }
    var custom: (String) -> AnyView = { _ in AnyView(EmptyView()) }
}

/// A swipe action or context menu item that mirrors a visible control
/// (§5.3.4).
struct SharedPlanRowAction {
    enum Style {
        case normal
        case accent
        case destructive
    }

    let title: String
    let systemImage: String
    var style: Style = .normal
    var isEnabled = true
    /// A context menu draws a separator above this action.
    var startsGroup = false
    let perform: () -> Void
}

/// The Plan and Circle screens' list: a `UICollectionView` with an
/// inset-grouped list layout, a diffable data source and SwiftUI cells
/// (design §5.2.1, Decision 27). It keeps the first visible row still when
/// rows arrive above it (§7.3) and never reorders on a state change.
struct SharedPlanList: UIViewControllerRepresentable {
    let content: SharedPlanListContent
    let handlers: SharedPlanListHandlers
    var accessibilityIdentifier = "shared-plan-list"
    /// Room for a bar SwiftUI draws over the top of the list, such as the
    /// lens bar, which UIKit's safe area does not include.
    var topInset: CGFloat = 0

    func makeUIViewController(context: Context) -> SharedPlanListController {
        let controller = SharedPlanListController()
        controller.collectionView.accessibilityIdentifier = accessibilityIdentifier
        return controller
    }

    func updateUIViewController(_ controller: SharedPlanListController, context: Context) {
        controller.handlers = handlers
        controller.setTopInset(topInset)
        controller.apply(content, animated: !context.transaction.disablesAnimations)
    }
}

final class SharedPlanListController: UIViewController, UICollectionViewDelegate {
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private var rows: [String: SharedPlanListContent.Row] = [:]
    private var sectionKinds: [String: SharedPlanListContent.Section.Kind] = [:]
    private var rowKinds: [String: SharedPlanListContent.Section.Kind] = [:]
    private var appliedScrollTarget: String?
    private var appliedLayoutKey: String?
    var handlers = SharedPlanListHandlers()

    /// Keeps the list's top below a bar drawn over it; a list resting at
    /// the top stays at the top.
    func setTopInset(_ inset: CGFloat) {
        guard abs(collectionView.contentInset.top - inset) > 0.5 else { return }
        let wasAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
        collectionView.contentInset.top = inset
        collectionView.verticalScrollIndicatorInsets.top = inset
        if wasAtTop {
            collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
        }
    }

    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            self?.section(at: index, environment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        configureDataSource()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        view = collectionView
    }

    // MARK: Layout

    private func section(
        at index: Int,
        environment: NSCollectionLayoutEnvironment
    ) -> NSCollectionLayoutSection? {
        let sectionID = dataSource?.sectionIdentifier(for: index)
        let kind = sectionID.flatMap { sectionKinds[$0] } ?? .card
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        configuration.headerMode = .none
        configuration.showsSeparators = kind == .card
        configuration.itemSeparatorHandler = { [weak self] indexPath, separator in
            var separator = separator
            if let id = self?.dataSource.itemIdentifier(for: indexPath) {
                switch self?.rows[id]?.content {
                case .item:
                    // Item rows start their separator under the name, past
                    // the tick column.
                    separator.bottomSeparatorInsets.leading = 52
                case .custom(id: "header", _):
                    // The Circle screen's header starts it over the
                    // sold-out line's text, which moves with the text size.
                    if let traits = self?.collectionView.traitCollection {
                        separator.bottomSeparatorInsets.leading =
                            SharedPlanCircleSoldOutRow.textInset(compatibleWith: traits)
                    }
                default:
                    break
                }
            }
            return separator
        }
        configuration.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeConfiguration(indexPath, leading: true)
        }
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeConfiguration(indexPath, leading: false)
        }
        let card = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        let section: NSCollectionLayoutSection
        if kind == .header {
            // A plain section, placed like the cards: an inset grouped
            // cell rounds its corners and would cut off the first glyph of
            // a header's last line.
            var plain = UICollectionLayoutListConfiguration(appearance: .plain)
            plain.backgroundColor = .clear
            plain.showsSeparators = false
            plain.headerMode = .none
            section = NSCollectionLayoutSection.list(using: plain, layoutEnvironment: environment)
            section.contentInsetsReference = card.contentInsetsReference
            section.contentInsets = card.contentInsets
            section.contentInsets.top = 4
            section.contentInsets.bottom = 0
        } else {
            section = card
            section.contentInsets.top = 6
            section.contentInsets.bottom = 14
        }
        // A readable width of 680 pt, centred, on wide screens (§5.21).
        let width = environment.container.effectiveContentSize.width
        let side = (width - Self.readableWidth) / 2
        if side > section.contentInsets.leading {
            section.contentInsets.leading = side
            section.contentInsets.trailing = side
        }
        return section
    }

    static let readableWidth: CGFloat = 680

    // MARK: Cells

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, String> {
            [weak self] cell, _, id in
            self?.configure(cell, id: id)
        }
        dataSource = UICollectionViewDiffableDataSource<String, String>(collectionView: collectionView) {
            collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
    }

    private func configure(_ cell: UICollectionViewListCell, id: String) {
        guard let row = rows[id] else { return }
        let handlers = handlers
        cell.accessories = row.isNavigable ? [.disclosureIndicator()] : []
        let isInCard = rowKinds[id] != .header
        switch row.content {
        case .dayHeader, .hallHeader:
            cell.backgroundConfiguration = .clear()
        case .custom where !isInCard:
            // A custom row draws its own background unless it is a card.
            cell.backgroundConfiguration = .clear()
        default:
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = .secondarySystemGroupedBackground
            cell.backgroundConfiguration = background
        }
        cell.contentConfiguration = UIHostingConfiguration {
            SharedPlanListRowView(row: row, handlers: handlers)
        }
        .margins(.all, 0)
        .minSize(height: 0)
        cell.accessibilityIdentifier = nil
        // A notice or line row is one button that reads its sentence, not
        // the cell's unlabelled button around the row's own elements.
        if let accessibility = row.accessibility {
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = accessibility.label
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = accessibility.identifier
            return
        }
        switch row.content {
        case .notice(let data) where data.buttonTitle == nil:
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = data.text
            cell.accessibilityTraits = .button
        case .line(let data):
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = data.text
            cell.accessibilityTraits = .button
        default:
            cell.isAccessibilityElement = false
            cell.accessibilityLabel = nil
            cell.accessibilityTraits = .none
        }
    }

    // MARK: Updates

    /// Applies new rows. Rows inserted above the first visible row are
    /// applied without animation and the offset grows by their height, so
    /// what you are reading stays where it is (§7.3).
    func apply(_ content: SharedPlanListContent, animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        var newRows: [String: SharedPlanListContent.Row] = [:]
        var kinds: [String: SharedPlanListContent.Section.Kind] = [:]
        var newRowKinds: [String: SharedPlanListContent.Section.Kind] = [:]
        for section in content.sections where !section.rows.isEmpty {
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.rows.map(\.id), toSection: section.id)
            kinds[section.id] = section.kind
            for row in section.rows {
                newRows[row.id] = row
                newRowKinds[row.id] = section.kind
            }
        }
        let changed = newRows.compactMap { id, row in
            rows[id].map { $0 == row ? nil : id } ?? nil
        }
        let old = dataSource.snapshot()
        let isFirstApply = old.numberOfItems == 0
        let layoutChanged = appliedLayoutKey != nil && appliedLayoutKey != content.layoutKey
        appliedLayoutKey = content.layoutKey
        // A list resting at the top stays at the top, so a notice that
        // arrives there is seen; further down, the reading position holds.
        let isAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
        let anchor = isAtTop ? nil : firstVisibleAnchor()
        let insertsAbove = !layoutChanged && anchor.map { anchor in
            Self.position(of: anchor.id, in: old) != Self.position(of: anchor.id, in: snapshot)
        } ?? false

        rows = newRows
        rowKinds = newRowKinds
        sectionKinds = kinds
        if !changed.isEmpty {
            snapshot.reconfigureItems(changed.filter { snapshot.indexOfItem($0) != nil })
        }
        let sectionsChanged = old.sectionIdentifiers != snapshot.sectionIdentifiers
        if sectionsChanged {
            collectionView.collectionViewLayout.invalidateLayout()
        }

        if insertsAbove, let anchor {
            dataSource.apply(snapshot, animatingDifferences: false)
            collectionView.layoutIfNeeded()
            if let indexPath = dataSource.indexPath(for: anchor.id),
               let attributes = collectionView.layoutAttributesForItem(at: indexPath)
            {
                let delta = (attributes.frame.minY - collectionView.contentOffset.y) - anchor.offset
                if abs(delta) > 0.1 {
                    collectionView.contentOffset.y += delta
                }
            }
        } else {
            let animate = animated && !isFirstApply && !layoutChanged && !UIAccessibility.isReduceMotionEnabled
            if animate {
                UIView.animate(springDuration: 0.5, bounce: 0) {
                    self.dataSource.apply(snapshot, animatingDifferences: true)
                }
            } else {
                dataSource.apply(snapshot, animatingDifferences: false)
            }
        }

        if let target = content.scrollTarget, target != appliedScrollTarget,
           let indexPath = dataSource.indexPath(for: target)
        {
            appliedScrollTarget = target
            collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
        }
    }

    private struct Anchor {
        let id: String
        /// The row's distance from the top of the visible area.
        let offset: CGFloat
    }

    private func firstVisibleAnchor() -> Anchor? {
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let visible = collectionView.indexPathsForVisibleItems
            .compactMap { indexPath -> (IndexPath, CGRect)? in
                collectionView.layoutAttributesForItem(at: indexPath).map { (indexPath, $0.frame) }
            }
            .filter { $0.1.maxY > top }
            .sorted { $0.1.minY < $1.1.minY }
        guard let first = visible.first,
              let id = dataSource.itemIdentifier(for: first.0)
        else { return nil }
        return Anchor(id: id, offset: first.1.minY - collectionView.contentOffset.y)
    }

    /// How many rows come before `id`; nil when it is not in the snapshot.
    private static func position(
        of id: String,
        in snapshot: NSDiffableDataSourceSnapshot<String, String>
    ) -> Int? {
        snapshot.itemIdentifiers.firstIndex(of: id)
    }

    // MARK: Delegate

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return false }
        return rows[id]?.isNavigable == true || isSelectable(id)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        handlers.select(id)
    }

    private func isSelectable(_ id: String) -> Bool {
        switch rows[id]?.content {
        case .item, .circle, .notice, .line: true
        default: false
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let id = dataSource.itemIdentifier(for: indexPath)
        else { return nil }
        let actions = handlers.contextMenu(id)
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { _ in
            // Each group is an inline menu, which draws the separators.
            var groups: [[UIMenuElement]] = []
            for action in actions {
                let item = UIAction(
                    title: action.title,
                    image: UIImage(systemName: action.systemImage),
                    attributes: action.style == .destructive ? .destructive : []
                ) { _ in action.perform() }
                if !action.isEnabled { item.attributes.insert(.disabled) }
                if action.startsGroup || groups.isEmpty {
                    groups.append([item])
                } else {
                    groups[groups.count - 1].append(item)
                }
            }
            if groups.count == 1 { return UIMenu(children: groups[0]) }
            return UIMenu(children: groups.map { UIMenu(options: .displayInline, children: $0) })
        }
    }

    private func swipeConfiguration(_ indexPath: IndexPath, leading: Bool) -> UISwipeActionsConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let actions = (leading ? handlers.leadingSwipe : handlers.trailingSwipe)(id)
            .filter(\.isEnabled)
        guard !actions.isEmpty else { return nil }
        let configuration = UISwipeActionsConfiguration(actions: actions.map { action in
            let contextual = UIContextualAction(
                style: action.style == .destructive ? .destructive : .normal,
                title: action.title
            ) { _, _, completion in
                action.perform()
                completion(true)
            }
            contextual.image = UIImage(systemName: action.systemImage)
            switch action.style {
            case .accent:
                contextual.backgroundColor = UIColor(named: "AccentColor") ?? .systemGreen
            case .normal:
                contextual.backgroundColor = .systemGray
            case .destructive:
                break
            }
            return contextual
        })
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }
}

// MARK: Row view

/// Draws one row of the list.
struct SharedPlanListRowView: View {
    let row: SharedPlanListContent.Row
    let handlers: SharedPlanListHandlers

    var body: some View {
        switch row.content {
        case .item(let data):
            SharedPlanItemRow(data: data, actions: handlers.itemActions(data))
        case .circle(let data):
            SharedPlanCircleRow(data: data, cut: handlers.cut(data.wcID))
        case let .dayHeader(title, subtitle):
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 16)
            .padding(.bottom, 2)
            // Counts change while the catalog loads; they are replaced, not
            // morphed, so a half-drawn digit never stays on screen.
            .transaction { $0.animation = nil }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        case .hallHeader(let title):
            Text(verbatim: title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
                .padding(.bottom, 0)
                .accessibilityAddTraits(.isHeader)
        case .notice(let data):
            SharedPlanNoticeRow(data: data) { handlers.noticeButton(row.id) }
        case .line(let data):
            SharedPlanLineRow(data: data)
        case let .custom(id, _):
            handlers.custom(id)
        }
    }
}

struct SharedPlanNoticeRow: View {
    let data: SharedPlanNoticeRowData
    let button: () -> Void
    /// The glyph's column grows with the text: a fixed 24 pt column let
    /// the AX5 glyph overlap the first word ("⚠ needs").
    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: data.symbol)
                .font(.body)
                .foregroundStyle(glyphColor)
                .frame(width: glyphWidth)
                .accessibilityHidden(true)
            Text(verbatim: data.text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let title = data.buttonTitle {
                Button(title, action: button)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.primary)
                    .fixedSize()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, data.buttonTitle == nil ? 4 : 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var glyphColor: Color {
        switch data.tone {
        case .neutral: .secondary
        case .decision: .sharedPlanDecision
        case .warning: .orange
        }
    }
}

struct SharedPlanLineRow: View {
    let data: SharedPlanLineRowData
    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            if let symbol = data.symbol {
                Image(systemName: symbol)
                    .font(.body)
                    .frame(width: glyphWidth)
                    .accessibilityHidden(true)
            }
            Text(verbatim: data.text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(
            data.isDestructive ? AnyShapeStyle(.red)
                : data.isAccent ? AnyShapeStyle(Color.sharedPlanAccentText)
                : data.isSecondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)
        )
        .padding(.leading, data.symbol == nil ? 16 : 14)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
