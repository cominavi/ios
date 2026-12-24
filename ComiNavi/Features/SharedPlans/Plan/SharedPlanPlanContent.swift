import Foundation

/// Which rows a lens keeps showing after they stop matching it (design
/// §7.4): a row you just claimed in Needs a Buyer stays where it was, at
/// full strength, until you change lens or leave the screen.
final class SharedPlanLensMemory {
    private var lens: SharedPlanBoard.Lens?
    private var shown: Set<String> = []

    func reset() {
        lens = nil
        shown = []
    }

    /// The rows to show: those matching the lens now, and those shown since
    /// the lens was chosen.
    func rows(matching: Set<String>, lens: SharedPlanBoard.Lens) -> Set<String> {
        if self.lens != lens {
            self.lens = lens
            shown = []
        }
        shown.formUnion(matching)
        return shown
    }
}

/// The notices and the You section, decided when the screen appears and
/// never while you look at it (§5.2.4).
struct SharedPlanPlanNotices: Equatable {
    enum Notice: String, Equatable {
        case unsent
        case decide
        case cantEdit
        case otherComiket
        case invite
        /// After the plan's last event day, while you owe or are owed.
        case owes
    }

    var notices: [Notice] = []
    var showsYourWants = false
    /// Someone changed the plan in the last 24 hours (§5.2.4).
    var showsLatestActivity = false

    /// Puts the unsent row in or takes it out as the store says, without
    /// the board: it goes the moment nothing is unsent (§5.19), even while
    /// a fresh sync session waits for the member list. Can't Edit gives
    /// way to it, as in the full decision.
    mutating func follow(hasUnsentChanges: Bool) {
        if hasUnsentChanges {
            notices.removeAll { $0 == .cantEdit }
            if !notices.contains(.unsent) { notices.insert(.unsent, at: 0) }
        } else {
            notices.removeAll { $0 == .unsent }
        }
    }

    /// The first sync arrived on a board that could not wait for it, so the
    /// first decision knew too little. What the plan really has comes in
    /// now. Can't Edit stays where it was: it says "You can edit now".
    mutating func complete(with decided: SharedPlanPlanNotices) {
        var completed = decided
        if notices.contains(.cantEdit), !completed.notices.contains(.cantEdit) {
            let place = completed.notices.lastIndex { $0 == .unsent || $0 == .decide }.map { $0 + 1 } ?? 0
            completed.notices.insert(.cantEdit, at: place)
        }
        self = completed
    }
}

/// Builds the Plan screen's rows.
@MainActor
struct SharedPlanPlanContentBuilder {
    let model: SharedPlanPlanModel
    let board: SharedPlanBoard
    let lens: SharedPlanBoard.Lens
    let notices: SharedPlanPlanNotices
    let memory: SharedPlanLensMemory

    static func notices(model: SharedPlanPlanModel, board: SharedPlanBoard) -> SharedPlanPlanNotices {
        var result = SharedPlanPlanNotices()
        let store = model.store
        if store.documentSnapshots[model.planID]?.syncIssue != nil
            || store.localEditLimit(planID: model.planID) != nil
        {
            result.notices.append(.unsent)
        }
        if !model.openDecisions.isEmpty { result.notices.append(.decide) }
        if model.disabledReason != nil, !result.notices.contains(.unsent) {
            result.notices.append(.cantEdit)
        }
        if model.otherComiket != nil { result.notices.append(.otherComiket) }
        if model.directory.isPastLastDay(),
           SharedPlanOwesScreen.total(for: board.me, in: SharedPlanSettlement.make(board: board)) != nil
        {
            result.notices.append(.owes)
        }
        result.showsLatestActivity = SharedPlanActivityFeed.latest(model: model) != nil
        if let me = board.me {
            result.showsYourWants = board.circles.contains { circle in
                circle.items.contains { $0.wants.contains { $0.requesterUserID == me } }
            }
        }
        return result
    }

    func content() -> SharedPlanListContent {
        var sections: [SharedPlanListContent.Section] = []
        let context = model.context

        // 1. Notices. Invite follows the member list as it is: a new
        // plan's list arrives after the screen appears, and the row goes
        // once someone joins.
        var shownNotices = notices.notices
        if board.members.values.filter(\.isActive).count == 1, model.plan?.lifecycle == .active {
            shownNotices.append(.invite)
        }
        let noticeRows = shownNotices.compactMap(noticeRow)
        if !noticeRows.isEmpty {
            sections.append(.init(id: "notices", kind: .card, rows: noticeRows))
        }
        // 2. You: your wants and the latest activity.
        var youRows: [SharedPlanListContent.Row] = []
        if notices.showsYourWants, let row = yourWantsRow() { youRows.append(row) }
        if notices.showsLatestActivity, let latest = SharedPlanActivityFeed.latest(model: model) {
            var hasher = Hasher()
            hasher.combine(latest)
            hasher.combine(model.directory.circles.count)
            youRows.append(.init(
                id: "you:activity",
                content: .custom(id: "you:activity", version: hasher.finalize()),
                isNavigable: true
            ))
        }
        if !youRows.isEmpty {
            sections.append(.init(id: "you", kind: .card, rows: youRows))
        }

        // 3. Days, halls and circles, in walking order.
        let matching = Set(board.circles.flatMap { circle in
            circle.items(in: lens).map { SharedPlanBoardRows.itemID(wcID: circle.key.wcID, hash: $0.hash) }
        })
        let shownItems = memory.rows(matching: matching, lens: lens)
        struct CircleBlock {
            let circle: SharedPlanBoard.Circle
            let items: [SharedPlanBoard.Item]
        }
        var blocks: [CircleBlock] = []
        for circle in board.circles {
            let items = circle.items.filter {
                shownItems.contains(SharedPlanBoardRows.itemID(wcID: circle.key.wcID, hash: $0.hash))
            }
            if lens == .all || !items.isEmpty {
                blocks.append(CircleBlock(circle: circle, items: items))
            }
        }

        let today = model.directory.today()
        var days: [Int] = []
        for block in blocks {
            let day = block.circle.place?.day ?? 0
            if !days.contains(day) { days.append(day) }
        }
        if let today, days.contains(today) {
            days = [today] + days.filter { $0 > today } + days.filter { $0 < today && $0 != 0 } + days.filter { $0 == 0 }
        }

        for day in days {
            let dayBlocks = blocks.filter { ($0.circle.place?.day ?? 0) == day }
            if day > 0 {
                let items = dayBlocks.flatMap(\.items)
                let counts = SharedPlanBoardRows.boughtCount(items)
                sections.append(.init(id: "day:\(day)", kind: .header, rows: [.init(
                    id: "day:\(day)",
                    content: .dayHeader(
                        title: dayTitle(day, isToday: day == today),
                        subtitle: daySubtitle(circles: dayBlocks.count, bought: counts.bought, total: counts.total)
                    ),
                    isNavigable: false
                )]))
            }
            var hall: SharedPlanCatalogCircle.Hall?
            for block in dayBlocks {
                let wcID = block.circle.key.wcID
                if let blockHall = model.catalog(wcID)?.hall, blockHall != hall {
                    hall = blockHall
                    sections.append(.init(id: "hall:\(day):\(blockHall.order)", kind: .header, rows: [.init(
                        id: "hall:\(day):\(blockHall.order)",
                        content: .hallHeader(blockHall.title),
                        isNavigable: false
                    )]))
                }
                sections.append(circleSection(block.circle, items: block.items, context: context))
            }
        }
        return SharedPlanListContent(sections: sections)
    }

    // MARK: Rows

    private func circleSection(
        _ circle: SharedPlanBoard.Circle,
        items: [SharedPlanBoard.Item],
        context: SharedPlanBoardRows.Context
    ) -> SharedPlanListContent.Section {
        let wcID = circle.key.wcID
        var rows: [SharedPlanListContent.Row] = [.init(
            id: "circle:\(wcID)",
            content: .circle(circleRow(circle, shown: lens == .all ? circle.items.count : items.count)),
            isNavigable: true
        )]
        for item in items {
            let data = lens == .toBuy
                ? SharedPlanBoardRows.errandRow(item, in: circle, board: board, context: context)
                : SharedPlanBoardRows.itemRow(item, in: circle, board: board, context: context)
            rows.append(.init(id: data.id, content: .item(data), isNavigable: false))
        }
        if lens == .all, circle.items.isEmpty {
            // In a plan you can't edit, such as an archived one, the row
            // only says that nothing is wanted.
            rows.append(.init(
                id: context.canEdit ? "empty:\(wcID)" : "nothing:\(wcID)",
                content: .line(context.canEdit
                    ? SharedPlanLineRowData(
                        symbol: "plus",
                        text: String(localized: "Nothing wanted yet · Add an Item", table: "SharedPlans", comment: "Row of a circle with no items; opens Add an Item"),
                        isAccent: true,
                        isSecondary: false
                    )
                    : SharedPlanLineRowData(
                        symbol: nil,
                        text: String(localized: "Nothing wanted yet", table: "SharedPlans", comment: "Person page with no wants"),
                        isAccent: false,
                        isSecondary: true
                    )),
                isNavigable: false
            ))
        }
        if lens == .toBuy {
            let others = circle.items.count - items.count
            if others > 0 {
                rows.append(.init(
                    id: "more:\(wcID)",
                    content: .line(SharedPlanLineRowData(
                        symbol: nil,
                        text: String(localized: "Also wanted here: \(others) more", table: "SharedPlans", comment: "Last row of a circle in To Buy; opens the circle"),
                        isAccent: false,
                        isSecondary: true
                    )),
                    isNavigable: true
                ))
            }
        }
        return .init(id: "circle:\(wcID)", kind: .card, rows: rows)
    }

    /// The circle row counts the items the lens shows under it, as the day
    /// header does (§5.2.5, §5.2.6).
    private func circleRow(_ circle: SharedPlanBoard.Circle, shown: Int) -> SharedPlanCircleRowData {
        let wcID = circle.key.wcID
        let catalog = model.catalog(wcID)
        let name = model.circleName(wcID)
        let detail = SharedPlanBoardRows.circleDetail(catalog, otherComiket: model.otherComiket)
        let count = String(localized: "\(shown) items", table: "SharedPlans", comment: "VoiceOver: a number of items")
        let label = [name, detail, count].filter { !$0.isEmpty }.joined(separator: ", ")
        return SharedPlanCircleRowData(
            wcID: wcID,
            name: name,
            detail: detail,
            isSoldOut: circle.soldOut != nil,
            itemCount: shown,
            hasCut: model.directory.cuts[wcID] != nil,
            accessibilityLabel: label
        )
    }

    /// A notice decided on appear stays until the next decision, so no row
    /// below it moves while you look (§5.2.4, §7.4). When its cause clears
    /// in the meantime, the row says so in place; a settled decide or
    /// can't-edit row opens nothing.
    private func noticeRow(_ notice: SharedPlanPlanNotices.Notice) -> SharedPlanListContent.Row? {
        let data: SharedPlanNoticeRowData
        var isSettled = false
        switch notice {
        case .unsent:
            data = SharedPlanNoticeRowData(
                symbol: "exclamationmark.icloud",
                tone: .warning,
                text: String(localized: "Some changes didn't reach your friends", table: "SharedPlans", comment: "Sync text"),
                buttonTitle: nil
            )
        case .decide:
            let count = model.openDecisions.count
            if count > 0 {
                data = SharedPlanNoticeRowData(
                    symbol: "exclamationmark.triangle.fill",
                    tone: .decision,
                    text: String(localized: "\(count) items need your choice", table: "SharedPlans", comment: "Notice row: open decisions"),
                    buttonTitle: nil
                )
            } else {
                isSettled = true
                data = SharedPlanNoticeRowData(
                    symbol: "checkmark.circle",
                    tone: .neutral,
                    text: String(localized: "Nothing left to choose", table: "SharedPlans", comment: "Notice row once every open decision was answered while the screen is open"),
                    buttonTitle: nil
                )
            }
        case .cantEdit:
            if let reason = model.disabledReason {
                let canReopen = model.plan.map { $0.lifecycle == .archived && $0.role == .owner } ?? false
                data = SharedPlanNoticeRowData(
                    symbol: canReopen ? "archivebox" : "pencil.slash",
                    tone: .neutral,
                    text: reason,
                    buttonTitle: canReopen
                        ? String(localized: "Reopen", table: "SharedPlans", comment: "Button: make an archived plan editable again")
                        : nil
                )
            } else {
                isSettled = true
                data = SharedPlanNoticeRowData(
                    symbol: "pencil",
                    tone: .neutral,
                    text: String(localized: "You can edit now", table: "SharedPlans", comment: "Notice row once editing turns on while the screen is open, for example after the first sync"),
                    buttonTitle: nil
                )
            }
        case .otherComiket:
            guard let other = model.otherComiket else { return nil }
            data = SharedPlanNoticeRowData(
                symbol: "books.vertical",
                tone: .neutral,
                text: String(localized: "This plan is for C\(other). Open the C\(other) catalog to see circle names and spaces.", table: "SharedPlans", comment: "Notice row when the plan's catalog is not open"),
                buttonTitle: nil
            )
        case .invite:
            data = SharedPlanNoticeRowData(
                symbol: "person.badge.plus",
                tone: .neutral,
                text: String(localized: "Invite friends to this plan", table: "SharedPlans", comment: "Notice row while you are the only member"),
                buttonTitle: nil
            )
        case .owes:
            // Once you owe and are owed nothing, the row says so and still
            // opens Who Owes Whom, where others' debts may remain.
            let total = SharedPlanOwesScreen.total(for: board.me, in: SharedPlanSettlement.make(board: board))
                ?? String(localized: "Nothing for you to settle", table: "SharedPlans", comment: "Who owes whom notice row once you owe and are owed nothing; follows the row's title")
            data = SharedPlanNoticeRowData(
                symbol: "yensign.circle",
                tone: .neutral,
                text: String(localized: "Who owes whom", table: "SharedPlans", comment: "Notice row after the event; followed by what you owe") + SharedPlanText.separator + total,
                buttonTitle: nil
            )
        }
        let navigable = !isSettled && (notice == .decide || notice == .invite || notice == .unsent || notice == .owes)
        return .init(id: "notice:\(notice.rawValue)", content: .notice(data), isNavigable: navigable)
    }

    private func yourWantsRow() -> SharedPlanListContent.Row? {
        guard let me = board.me else { return nil }
        var wanted = 0
        var bought = 0
        for circle in board.circles {
            for item in circle.items where item.wants.contains(where: { $0.requesterUserID == me }) {
                wanted += 1
                let mine = item.wants.filter { $0.requesterUserID == me }
                if mine.allSatisfy({ $0.remaining == 0 }) { bought += 1 }
            }
        }
        let text = String(localized: "Your wants · \(bought) of \(wanted) bought", table: "SharedPlans", comment: "Plan screen row that opens your wants; the arguments are how many of the items you want are bought, then how many you want")
        return .init(
            id: "you:wants",
            content: .line(SharedPlanLineRowData(symbol: "heart", text: text, isAccent: false, isSecondary: false)),
            isNavigable: true
        )
    }

    private func dayTitle(_ day: Int, isToday: Bool) -> String {
        if isToday {
            return String(localized: "Today · Day \(day)", table: "SharedPlans", comment: "Day header on the event day itself")
        }
        let dayText = String(localized: "Day \(day)", table: "SharedPlans", comment: "An event day")
        guard let date = model.directory.dateText(day: day) else { return dayText }
        return dayText + SharedPlanText.separator + date
    }

    private func daySubtitle(circles: Int, bought: Int, total: Int) -> String {
        String(localized: "\(circles) circles", table: "SharedPlans", comment: "Day header: how many circles")
            + SharedPlanText.separator
            + String(localized: "\(bought) of \(total) bought", table: "SharedPlans", comment: "Day header: how many items are bought")
    }
}
