import UIKit

/// Map search: the field, the results for every
/// event day, and the Go to Space button. A new panel each time search
/// opens: it takes the kept query and focuses the field.
@MainActor
final class MapSearchPanelView: MapPassthroughView, UITextFieldDelegate {
    private let model: MapScreenModel
    private let onGoToSpace: () -> Void

    private let stack = MapPassthroughStackView()
    private let fieldSurface = MapChromeSurfaceView(shape: .capsule)
    private let fieldRow = UIStackView()
    private let magnifier = UIImageView()
    private let field = UITextField()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let summary = UILabel()
    private let clearButton = UIButton(type: .custom)
    private var fieldTrailing: NSLayoutConstraint!
    /// The magnifier's and the clear glyph's sides, with Dynamic Type.
    private var iconSides: [NSLayoutConstraint] = []
    private let results: MapSearchResultsView
    private let goToSpace = MapGoToSpaceButton()
    private let fieldContainer = UIView()
    /// Whether the results show: a pick hides them until the query or the
    /// focus changes.
    private var showsResults = true

    init(model: MapScreenModel, onGoToSpace: @escaping () -> Void) {
        self.model = model
        self.onGoToSpace = onGoToSpace
        results = MapSearchResultsView(model: model)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        stack.axis = .vertical
        stack.spacing = Spacing.small
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        buildField()
        fieldContainer.addSubview(fieldSurface)
        fieldContainer.addSubview(fieldRow)
        fieldContainer.translatesAutoresizingMaskIntoConstraints = false
        fieldTrailing = fieldRow.trailingAnchor.constraint(equalTo: fieldContainer.trailingAnchor, constant: -Spacing.medium)
        NSLayoutConstraint.activate([
            fieldSurface.topAnchor.constraint(equalTo: fieldContainer.topAnchor),
            fieldSurface.bottomAnchor.constraint(equalTo: fieldContainer.bottomAnchor),
            fieldSurface.leadingAnchor.constraint(equalTo: fieldContainer.leadingAnchor),
            fieldSurface.trailingAnchor.constraint(equalTo: fieldContainer.trailingAnchor),
            fieldRow.leadingAnchor.constraint(equalTo: fieldContainer.leadingAnchor, constant: Spacing.medium),
            fieldTrailing,
            fieldRow.centerYAnchor.constraint(equalTo: fieldContainer.centerYAnchor),
            fieldRow.topAnchor.constraint(greaterThanOrEqualTo: fieldContainer.topAnchor),
            fieldContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            // As short as its row allows: the field never takes the panel's
            // spare height.
            fieldContainer.heightAnchor.constraint(equalToConstant: HitArea.minimum).withPriority(.fittingSizeLevel + 1),
        ])

        results.onSelect = { [weak self] result in
            guard let self else { return }
            self.field.resignFirstResponder()
            self.showsResults = false
            self.model.select(result)
            self.render()
        }
        goToSpace.addTarget(self, action: #selector(goToSpaceTapped), for: .touchUpInside)

        stack.addArrangedSubview(fieldContainer)
        stack.addArrangedSubview(results)
        stack.addArrangedSubview(goToSpace)

        field.text = model.searchQuery
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // `.onAppear { isFocused = true }`.
        if window != nil, !didFocus {
            didFocus = true
            field.becomeFirstResponder()
        }
    }

    private var didFocus = false

    // MARK: Field

    private func buildField() {
        fieldRow.axis = .horizontal
        fieldRow.alignment = .center
        fieldRow.spacing = Spacing.small
        fieldRow.translatesAutoresizingMaskIntoConstraints = false

        magnifier.image = LucideIcon.uiImage(for: "magnifyingglass")
        magnifier.tintColor = .secondaryLabel
        magnifier.contentMode = .scaleAspectFit
        magnifier.isAccessibilityElement = false
        let iconSide = UIActionButton.iconDimension
        iconSides += [
            magnifier.widthAnchor.constraint(equalToConstant: iconSide),
            magnifier.heightAnchor.constraint(equalToConstant: iconSide),
        ]

        // A short prompt fits on one line in every language at XXXL.
        field.placeholder = String(localized: "Circle, creator, or space")
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .search
        field.tintColor = UIColor(named: "AccentColor") ?? .tintColor
        field.delegate = self
        field.accessibilityLabel = String(localized: "Search circles")
        field.accessibilityHint = String(localized: "Search circle names, creators, or space codes on every day")
        field.accessibilityIdentifier = "map-search-field"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(self, action: #selector(textChanged), for: .editingChanged)
        field.addTarget(self, action: #selector(focusChanged), for: .editingDidBegin)

        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        spinner.hidesWhenStopped = true

        // No count for zero results: the empty message says so.
        summary.font = .textStyle(.caption2, weight: .semibold, monospacedDigits: true)
        summary.adjustsFontForContentSizeCategory = true
        summary.textColor = .secondaryLabel
        summary.setContentHuggingPriority(.required, for: .horizontal)
        // The count gives way before the query: at large text sizes it is
        // cut, and the field keeps 40 % of the row (below).
        summary.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        summary.accessibilityIdentifier = "map-search-summary"

        let clearIcon = UIImageView(image: LucideIcon.uiImage(for: "xmark.circle.fill"))
        clearIcon.tintColor = .secondaryLabel
        clearIcon.contentMode = .scaleAspectFit
        clearIcon.isUserInteractionEnabled = false
        clearIcon.translatesAutoresizingMaskIntoConstraints = false
        clearButton.addSubview(clearIcon)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            clearButton.widthAnchor.constraint(equalToConstant: HitArea.minimum),
            clearButton.heightAnchor.constraint(equalToConstant: HitArea.minimum),
            clearIcon.centerXAnchor.constraint(equalTo: clearButton.centerXAnchor),
            clearIcon.centerYAnchor.constraint(equalTo: clearButton.centerYAnchor),
        ])
        iconSides += [
            clearIcon.widthAnchor.constraint(equalToConstant: iconSide),
            clearIcon.heightAnchor.constraint(equalToConstant: iconSide),
        ]
        NSLayoutConstraint.activate(iconSides)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.iconSides.forEach { $0.constant = UIActionButton.iconDimension }
            self.render()
        }
        clearButton.accessibilityLabel = String(localized: "Clear search")
        clearButton.accessibilityIdentifier = "map-search-clear"
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        for view in [magnifier, field, spinner, summary, clearButton] as [UIView] {
            fieldRow.addArrangedSubview(view)
        }
        field.widthAnchor.constraint(greaterThanOrEqualTo: fieldRow.widthAnchor, multiplier: 0.4)
            .withPriority(.defaultHigh + 1).isActive = true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func textChanged() {
        showsResults = true
        model.updateSearchQuery(field.text ?? "")
        render()
    }

    @objc private func focusChanged() {
        showsResults = true
        render()
    }

    @objc private func clearTapped() {
        field.text = ""
        textChanged()
        field.becomeFirstResponder()
    }

    /// Ends the panel at `bottom` (in `view`'s coordinates) when the
    /// results would run past it: the results give up rows, and the Go to
    /// Space button stays above it or waits. `nil` lifts the limit.
    func limit(toBottom bottom: CGFloat?, in view: UIView) {
        guard let bottom else {
            results.heightLimit = .greatestFiniteMagnitude
            showGoToSpace(true)
            return
        }
        if results.isHidden {
            // Without results the button stands under the field. At the
            // largest text sizes it wraps to several lines: it waits while it
            // would run under the controls or the keyboard.
            results.heightLimit = .greatestFiniteMagnitude
            let fieldBottom = fieldContainer.convert(CGPoint(x: 0, y: fieldContainer.bounds.maxY), to: view).y
            showGoToSpace(fieldBottom + stack.spacing + goToSpaceHeight() <= bottom)
            return
        }
        // The results' top and the button's height do not change with the
        // results' height or the button's visibility, so the limit does not
        // feed back.
        let resultsTop = results.convert(CGPoint.zero, to: view).y
        let button = goToSpaceHeight()
        let room = bottom - resultsTop - stack.spacing - button
        // Below about two rows (the largest text sizes, where the button
        // wraps to several lines, or over the keyboard), the results take
        // the room and the button waits: the results matter more.
        let fits = room >= Self.minimumResultsHeight
        results.heightLimit = max(0, fits ? room : bottom - resultsTop)
        showGoToSpace(fits)
    }

    /// The button's height at the stack's width and the text size. A hidden
    /// button measures short (44 pt where it shows 145 pt at XXXL), so the
    /// height it had while shown is kept. With the short measure the button
    /// showed and hid again on every layout pass, and the main thread never
    /// rested (cominavi/cominavi#110 g9).
    private func goToSpaceHeight() -> CGFloat {
        let key = GoToSpaceSize(
            width: stack.bounds.width.rounded(),
            category: traitCollection.preferredContentSizeCategory
        )
        if goToSpace.isHidden, let height = goToSpaceHeights[key] { return height }
        let height = goToSpace.systemLayoutSizeFitting(
            CGSize(width: stack.bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        if !goToSpace.isHidden { goToSpaceHeights[key] = height }
        return height
    }

    private struct GoToSpaceSize: Hashable {
        let width: CGFloat
        let category: UIContentSizeCategory
    }

    private var goToSpaceHeights: [GoToSpaceSize: CGFloat] = [:]

    /// A stack view lays out its arranged subviews again on each visibility
    /// change, so the button changes only when it must.
    private func showGoToSpace(_ shows: Bool) {
        if goToSpace.isHidden == shows { goToSpace.isHidden = !shows }
    }

    private static let minimumResultsHeight: CGFloat = 120

    @objc private func goToSpaceTapped() {
        field.resignFirstResponder()
        onGoToSpace()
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

    private var hasQuery: Bool {
        !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func render() {
        let count = model.searchResultCount
        let isSearching = model.isSearching
        if isSearching {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        // At the accessibility sizes the query takes the whole field: the
        // list under it shows the matches.
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        summary.isHidden = isSearching || !hasQuery || count == 0 || isLarge
        if !summary.isHidden {
            summary.text = String(AttributedString(localized: "^[\(count) circle](inflect: true)").characters)
            summary.accessibilityLabel = String(localized: "\(count) matching circles")
        }
        let hasText = !(field.text ?? "").isEmpty
        clearButton.isHidden = !hasText
        // The clear button draws its own 44 pt target to the edge.
        fieldTrailing.constant = hasText ? 0 : -Spacing.medium

        results.isHidden = !(showsResults && hasQuery && (!isSearching || count > 0))
        if !results.isHidden {
            results.reload()
        }
    }
}

/// "Go to a space by block and number", a full-width glass pill.
@MainActor
private final class MapGoToSpaceButton: UIControl {
    private let surface = MapChromeSurfaceView(shape: .capsule)
    private let label = UILucideLabel(icon: "mappin.and.ellipse", font: UIActionButton.controlFont)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        label.text = String(localized: "Go to a space by block and number")
        label.textColor = .label
        label.tintColor = .label
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            // `.frame(maxWidth: .infinity)` centers the label.
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Spacing.large),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Spacing.large),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Spacing.small),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = label.text
        accessibilityHint = String(localized: "Choose the event day, block letter, and space number")
        accessibilityIdentifier = "map-go-to-space-button"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { label.alpha = isHighlighted ? 0.5 : 1 }
    }
}

// MARK: - Results

/// Search results for every event day, current day first, in a glass panel
/// at most 280 pt tall (480 pt on iPad). Day headers stay pinned; a drag
/// closes the keyboard.
@MainActor
private final class MapSearchResultsView: UIView, UITableViewDataSource, UITableViewDelegate {
    private let model: MapScreenModel
    var onSelect: (MapScreenModel.SearchResult) -> Void = { _ in }

    private let surface = MapChromeSurfaceView(shape: .panel)
    private let table = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let tableHeader = UIView()
    private var panelHeight: NSLayoutConstraint!
    /// The most room the screen leaves the panel (`MapSearchPanelView.limit`).
    var heightLimit: CGFloat = .greatestFiniteMagnitude {
        didSet { if heightLimit != oldValue { setNeedsLayout() } }
    }
    private var groups: [MapScreenModel.SearchResultGroup] = []

    init(model: MapScreenModel) {
        self.model = model
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // The rows sit in the glass's content view, which resolves their
        // text colors as SwiftUI's glass does; the surface takes touches
        // for them.
        addSubview(surface)
        surface.contentView.addSubview(table)
        surface.clipsToBounds = true
        surface.isUserInteractionEnabled = true

        table.translatesAutoresizingMaskIntoConstraints = false
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.sectionHeaderTopPadding = 0
        table.keyboardDismissMode = .onDrag
        table.alwaysBounceVertical = false
        table.showsVerticalScrollIndicator = true
        table.dataSource = self
        table.delegate = self
        table.register(MapSearchResultCell.self, forCellReuseIdentifier: MapSearchResultCell.reuseID)
        table.register(MapSearchDayHeader.self, forHeaderFooterViewReuseIdentifier: MapSearchDayHeader.reuseID)
        // The 4 pt padding scrolls with the rows, so pinned headers reach the
        // top edge.
        table.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: Spacing.xSmall))

        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.numberOfLines = 0
        emptyLabel.accessibilityIdentifier = "map-search-empty"

        panelHeight = heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            panelHeight,
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            table.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            table.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor),
        ])
        isAccessibilityElement = false
        shouldGroupAccessibilityChildren = true
        accessibilityLabel = String(localized: "Search results")
        accessibilityIdentifier = "map-search-results"
        accessibilityContainerType = .semanticGroup
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func reload() {
        groups = model.searchResultGroups
        layoutTableHeader(message: emptyMessage)
        table.reloadData()
        setNeedsLayout()
    }

    /// Explains a day without matches. When other days have matches, it
    /// names the next one so the attendee knows where the circles are.
    private var emptyMessage: String? {
        let currentDay = model.selectedDay
        guard groups.first?.day != currentDay else { return nil }
        guard let otherDay = groups.first else {
            return String(localized: "No circles match this search")
        }
        return String(localized: "No circles on Day \(currentDay) · \(otherDay.results.count) on Day \(otherDay.day)")
    }

    private func layoutTableHeader(message: String?) {
        emptyLabel.removeFromSuperview()
        let width = max(bounds.width, 1)
        var headerHeight = Spacing.xSmall
        if let message {
            emptyLabel.text = message
            let textWidth = width - 2 * Spacing.large
            let textHeight = emptyLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
            emptyLabel.frame = CGRect(x: Spacing.large, y: Spacing.xSmall + Spacing.medium, width: textWidth, height: textHeight)
            tableHeader.addSubview(emptyLabel)
            headerHeight += textHeight + 2 * Spacing.medium
        }
        tableHeader.frame = CGRect(x: 0, y: 0, width: width, height: headerHeight)
        table.tableHeaderView = tableHeader
    }

    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            layoutTableHeader(message: emptyMessage)
        }
        table.layoutIfNeeded()
        let maximum: CGFloat = traitCollection.horizontalSizeClass == .regular ? 480 : 280
        let wanted = min(table.contentSize.height, maximum, heightLimit)
        if abs(panelHeight.constant - wanted) > 0.5 {
            panelHeight.constant = wanted
        }
    }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { groups.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].results.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: MapSearchResultCell.reuseID, for: indexPath)
        let group = groups[indexPath.section]
        let result = group.results[indexPath.row]
        (cell as? MapSearchResultCell)?.onTap = { [weak self] in self?.onSelect(result) }
        (cell as? MapSearchResultCell)?.configure(
            result: result,
            otherLevel: model.otherLevel(of: result),
            showsDivider: indexPath.row < group.results.count - 1
        )
        return cell
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: MapSearchDayHeader.reuseID)
        (header as? MapSearchDayHeader)?.configure(day: groups[section].day)
        return header
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        false
    }
}

/// "Day 1", pinned over the rows on the regular material.
@MainActor
private final class MapSearchDayHeader: UITableViewHeaderFooterView {
    static let reuseID = "MapSearchDayHeader"
    private let label = UILabel()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        // The regular material, as SwiftUI's header has: it washes the
        // map's colors under the pinned header. It is a second material in
        // the panel's glass, but only while results show, never while the
        // map pans with the chrome alone (#100).
        var background = UIBackgroundConfiguration.clear()
        background.customView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        backgroundConfiguration = background
        label.font = .textStyle(.footnote, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.xSmall),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.xSmall),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.large),
            label.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -Spacing.large),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .header]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(day: Int) {
        label.text = String(localized: "Day \(day)")
        accessibilityLabel = label.text
    }
}

/// One result: the circle and pen names, and the short address with the
/// level when the map shows another one. At accessibility sizes the address
/// moves below the names, so the circle name keeps the full row width.
@MainActor
private final class MapSearchResultCell: UITableViewCell {
    static let reuseID = "MapSearchResultCell"

    private let row = UIStackView()
    private let names = UIStackView()
    private let title = UILabel()
    private let penName = UILabel()
    private let address = UIStackView()
    private let code = UILabel()
    private let badge = UIStatusBadge(tone: .neutral)
    private let divider = UIView()
    private var dividerHeight: NSLayoutConstraint!
    /// The row's button: VoiceOver and UI tests find a button, as the
    /// SwiftUI row is, rather than a table cell.
    private let button = MapSearchRowButton()
    var onTap: () -> Void = {}

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.numberOfLines = 2
        penName.font = .preferredFont(forTextStyle: .subheadline)
        penName.adjustsFontForContentSizeCategory = true
        penName.textColor = .secondaryLabel
        penName.numberOfLines = 1
        names.axis = .vertical
        names.alignment = .leading
        names.spacing = Spacing.xxSmall
        names.addArrangedSubview(title)
        names.addArrangedSubview(penName)

        code.font = .textStyle(.headline, monospacedDigits: true)
        code.adjustsFontForContentSizeCategory = true
        code.textColor = .secondaryLabel
        code.setContentHuggingPriority(.required, for: .horizontal)
        code.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        address.axis = .horizontal
        address.alignment = .firstBaseline
        address.spacing = Spacing.xSmall
        address.addArrangedSubview(code)
        address.addArrangedSubview(badge)
        address.setContentHuggingPriority(.required, for: .horizontal)
        address.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(button)
        row.isUserInteractionEnabled = false
        button.addSubview(row)
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        divider.backgroundColor = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(divider)
        // `Divider()` takes a pixel of its own between the rows.
        dividerHeight = divider.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: divider.topAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: HitArea.minimum),
            row.topAnchor.constraint(equalTo: button.topAnchor, constant: Spacing.small),
            row.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -Spacing.small),
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Spacing.large),
            row.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Spacing.large),
            divider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.large),
            divider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            dividerHeight,
        ])
        arrange()
        resolveBadgeFill()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.arrange()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.resolveBadgeFill()
        }

        isAccessibilityElement = false
        button.isAccessibilityElement = true
        button.accessibilityTraits = .button
        button.accessibilityHint = String(localized: "Shows this circle on the map")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The glass resolves system colors in its content for legibility. The
    /// text should be (SwiftUI's `.secondary` is too), but the badge's fill
    /// stays the plain fill SwiftUI draws, resolved outside the glass.
    private func resolveBadgeFill() {
        let plain = UITraitCollection(userInterfaceStyle: traitCollection.userInterfaceStyle)
        badge.backgroundColor = UIColor.tertiarySystemFill.resolvedColor(with: plain)
    }

    private func arrange() {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            row.axis = .vertical
            row.alignment = .leading
            row.spacing = Spacing.xxSmall
            // The space code may wrap at the largest sizes, and the floor
            // badge goes under it: "West あ01a 1F" is wider than the panel.
            address.axis = .vertical
            address.alignment = .leading
            code.numberOfLines = 0
            code.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            // No name is cut: one list of pen names fills three lines.
            title.numberOfLines = 0
            penName.numberOfLines = 0
            row.addArrangedSubview(names)
            row.addArrangedSubview(address)
        } else {
            address.axis = .horizontal
            address.alignment = .firstBaseline
            code.numberOfLines = 1
            code.setContentCompressionResistancePriority(.required, for: .horizontal)
            title.numberOfLines = 2
            penName.numberOfLines = 1
            row.axis = .horizontal
            row.alignment = .firstBaseline
            row.spacing = Spacing.medium
            names.setContentHuggingPriority(.defaultLow, for: .horizontal)
            names.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            row.addArrangedSubview(names)
            row.addArrangedSubview(address)
        }
    }

    func configure(result: MapScreenModel.SearchResult, otherLevel: Int?, showsDivider: Bool) {
        let displayName = result.circleName.isEmpty ? String(localized: "No circle assigned") : result.circleName
        title.text = displayName
        penName.text = result.penName
        penName.isHidden = result.penName.isEmpty
        code.text = result.address.displayText(.short)
        badge.isHidden = otherLevel == nil
        if let otherLevel {
            badge.update(title: VenueLevels.name(otherLevel))
            badge.accessibilityIdentifier = "map-search-result-level-\(otherLevel)"
        }
        divider.isHidden = !showsDivider
        dividerHeight.constant = showsDivider ? 1 / max(1, traitCollection.displayScale) : 0
        button.accessibilityLabel = [
            displayName, result.penName, result.address.formatted(.short),
            otherLevel.map(VenueLevels.accessibilityName) ?? "",
        ]
        .filter { !$0.isEmpty }
        .joined(separator: ", ")
        button.accessibilityIdentifier = "map-search-result-\(result.id)"
        // The row is one VoiceOver element; UI tests still find the badge.
        button.automationElements = otherLevel == nil ? [] : [badge]
    }

    @objc private func tapped() {
        onTap()
    }
}

/// A plain button around a result row; the row dims while pressed.
@MainActor
private final class MapSearchRowButton: UIControl {
    override var isHighlighted: Bool {
        didSet { subviews.forEach { $0.alpha = isHighlighted ? 0.5 : 1 } }
    }
}
