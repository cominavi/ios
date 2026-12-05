import SwiftUI

/// Groups inbox rows by day: "Today", "Yesterday", then dates.
enum InboxDaySections {
    struct Section<Item>: Identifiable {
        let day: Date
        let items: [Item]
        var id: Date { day }
    }

    static func sections<Item>(
        _ items: [Item],
        date: (Item) -> Date,
        calendar: Calendar = .current
    ) -> [Section<Item>] {
        var order: [Date] = []
        var byDay: [Date: [Item]] = [:]
        for item in items {
            let day = calendar.startOfDay(for: date(item))
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(item)
        }
        return order.sorted(by: >).map { Section(day: $0, items: byDay[$0] ?? []) }
    }

    static func title(for day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return String(localized: "Today", table: "Profile")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday)
        {
            return String(localized: "Yesterday", table: "Profile")
        }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

/// Which rows the Inbox's Unread filter shows. A row counts as read after a
/// second on screen, so a filter of what is unread now emptied itself while
/// the person looked at it. As in Mail, a row that was unread at any time
/// during this visit stays in Unread until the person leaves the Inbox.
struct InboxUnreadFilter: Equatable {
    private(set) var unreadThisVisit: Set<String> = []

    /// Rows that are unread now, noted each time the inbox changes.
    mutating func note(unread ids: Set<String>) {
        unreadThisVisit.formUnion(ids)
    }

    func shows(_ id: String, isUnread: Bool) -> Bool {
        isUnread || unreadThisVisit.contains(id)
    }
}

/// The plan activity inbox. A tap leaves Profile for the plan in Shared
/// Plans; a row counts as read after a second on screen.
struct NotificationInboxScreen: View {
    enum Filter: Hashable {
        case all
        case unread
    }

    let store: SharedPlanStore
    /// The open catalog, which names the circles of its own Comiket.
    let dataSource: CirclemsDataSource?
    let onOpenPlan: (String) -> Void
    @State private var model = SharedPlanNotificationInboxModel()
    @State private var filter = Filter.all
    @State private var unreadFilter = InboxUnreadFilter()
    @State private var circles: [Int: InboxRowPresentation.Circle] = [:]
    /// Plans whose members were asked for, so each is asked once.
    @State private var memberRequests: Set<String> = []

    private var items: [SharedPlanNotificationDisplayItem] {
        let all = model.displayItems
        guard filter == .unread else { return all }
        return all.filter { unreadFilter.shows($0.id, isUnread: isUnread($0)) }
    }

    /// Unread and not yet being marked read.
    private func isUnread(_ item: SharedPlanNotificationDisplayItem) -> Bool {
        item.notifications.contains { $0.readAt == nil && !model.pendingReadIDs.contains($0.id) }
    }

    private var unreadIDs: Set<String> {
        Set(model.displayItems.filter(isUnread).map(\.id))
    }

    var body: some View {
        List {
            if let issue = model.issueMessage, !model.notifications.isEmpty {
                Section {
                    Label {
                        Text(issue).font(.footnote)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            ForEach(InboxDaySections.sections(items, date: { $0.primary.createdAt })) { section in
                Section {
                    ForEach(section.items) { item in
                        InboxRow(
                            item: item,
                            presentation: presentation(of: item)
                        ) {
                            onOpenPlan(item.primary.planID)
                        }
                        .task(id: item.id) {
                            guard item.isUnread else { return }
                            try? await Task.sleep(for: .seconds(1))
                            guard !Task.isCancelled else { return }
                            await model.markSeen(item, using: store)
                        }
                    }
                } header: {
                    Text(InboxDaySections.title(for: section.day))
                }
            }
            if model.canLoadMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowSeparator(.hidden)
                .task { await model.loadMore(using: store) }
            }
        }
        .listStyle(.plain)
        .overlay { emptyState }
        .navigationTitle(Text("Inbox", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(selection: $filter) {
                        Text("All", tableName: "Profile").tag(Filter.all)
                        Text("Unread", tableName: "Profile").tag(Filter.unread)
                    } label: {
                        Text("Show", tableName: "Profile")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .accessibilityLabel(Text("Show", tableName: "Profile"))
                }
            }
        }
        .refreshable { await model.refresh(using: store) }
        .task { await model.load(using: store) }
        .onChange(of: unreadIDs, initial: true) { _, ids in
            unreadFilter.note(unread: ids)
        }
        // Names of the people and circles the rows mention. Each plan's
        // members load in a task of their own: a task tied to the set of
        // plans was cancelled mid-request whenever another page of
        // notifications added a plan.
        .onChange(of: Set(model.notifications.map(\.planID)), initial: true) { _, planIDs in
            for planID in planIDs.subtracting(memberRequests) where store.membersByPlanID[planID] == nil {
                memberRequests.insert(planID)
                Task { try? await store.refreshMembers(planID: planID) }
            }
        }
        .task(id: circleLookupKey) { await loadCircles() }
    }

    private func presentation(of item: SharedPlanNotificationDisplayItem) -> InboxRowPresentation {
        let planID = item.primary.planID
        let members = store.membersByPlanID[planID] ?? []
        return InboxRowPresentation.make(
            item: item,
            planName: model.planNames[planID],
            memberName: { userID in members.first { $0.userID == userID }?.displayName },
            signedInUserID: AppData.profileStore.profile?.id,
            circle: circleID(of: item).flatMap { circles[$0] }
        )
    }

    /// The circle a row is about, when its plan is for the open catalog's
    /// Comiket.
    private func circleID(of item: SharedPlanNotificationDisplayItem) -> Int? {
        guard let eventNumber = dataSource?.loadedComiketNumber,
              model.planComiketNumbers[item.primary.planID] == eventNumber
        else { return nil }
        for notification in item.notifications {
            if case .operation(let payload) = notification.payload,
               let raw = payload.payload["wcID"]?.integerValue,
               let id = Int(exactly: raw)
            {
                return id
            }
        }
        return nil
    }

    private var circleLookupKey: Set<Int> {
        Set(model.displayItems.compactMap(circleID(of:)))
    }

    private func loadCircles() async {
        guard let dataSource, let comiket = dataSource.comiket as Comiket? else { return }
        for id in circleLookupKey where circles[id] == nil {
            guard let circle = await dataSource.getCircle(publicCircleID: id) else { continue }
            let block = circle.blockId.flatMap { blockID in
                comiket.blocks.first { $0.externalBlockId == blockID }?.name
            }
            var place: String?
            if let block, let number = circle.spaceNo {
                let space = ComiketSpaceAddress.spaceCode(
                    blockName: block,
                    spaceNumber: number,
                    subspace: circle.spaceNoSub,
                    isCombinedAB: false
                )
                place = circle.day.map { String(localized: "Day \($0) \(space)", table: "Profile") } ?? space
            }
            circles[id] = InboxRowPresentation.Circle(
                name: circle.circleName?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? String(localized: "Unnamed circle", table: "Profile"),
                place: place
            )
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if items.isEmpty, !model.isRefreshing {
            if model.notifications.isEmpty, model.issueMessage != nil {
                ContentUnavailableView {
                    Label {
                        Text("Couldn't load your inbox", tableName: "Profile")
                    } icon: {
                        Image(systemName: "tray")
                    }
                } actions: {
                    Button {
                        Task { await model.refresh(using: store) }
                    } label: {
                        Text("Try Again", tableName: "Profile")
                    }
                }
            } else if filter == .unread, !model.notifications.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No unread notifications", tableName: "Profile")
                    } icon: {
                        Image(systemName: "tray")
                    }
                }
            } else {
                ContentUnavailableView {
                    Label {
                        Text("No notifications yet", tableName: "Profile")
                    } icon: {
                        Image(systemName: "tray")
                    }
                } description: {
                    Text("When friends change a plan you're in, it shows up here.", tableName: "Profile")
                }
            }
        }
    }
}

/// Who did what, with the time trailing as in Mail; where, under it. At
/// accessibility sizes the row is one column, so the headline and the place
/// run the full width and are never cut; the time and the arrow go under
/// them.
private struct InboxRow: View {
    let item: SharedPlanNotificationDisplayItem
    let presentation: InboxRowPresentation
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.iconToText) {
                Circle()
                    .fill(item.isUnread ? Color.accentColor : Color.clear)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        styledHeadline
                        Text(presentation.location)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
                            time
                            arrow
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                            styledHeadline
                                .frame(maxWidth: .infinity, alignment: .leading)
                            time
                                .fixedSize()
                        }
                        Text(presentation.location)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    arrow
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(item.isUnread
            ? Text("Unread", tableName: "Profile")
            : Text(verbatim: ""))
    }

    private var styledHeadline: some View {
        headline
            .font(.body.weight(item.isUnread ? .semibold : .regular))
            .foregroundStyle(.primary)
            .accessibilityLabel(Text(presentation.headline))
    }

    private var time: some View {
        Text(item.primary.createdAt, format: .dateTime.hour().minute())
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    /// The headline, led by a warning sign for a conflict. The sign is the
    /// first glyph of the text, so a second line and the place line under
    /// it start at the same edge as every other row; in a column of its own
    /// it pushed the headline in and left the place line under the sign.
    private var headline: Text {
        let text = Text(presentation.headline)
        guard presentation.isConflict else { return text }
        // Built in code, so the "%@ %@" key never enters a string catalog;
        // the no-break space keeps the sign with the first word.
        var interpolation = LocalizedStringKey.StringInterpolation(literalCapacity: 1, interpolationCount: 2)
        interpolation.appendInterpolation(Text(Image(systemName: "exclamationmark.triangle.fill")).foregroundStyle(.orange))
        interpolation.appendLiteral("\u{00A0}")
        interpolation.appendInterpolation(text)
        return Text(LocalizedStringKey(stringInterpolation: interpolation))
    }
}
