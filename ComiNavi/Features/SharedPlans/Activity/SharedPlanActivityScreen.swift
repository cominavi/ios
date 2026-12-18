import SwiftUI

/// Activity (design §5.17): the inbox filtered to this plan and grouped, by
/// day. A line opens its circle, its item, or its question; it counts as
/// read after a second on screen.
struct SharedPlanActivityScreen: View {
    let model: SharedPlanPlanModel

    private var store: SharedPlanStore { model.store }

    var body: some View {
        let groups = SharedPlanActivityFeed.groups(model: model)
        List {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No activity yet", tableName: "SharedPlans", comment: "Activity with nothing in it")
                    } icon: {
                        Image(systemName: "clock")
                    }
                } description: {
                    Text("What friends change in the plan shows up here.", tableName: "SharedPlans", comment: "Activity with nothing in it")
                }
                .listRowBackground(Color.clear)
            }
            ForEach(SharedPlanActivityFeed.days(groups), id: \.day) { section in
                Section {
                    ForEach(section.groups) { group in
                        if let board = model.board {
                            NavigationLink(value: route(group, board: board)) {
                                SharedPlanActivityRow(group: group, model: model, board: board)
                            }
                            .task(id: group.id) { await markRead(group) }
                        }
                    }
                } header: {
                    Text(verbatim: SharedPlanActivityText.dayTitle(section.day))
                }
            }
            if store.notificationNextCursor != nil, !groups.isEmpty {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .task { try? await store.loadMoreNotifications(limit: 50) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Activity", tableName: "SharedPlans", comment: "Screen and row title: what people changed in the plan"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SharedPlanActivitySubtitle(text: model.plan?.name ?? ""))
        .refreshable { try? await store.refreshNotifications(limit: 50) }
        .task { try? await store.refreshNotifications(limit: 50) }
        .accessibilityIdentifier("shared-plan-activity")
    }

    private func route(_ group: SharedPlanActivity.Group, board: SharedPlanBoard) -> SharedPlansRoute {
        SharedPlanActivityFeed.route(group.target, planID: model.planID, board: board)
            ?? .circle(planID: model.planID, wcID: group.wcIDs.first ?? 0)
    }

    private func markRead(_ group: SharedPlanActivity.Group) async {
        guard group.isUnread else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        for id in group.unreadIDs {
            try? await store.markNotificationRead(id: id)
        }
        await store.drainNotificationReadOutbox()
    }
}

/// Reads a plan's activity from the store, for the Activity screen and the
/// Plan screen's latest-activity row.
@MainActor
enum SharedPlanActivityFeed {
    static func groups(model: SharedPlanPlanModel) -> [SharedPlanActivity.Group] {
        let store = model.store
        let events = SharedPlanActivity.events(
            store.notifications,
            planID: model.planID,
            ledger: store.boardSources[model.planID]?.ledger ?? [],
            me: model.me,
            openConflictIDs: Set(model.board?.decisions.compactMap { $0.conflict?.conflictID } ?? []),
            pendingReadIDs: store.pendingNotificationReadIDs
        )
        return SharedPlanActivity.groups(events)
    }

    /// The newest line from the last 24 hours, if any. Open questions are
    /// left to the "things to decide" notice above it.
    static func latest(model: SharedPlanPlanModel, now: Date = .now) -> SharedPlanActivity.Group? {
        guard let first = groups(model: model).first(where: { $0.family != .needsDecision }),
              now.timeIntervalSince(first.date) < 24 * 60 * 60
        else { return nil }
        return first
    }

    struct Day {
        let day: Date
        let groups: [SharedPlanActivity.Group]
    }

    static func days(_ groups: [SharedPlanActivity.Group], calendar: Calendar = .current) -> [Day] {
        var result: [Day] = []
        for group in groups {
            let day = calendar.startOfDay(for: group.date)
            if let last = result.last, last.day == day {
                result[result.count - 1] = Day(day: day, groups: last.groups + [group])
            } else {
                result.append(Day(day: day, groups: [group]))
            }
        }
        return result
    }

    /// Where a line or a notification opens: the Circle screen, with the
    /// item sheet or the Decide sheet on top when it is about one of them.
    static func route(
        _ target: SharedPlanActivity.Target?,
        planID: String,
        board: SharedPlanBoard
    ) -> SharedPlansRoute? {
        guard let target, board.circle(target.wcID) != nil else { return nil }
        switch target {
        case let .circle(wcID):
            return .circle(planID: planID, wcID: wcID)
        case let .item(wcID, needIDs):
            let items = board.circle(wcID)?.items.filter { item in
                item.wants.contains { needIDs.contains($0.needID) }
            } ?? []
            guard items.count == 1, let item = items.first else {
                return .circle(planID: planID, wcID: wcID)
            }
            return .circleFocus(planID: planID, wcID: wcID, focus: .item(item.hash))
        case let .decision(wcID, conflictID):
            guard let decision = board.decisions.first(where: { $0.conflict?.conflictID == conflictID }) else {
                return .circle(planID: planID, wcID: wcID)
            }
            return .circleFocus(planID: planID, wcID: wcID, focus: .decision(decision.id))
        }
    }
}

/// One Activity line: the person's face, what they did, where, and when.
struct SharedPlanActivityRow: View {
    let group: SharedPlanActivity.Group
    let model: SharedPlanPlanModel
    let board: SharedPlanBoard
    /// Up to two lines, for the Plan screen's latest-activity row.
    var isCompact = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let sentence = SharedPlanActivityText.sentence(group, board: board, circleName: model.circleName)
        // At accessibility sizes the time moves under the text, so the
        // sentence keeps the width and wraps instead of truncating.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        // Compact, the face centres on the glyph column of the rows around
        // it and the text starts where theirs does.
        HStack(alignment: isCompact && !isStacked ? .center : .top, spacing: isCompact ? 10 : 12) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                // The sentence is one Text, so it wraps as one.
                Text(SharedPlanActivityText.styled(sentence))
                    .font(.subheadline)
                    .koreanWordWrap()
                    .foregroundStyle(.primary)
                    .lineLimit(isCompact && !isStacked ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                // Compact, the place is the circle alone, on its own line,
                // so a long name never breaks into the sentence (§5.2.4).
                let place = SharedPlanActivityText.place(
                    group,
                    circleName: model.circleName,
                    space: { isCompact ? nil : model.catalog($0)?.space }
                )
                if !place.isEmpty {
                    Text(verbatim: place)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(isCompact ? 1 : 2)
                }
                if isStacked {
                    HStack(spacing: 8) {
                        time
                        if showsForYou { forYou }
                    }
                }
            }
            // Separators start under the text, past the face or glyph.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            // The sentence takes the width the time leaves. Without this the
            // spacer takes half of it, and a short line breaks inside an item
            // name: "グッズセッ / ト" (cominavi/cominavi#110).
            .layoutPriority(1)
            if !isStacked {
                Spacer(minLength: 8)
                // "For you" sits under the time, off the sentence and the
                // place, so neither line is split by it.
                VStack(alignment: .trailing, spacing: 6) {
                    time
                    if showsForYou { forYou }
                }
                // The sentence has the priority; the time keeps its own width.
                .fixedSize()
            }
        }
        .padding(.vertical, isCompact ? 8 : 2)
        .padding(.leading, isCompact ? 12 : 0)
        .padding(.trailing, isCompact ? 4 : 0)
        .frame(minHeight: isCompact ? 44 : nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCompact ? .isButton : [])
    }

    private var showsForYou: Bool { group.isForYou && !isCompact }

    /// The unread dot and the time.
    private var time: some View {
        HStack(spacing: 6) {
            if group.isUnread {
                Circle()
                    .fill(Color.sharedPlanAccentText)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(Text("Unread", tableName: "SharedPlans", comment: "VoiceOver: an Activity line not seen yet"))
            }
            Text(group.date, format: .dateTime.hour().minute())
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var leading: some View {
        if case .needsDecision = group.newest.kind {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.sharedPlanDecision)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
        } else {
            SharedPlanFace(member: group.actorUserID.flatMap(board.member), size: 28)
        }
    }

    private var forYou: some View {
        Text("For you", tableName: "SharedPlans", comment: "Activity tag: this change touched your wants or your errands")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: .capsule)
            .fixedSize()
    }
}

/// The plan's name under "Activity" on iOS 26.
private struct SharedPlanActivitySubtitle: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}
