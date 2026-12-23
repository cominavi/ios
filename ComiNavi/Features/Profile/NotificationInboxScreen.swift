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

/// Which rows the Inbox's Unread filter shows, and which rows keep their
/// unread dot. Every row counts as read as soon as the Inbox opens, so a
/// filter of what is unread now would be empty. As in Mail, a row that was
/// unread at any time during this visit stays in Unread, with its dot, until
/// the person leaves the Inbox.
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

/// The plan activity inbox. A tap leaves Profile for the row's event in
/// its plan in Shared Plans. Opening the Inbox marks every loaded row read at once; the rows
/// that were new keep their dot until the person leaves.
struct NotificationInboxScreen: View {
    enum Filter: Hashable {
        case all
        case unread
    }

    let store: SharedPlanStore
    /// The open catalog, which names the circles of its own Comiket.
    let dataSource: CirclemsDataSource?
    let onOpenEvent: (_ planID: String, _ eventID: String) -> Void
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
                            isNew: unreadFilter.shows(item.id, isUnread: isUnread(item)),
                            actor: actor(of: item),
                            presentation: presentation(of: item)
                        ) {
                            onOpenEvent(item.primary.planID, item.primary.id)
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
            // Note the rows first, so they keep their dot, then mark them
            // read: the Profile count clears at once (owner feedback
            // 2026-12-18, W7.10). Rows from a later page or a new arrival
            // come through here too.
            unreadFilter.note(unread: ids)
            guard !ids.isEmpty else { return }
            Task { await model.markAllSeen(using: store) }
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
            circle: circleID(of: item).flatMap { circles[$0] },
            purchases: InboxRowPresentation.Purchase.index(model.notifications.filter { $0.planID == planID })
        )
    }

    /// The person who made the change, with the face and colour the plan
    /// gives them.
    private func actor(of item: SharedPlanNotificationDisplayItem) -> InboxRow.Actor {
        switch item.primary.payload {
        case .operation(let operation):
            let planID = item.primary.planID
            let identities = SharedPlanBoard.Member.identities(of: store.membersByPlanID[planID] ?? [])
            return .person(identities[operation.actorUserID])
        case .conflict:
            return .conflict
        default:
            return .plan
        }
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
    /// What leads the row.
    enum Actor {
        /// The person who made the change. A member the plan no longer lists
        /// has no face data and shows the neutral "?" face.
        case person(SharedPlanBoard.Member?)
        /// A conflict, which no one person made.
        case conflict
        /// Activity of a kind this version does not know.
        case plan
    }

    let item: SharedPlanNotificationDisplayItem
    /// Unread when the Inbox opened, or when it arrived during this visit.
    let isNew: Bool
    let actor: Actor
    let presentation: InboxRowPresentation
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var faceSize: CGFloat = 32

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: Spacing.iconToText) {
                // The face of the person who did it, as in Messages, with the
                // unread dot on its corner (owner feedback 2026-12-18, W7.11).
                leading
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
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.iconToText) {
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
            }
            // The separator starts under the text, as in Messages. Without
            // this a face's monogram letter set where it started.
            .alignmentGuide(.listRowSeparatorLeading) { _ in
                min(faceSize, 44) + Spacing.iconToText
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isNew
            ? Text("Unread", tableName: "Profile")
            : Text(verbatim: ""))
    }

    private var leading: some View {
        let size = min(faceSize, 44)
        return Group {
            switch actor {
            case .person(let member):
                SharedPlanFace(member: member, size: size)
            case .conflict:
                glyphFace("exclamationmark.triangle.fill", color: .orange, size: size)
            case .plan:
                glyphFace("list.bullet", color: .secondary, size: size)
            }
        }
        .overlay(alignment: .topLeading) {
            if isNew {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 10, height: 10)
                    .padding(2)
                    .background(Color(uiColor: .systemBackground), in: .circle)
                    .offset(x: -3, y: -3)
            }
        }
        .accessibilityHidden(true)
    }

    private var styledHeadline: some View {
        headline
            .font(.body.weight(isNew ? .semibold : .regular))
            .foregroundStyle(.primary)
            .accessibilityLabel(Text(presentation.headline))
            .koreanWordWrap()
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

    /// A face-sized circle with a glyph, for a row no person made.
    private func glyphFace(_ systemName: String, color: Color, size: CGFloat) -> some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(color)
            .padding(size * 0.26)
            .frame(width: size, height: size)
            .background(Color(uiColor: .secondarySystemFill), in: .circle)
    }

    /// The headline. A conflict's warning sign leads the row in place of a
    /// face, so the text itself carries no sign.
    private var headline: Text {
        Text(presentation.headline)
    }
}
