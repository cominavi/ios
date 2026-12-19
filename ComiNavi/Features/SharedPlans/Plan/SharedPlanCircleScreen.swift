import SwiftUI
import UIKit

/// Everything the group wants at one circle, and ticking what you bought
/// here (design §5.4).
struct SharedPlanCircleScreen: View {
    let model: SharedPlanPlanModel
    let wcID: Int
    /// A sheet to open on arrival, from Activity or a notification.
    var focus: SharedPlanCircleFocus?
    var addItem: (Int) -> Void = { _ in }
    /// Pushes the circle's catalog page (§5.10).
    var openCirclePage: (Int) -> Void = { _ in }

    @State private var actions: SharedPlanActionCenter
    @State private var notes: SharedPlanNotesModel?
    @State private var openItem: SharedPlanItemReference?
    @State private var decide: SharedPlanDecideReference?
    @State private var removedBy: String?
    @State private var scrollRequest = 0
    @State private var removal: SharedPlan?
    @State private var hasOpenedFocus = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    init(
        model: SharedPlanPlanModel,
        wcID: Int,
        focus: SharedPlanCircleFocus? = nil,
        addItem: @escaping (Int) -> Void = { _ in },
        openCirclePage: @escaping (Int) -> Void = { _ in }
    ) {
        self.model = model
        self.wcID = wcID
        self.focus = focus
        self.addItem = addItem
        self.openCirclePage = openCirclePage
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
    }

    private var circle: SharedPlanBoard.Circle? { model.board?.circle(wcID) }
    private var catalog: SharedPlanCatalogCircle? { model.catalog(wcID) }

    var body: some View {
        Group {
            if let board = model.board, let circle {
                SharedPlanList(
                    content: content(circle: circle, board: board),
                    handlers: handlers(circle: circle, board: board),
                    accessibilityIdentifier: "shared-plan-circle"
                )
                .ignoresSafeArea(.container, edges: .vertical)
            } else if model.board != nil {
                removed
            } else {
                SharedPlanSkeleton()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onAppear {
            AppData.sharedPlanNextCircle.visibleCircle = .init(planID: model.planID, wcID: wcID)
        }
        .onDisappear {
            let state = AppData.sharedPlanNextCircle
            if state.visibleCircle == .init(planID: model.planID, wcID: wcID) { state.visibleCircle = nil }
        }
        .navigationTitle(model.circleName(wcID))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SharedPlanCircleSubtitle(text: subtitle))
        .toolbar { toolbar }
        .sharedPlanActions(actions)
        .sheet(item: $openItem) { reference in
            SharedPlanItemSheet(model: model, reference: reference)
        }
        .sheet(item: $decide) { reference in
            SharedPlanDecideSheet(model: model, actions: actions, decisionID: reference.id)
        }
        .sharedPlanRemoveCircleConfirmation(
            plan: $removal,
            circleName: model.circleName(wcID),
            hasItems: { _ in !(circle?.items.isEmpty ?? true) },
            remove: removeCircle
        )
        .onAppear(perform: prepareNotes)
        .onChange(of: model.store.memoDraftsByPlanID[model.planID] != nil) { _, ready in
            if ready { prepareNotes() }
        }
        .task(id: model.board != nil) { openFocus() }
        .onDisappear {
            guard let notes else { return }
            Task { await notes.commit() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active, let notes else { return }
            Task { await notes.commit() }
        }
        .onChange(of: circle?.memo) { _, memo in
            notes?.planShows(memo ?? "")
        }
    }

    /// Opens the item sheet or the Decide sheet asked for, once.
    private func openFocus() {
        guard !hasOpenedFocus, let focus, let board = model.board else { return }
        hasOpenedFocus = true
        switch focus {
        case let .item(hash):
            if board.item(wcID: wcID, hash: hash) != nil {
                openItem = SharedPlanItemReference(wcID: wcID, hash: hash)
            }
        case let .decision(id):
            if board.decisions.contains(where: { $0.id == id }) {
                decide = SharedPlanDecideReference(id: id)
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let space = catalog?.space { parts.append(space) }
        if let day = catalog?.day, day > 0 {
            parts.append(String(localized: "Day \(day)", table: "SharedPlans", comment: "An event day"))
        }
        return parts.joined(separator: SharedPlanText.separator)
    }

    private func prepareNotes() {
        guard notes == nil, let key = circle?.key ?? model.store.boardSources[model.planID]?
            .circles.first(where: { $0.key.wcID == wcID })?.key
        else { return }
        let store = model.store
        let planID = model.planID
        // Keep the saved memo readable if the draft store is temporarily
        // unavailable. Starting at generation zero could lose new typing.
        guard let drafts = store.memoDraftsByPlanID[planID] else { return }
        let restored = drafts
            .filter { $0.circle == key && $0.replicaID == store.documentSnapshots[planID]?.replicaID }
            .max { $0.generation < $1.generation }
        notes = SharedPlanNotesModel(
            planID: planID,
            circle: key,
            service: store,
            replicaID: { store.documentSnapshots[planID]?.replicaID },
            shownText: { [weak model] in model?.board?.circle(key.wcID)?.memo ?? "" },
            restoring: restored
        )
    }

    // MARK: Content

    private func content(circle: SharedPlanBoard.Circle, board: SharedPlanBoard) -> SharedPlanListContent {
        let context = model.context
        // The header is the way to the circle page: a card row with a
        // chevron when there is a page to open, a clear row otherwise
        // (§5.4). The sold-out line is a row of its own under it, so its
        // button is never part of the header's tap.
        let hasPage = model.hasCirclePage(wcID)
        var headerRows: [SharedPlanListContent.Row] = [
            .init(
                id: "header",
                content: .custom(id: "header", version: headerVersion(circle)),
                isNavigable: hasPage,
                accessibility: hasPage
                    ? SharedPlanRowAccessibility(
                        label: SharedPlanCircleHeader.accessibilityLabel(model: model, wcID: wcID),
                        identifier: "shared-plan-circle-page"
                    )
                    : nil
            ),
        ]
        if circle.soldOut != nil {
            headerRows.append(.init(
                id: "header-sold-out",
                content: .custom(id: "header-sold-out", version: soldOutVersion(circle)),
                isNavigable: false
            ))
        }
        var sections: [SharedPlanListContent.Section] = [
            .init(id: hasPage ? "header-card" : "header", kind: hasPage ? .card : .header, rows: headerRows),
            .init(id: "items-title", kind: .header, rows: [.init(
                id: "items-title",
                content: .hallHeader(
                    String(localized: "Wanted Here", table: "SharedPlans", comment: "Circle screen section header")
                        + SharedPlanText.separator + circle.items.count.formatted()
                ),
                isNavigable: false
            )]),
        ]
        var itemRows = circle.items.map { item -> SharedPlanListContent.Row in
            let data = SharedPlanBoardRows.itemRow(item, in: circle, board: board, context: context)
            return .init(id: data.id, content: .item(data), isNavigable: false)
        }
        // Off like the row controls when editing is not possible: drawn
        // dimmed, and a tap says why instead of opening the sheet (§8.1).
        let canAdd = model.disabledReason == nil
        itemRows.append(.init(
            id: "add-item",
            content: .line(SharedPlanLineRowData(
                symbol: "plus",
                text: String(localized: "Add an Item", table: "SharedPlans", comment: "Row and sheet title: add an item at this circle"),
                isAccent: canAdd,
                isSecondary: !canAdd
            )),
            isNavigable: false
        ))
        sections.append(.init(id: "items", kind: .card, rows: itemRows))
        sections.append(.init(id: "items-footer", kind: .header, rows: [.init(
            id: "items-footer",
            content: .custom(id: "items-footer", version: footerVersion(circle, board: board)),
            isNavigable: false
        )]))
        sections.append(.init(id: "notes-title", kind: .header, rows: [.init(
            id: "notes-title",
            content: .hallHeader(String(localized: "Notes", table: "SharedPlans", comment: "Circle screen section header")),
            isNavigable: false
        )]))
        sections.append(.init(id: "notes", kind: .card, rows: [.init(
            id: "notes",
            content: .custom(id: "notes", version: notes == nil ? 0 : 1),
            isNavigable: false
        )]))
        sections.append(.init(id: "notes-footer", kind: .header, rows: [.init(
            id: "notes-footer",
            content: .custom(id: "notes-footer", version: notes == nil ? 0 : 1),
            isNavigable: false
        )]))
        return SharedPlanListContent(sections: sections)
    }

    private func headerVersion(_ circle: SharedPlanBoard.Circle) -> Int {
        var hasher = Hasher()
        hasher.combine(catalog?.name)
        hasher.combine(catalog?.space)
        hasher.combine(catalog?.penName)
        hasher.combine(catalog?.day)
        hasher.combine(catalog?.genre)
        hasher.combine(model.directory.cuts[wcID] != nil)
        hasher.combine(model.hasCirclePage(wcID))
        return hasher.finalize()
    }

    private func soldOutVersion(_ circle: SharedPlanBoard.Circle) -> Int {
        var hasher = Hasher()
        hasher.combine(circle.soldOut?.reporterUserID)
        hasher.combine(circle.soldOut?.reportedAt)
        hasher.combine(model.disabledReason)
        hasher.combine(model.hasCirclePage(wcID))
        return hasher.finalize()
    }

    private func footerVersion(_ circle: SharedPlanBoard.Circle, board: SharedPlanBoard) -> Int {
        let summary = boughtHere(circle, board: board)
        return summary.count &* 1_000_003 &+ summary.total
    }

    /// What you bought at this circle, and its total where prices are known.
    private func boughtHere(_ circle: SharedPlanBoard.Circle, board: SharedPlanBoard) -> (count: Int, total: Int) {
        guard let me = board.me else { return (0, 0) }
        var count = 0
        var total = 0
        for item in circle.items {
            let mine = item.wants.reduce(0) { $0 + ($1.buyer(me)?.boughtPart ?? 0) }
            count += mine
            total += mine * (item.price ?? 0)
        }
        return (count, total)
    }

    // MARK: Handlers

    private func handlers(circle: SharedPlanBoard.Circle, board: SharedPlanBoard) -> SharedPlanListHandlers {
        var handlers = SharedPlanItemHandlers.make(
            model: model,
            actions: actions,
            openItem: { openItem = $0 },
            openDecision: { decide = $0 }
        )
        let itemSelect = handlers.select
        handlers.select = { id in
            if id == "header" {
                if model.hasCirclePage(wcID) { openCirclePage(wcID) }
            } else if id == "add-item" {
                if let reason = model.disabledReason {
                    actions.explain(reason)
                } else {
                    addItem(wcID)
                }
            } else {
                itemSelect(id)
            }
        }
        handlers.custom = { id in
            switch id {
            case "header":
                AnyView(SharedPlanCircleHeader(model: model, wcID: wcID))
            case "header-sold-out":
                AnyView(SharedPlanCircleSoldOutRow(model: model, wcID: wcID, actions: actions))
            case "items-footer":
                AnyView(SharedPlanCircleFooter(model: model, wcID: wcID))
            case "notes":
                AnyView(SharedPlanNotesField(notes: notes, canEdit: model.disabledReason == nil, model: model, wcID: wcID))
            case "notes-footer":
                AnyView(SharedPlanNotesFooter(notes: notes))
            default:
                AnyView(EmptyView())
            }
        }
        return handlers
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if let circle, let board = model.board {
                Menu {
                    moreMenu(circle: circle, board: board)
                } label: {
                    Label {
                        Text("More", tableName: "SharedPlans", comment: "Menu button")
                    } icon: {
                        if #available(iOS 26, *) {
                            Image(systemName: "ellipsis")
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                .accessibilityIdentifier("shared-plan-circle-more")
            }
        }
    }

    @ViewBuilder
    private func moreMenu(circle: SharedPlanBoard.Circle, board: SharedPlanBoard) -> some View {
        let canEdit = model.disabledReason == nil && !circle.isCombining
        let name = model.circleName(wcID)
        // The circle page is the header itself (§5.4), so the menu does
        // not repeat it.
        if model.hasCirclePage(wcID) {
            Button { model.showOnMap(wcID) } label: {
                Label {
                    Text("Show on Map", tableName: "SharedPlans", comment: "Circle screen menu item: switch to the Map tab at this circle's space")
                } icon: {
                    Image(systemName: "map")
                }
            }
            Divider()
        }
        Button {
            actions.setEverythingSoldOut(circle, circleName: name, circle.soldOut == nil)
        } label: {
            if circle.soldOut == nil {
                Label {
                    Text("Everything Here Sold Out", tableName: "SharedPlans", comment: "Circle action")
                } icon: {
                    Image(systemName: "xmark.circle")
                }
            } else {
                Label {
                    Text("Available Again", tableName: "SharedPlans", comment: "Action: clear sold out")
                } icon: {
                    Image(systemName: "arrow.uturn.backward")
                }
            }
        }
        .disabled(!canEdit)
        if let me = board.me,
           circle.items.contains(where: { $0.wants.contains { ($0.buyer(me)?.unbought ?? 0) > 0 } })
        {
            Button(role: .destructive) {
                actions.cantGetHere(circle, circleName: name)
            } label: {
                Label {
                    Text("I Can't Get My Items Here", tableName: "SharedPlans", comment: "Circle menu item")
                } icon: {
                    Image(systemName: "bag.badge.minus")
                }
            }
            .disabled(!canEdit)
        }
        Divider()
        Button(role: .destructive) {
            removal = model.plan
        } label: {
            Label {
                Text("Remove from Plan…", tableName: "SharedPlans", comment: "Action on a person or a circle")
            } icon: {
                Image(systemName: "minus.circle")
            }
        }
        // Removing the circle would lose what was bought here.
        .disabled(!canEdit || circle.items.contains { $0.bought > 0 })
    }

    private func removeCircle(from plan: SharedPlan) {
        guard let key = circle?.key else { return }
        Task {
            do {
                try await model.store.removeCircle(key, from: plan.id)
                dismiss()
            } catch {
                AppToast.showError(
                    String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }

    private var removed: some View {
        ContentUnavailableView {
            Label {
                Text("This circle was removed from the plan", tableName: "SharedPlans", comment: "Circle screen after someone removed the circle")
            } icon: {
                Image(systemName: "minus.circle")
            }
        }
    }
}

private struct SharedPlanCircleSubtitle: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *), !text.isEmpty {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

// MARK: Header

/// The circle's cut, name, pen name, space, day and genre, and the way to
/// its catalog page (§5.4): when it has one, the header sits on a card row
/// with the system chevron, like Settings' account row, and a tap opens it.
struct SharedPlanCircleHeader: View {
    let model: SharedPlanPlanModel
    let wcID: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let catalog = model.catalog(wcID)
        let hasPage = model.hasCirclePage(wcID)
        HStack(alignment: hasPage ? .center : .top, spacing: 16) {
            if !dynamicTypeSize.isAccessibilitySize {
                SharedPlanCircleCut(image: model.directory.cuts[wcID], width: 88, height: 125, radius: 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: model.circleName(wcID))
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                if let pen = catalog?.penName {
                    Text(verbatim: pen)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let space = catalog?.space {
                    Text(verbatim: space)
                        .font(.headline.monospacedDigit())
                        .padding(.top, 4)
                }
                if let line = dayLine(catalog) {
                    Text(verbatim: line)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let genre = catalog?.genre {
                    Text(verbatim: genre)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // On the card the header keeps the card's insets, and the chevron
        // follows it; as a clear row it lines up with the section headers.
        .padding(.leading, hasPage ? Self.cardLeading(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) : 4)
        .padding(.trailing, hasPage ? 0 : 4)
        .padding(.top, hasPage ? 12 : 8)
        .padding(.bottom, hasPage ? 12 : 4)
        // With a page, the whole cell, chevron included, is one VoiceOver
        // button (`accessibilityLabel`); without one, its lines read in
        // order.
        .accessibilityElement(children: .contain)
    }

    /// What VoiceOver reads for the header cell that opens the circle page:
    /// its lines in order, then "Circle Page". The button trait says it
    /// opens something, so there is no hint.
    static func accessibilityLabel(model: SharedPlanPlanModel, wcID: Int) -> String {
        let header = SharedPlanCircleHeader(model: model, wcID: wcID)
        let catalog = model.catalog(wcID)
        let lines = [model.circleName(wcID), catalog?.penName, catalog?.space, header.dayLine(catalog), catalog?.genre]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return (lines + [String(
            localized: "Circle Page",
            table: "SharedPlans",
            comment: "The circle's catalog page: the Circle screen header's label and a circle row's menu item"
        )]).joined(separator: ", ")
    }

    /// Where the header starts on its card. The cut sits 12 pt in, close
    /// to the card's corner as Settings' account photo does. At
    /// accessibility sizes there is no cut, and the text starts at the
    /// card's text inset, with the sold-out line, Available Again and the
    /// separator under it, so the card has one left edge (§5.4).
    static func cardLeading(isAccessibilitySize: Bool) -> CGFloat {
        isAccessibilitySize ? SharedPlanCircleSoldOutRow.cardTextInset : 12
    }

    private func dayLine(_ catalog: SharedPlanCatalogCircle?) -> String? {
        guard let catalog, catalog.day > 0 else { return nil }
        var parts = [String(localized: "Day \(catalog.day)", table: "SharedPlans", comment: "An event day")]
        if let date = model.directory.dateText(day: catalog.day) { parts.append(date) }
        if catalog.isWall {
            parts.append(String(localized: "Wall", table: "SharedPlans", comment: "A circle on the hall's outer wall"))
        }
        return parts.joined(separator: SharedPlanText.separator)
    }
}

/// "Everything here sold out · Hina, 10:58" with Available Again: a row of
/// its own under the header, so the button is never part of the header's
/// tap (§5.4). At accessibility sizes the row drops its glyph, as the
/// header drops its cut, and Available Again sits under the line, so
/// neither breaks inside a word. Both start at the card's text inset,
/// where the header's text starts too.
struct SharedPlanCircleSoldOutRow: View {
    let model: SharedPlanPlanModel
    let wcID: Int
    let actions: SharedPlanActionCenter
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The glyph column, which grows with the text up to the accessibility
    /// sizes so the glyph never touches the line.
    @ScaledMetric(relativeTo: .body) private var glyphWidth = Self.baseGlyphWidth

    private static let baseGlyphWidth: CGFloat = 24
    /// The row's inset on the card: the glyph column's start, and at
    /// accessibility sizes the text's, where the header's text starts too.
    static let cardTextInset: CGFloat = 16
    private static let glyphSpacing: CGFloat = 12

    /// Where the line's text starts in the card, so the separator above
    /// the row starts there too.
    static func textInset(compatibleWith traits: UITraitCollection) -> CGFloat {
        if traits.preferredContentSizeCategory.isAccessibilityCategory { return cardTextInset }
        return cardTextInset
            + UIFontMetrics(forTextStyle: .body).scaledValue(for: baseGlyphWidth, compatibleWith: traits)
            + glyphSpacing
    }

    var body: some View {
        if let board = model.board, let circle = board.circle(wcID), let mark = circle.soldOut {
            let isInCard = model.hasCirclePage(wcID)
            let isStacked = dynamicTypeSize.isAccessibilitySize
            let line = Text(verbatim: soldOutLine(mark, board: board))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if isStacked {
                    VStack(alignment: .leading, spacing: 0) {
                        line.padding(.top, isInCard ? 10 : 4)
                        availableAgain(circle, isStacked: true)
                    }
                } else {
                    HStack(spacing: isInCard ? Self.glyphSpacing : 8) {
                        Image(systemName: "xmark.circle")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .frame(width: isInCard ? glyphWidth : nil)
                            .accessibilityHidden(true)
                        line.padding(.vertical, isInCard ? 10 : 4)
                        availableAgain(circle, isStacked: false)
                    }
                }
            }
            .padding(.horizontal, isInCard ? Self.cardTextInset : 4)
            .frame(minHeight: 44)
            .accessibilityElement(children: .contain)
        }
    }

    /// A text button whose touch target is 44 pt tall and whose title stays
    /// on one line: at its ideal width beside the line, and shrinking a
    /// little rather than breaking inside a word when it sits under it.
    private func availableAgain(_ circle: SharedPlanBoard.Circle, isStacked: Bool) -> some View {
        Button {
            actions.setEverythingSoldOut(circle, circleName: model.circleName(wcID), false)
        } label: {
            Text("Available Again", tableName: "SharedPlans", comment: "Action: clear sold out")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(isStacked ? 0.8 : 1)
                .fixedSize(horizontal: !isStacked, vertical: false)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(model.disabledReason != nil)
    }

    private func soldOutLine(_ mark: SharedPlanBoard.Mark, board: SharedPlanBoard) -> String {
        var line = String(localized: "Everything here sold out", table: "SharedPlans", comment: "Circle screen: the whole circle is sold out")
        var who: [String] = []
        if let reporter = mark.reporterUserID { who.append(SharedPlanText.name(reporter, in: board)) }
        if let date = mark.reportedAt { who.append(date.formatted(date: .omitted, time: .shortened)) }
        if !who.isEmpty { line += SharedPlanText.separator + who.joined(separator: ", ") }
        return line
    }
}

/// "You bought 1 here · ¥1,500", digits rolling (§5.4).
struct SharedPlanCircleFooter: View {
    let model: SharedPlanPlanModel
    let wcID: Int

    var body: some View {
        let (count, total) = bought()
        Group {
            if count == 0 {
                Text("You haven't bought anything here yet", tableName: "SharedPlans", comment: "Circle screen footer: you have bought nothing at this circle")
            } else if total > 0 {
                Text("You bought \(count) here · \(SharedPlanText.yen(total))", tableName: "SharedPlans", comment: "Circle screen footer: how many you bought here and what they cost")
            } else {
                Text("You bought \(count) here", tableName: "SharedPlans", comment: "Circle screen footer: how many you bought here")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .contentTransition(.numericText(value: Double(count)))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, -6)
    }

    private func bought() -> (Int, Int) {
        guard let board = model.board, let circle = board.circle(wcID), let me = board.me else { return (0, 0) }
        var count = 0
        var total = 0
        for item in circle.items {
            let mine = item.wants.reduce(0) { $0 + ($1.buyer(me)?.boughtPart ?? 0) }
            count += mine
            total += mine * (item.price ?? 0)
        }
        return (count, total)
    }
}

// MARK: Notes

/// The notes field. It reads and writes the notes model directly, so the
/// list never reconfigures the cell while you type.
struct SharedPlanNotesField: View {
    let notes: SharedPlanNotesModel?
    let canEdit: Bool
    let model: SharedPlanPlanModel
    let wcID: Int
    @FocusState private var isFocused: Bool
    @State private var editedBy: String?
    @State private var memoAtFocus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(
                text: Binding(
                    get: { notes?.text ?? model.board?.circle(wcID)?.memo ?? "" },
                    set: { notes?.edit($0) }
                ),
                axis: .vertical
            ) {
                Text("Cash only, line starts at the wall…", tableName: "SharedPlans", comment: "Placeholder of the notes field")
            }
            .lineLimit(3 ... 10)
            .focused($isFocused)
            .disabled(!canEdit || notes == nil)
            .accessibilityIdentifier("shared-plan-notes")
            if let editedBy {
                Text("\(editedBy) edited the notes", tableName: "SharedPlans", comment: "Under the notes field when a friend edits them while you type")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .onAppear {
            notes?.hasMarkedText = { Self.firstResponderHasMarkedText() }
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                memoAtFocus = model.board?.circle(wcID)?.memo
            } else {
                editedBy = nil
                if let notes { Task { await notes.commit() } }
            }
        }
        .onChange(of: model.board?.circle(wcID)?.memo) { _, memo in
            guard isFocused, memo != memoAtFocus,
                  let source = model.store.boardSources[model.planID],
                  let board = model.board
            else { return }
            let last = source.ledger.last { entry in
                entry.wcID == wcID && entry.actorUserID != board.me
                    && entry.type == .circleMemoSplice
            }
            editedBy = last.map { SharedPlanText.name($0.actorUserID, in: board) }
        }
    }

    /// Japanese input composes in marked text; saving waits for it.
    private static func firstResponderHasMarkedText() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) where window.isKeyWindow {
            if let input = window.firstResponderTextInput, input.markedTextRange != nil { return true }
        }
        return false
    }
}

private extension UIView {
    /// The focused text input under this view, if any.
    var firstResponderTextInput: (any UITextInput)? {
        if isFirstResponder, let input = self as? (any UITextInput) { return input }
        for subview in subviews {
            if let input = subview.firstResponderTextInput { return input }
        }
        return nil
    }
}

/// "Everyone in the plan can edit this.", or "Saving…" in the same line.
struct SharedPlanNotesFooter: View {
    let notes: SharedPlanNotesModel?

    var body: some View {
        Group {
            if let failure = notes?.failure {
                Text(verbatim: failure)
            } else if notes?.isSlowToSave == true {
                Text("Saving…", tableName: "SharedPlans", comment: "Sync text")
            } else {
                Text("Everyone in the plan can edit this.", tableName: "SharedPlans", comment: "Footer of the notes field")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, -6)
        .padding(.bottom, 24)
    }
}

/// What a pushed Circle screen opens on arrival.
enum SharedPlanCircleFocus: Hashable {
    case item(String)
    case decision(String)
}
