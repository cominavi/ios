import SwiftUI
import UIKit

/// The Comiket Tools pages. Each is a row of the Profile root; the old
/// Toolbox hub that grouped them is gone.
struct ComiketChecklistScreen: View {
    let store: ComiketChecklistStore

    var body: some View {
        List {
            ToolboxChecklistSection(store: store)
        }
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Day-of Checklist", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ComiketGettingThereScreen: View {
    @State private var copiedVenue = false

    var body: some View {
        List {
            ToolboxQuickAccess(copiedVenue: $copiedVenue)
        }
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Getting to Big Sight", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ComiketOfficialLinksScreen: View {
    let edition: ComiketToolboxEdition?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var searchText = ""

    private var sections: [ComiketToolboxSection] {
        ComiketToolboxCatalog.sections(for: edition, matching: searchText)
    }

    /// The navigation-bar drawer spans the full screen width, so on iPad it would
    /// not line up with the readable column. Regular width puts the field in the
    /// toolbar instead.
    private var searchPlacement: SearchFieldPlacement {
        horizontalSizeClass == .regular ? .toolbar : .navigationBarDrawer(displayMode: .always)
    }

    var body: some View {
        List {
            ForEach(sections) { section in
                ToolboxResourceSectionView(section: section)
            }
        }
        .overlay {
            if !searchText.isEmpty, sections.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .readableFormWidth()
        .hardTopScrollEdge()
        .navigationTitle(Text("Official Links", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: searchPlacement,
            prompt: "Search official links"
        )
    }
}

struct ComiketNoticesScreen: View {
    let edition: ComiketToolboxEdition
    @State private var layers = EventLayerStore.shared

    var body: some View {
        List {
            ToolboxEditionNotice(edition: edition, layer: layers.layer(comiketNo: edition.eventNumber))
        }
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Notices", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Tickets and Entry: each ticket type with its entry time and reception,
/// the event's days and hours, and the official pages. The days and entry
/// times follow the event layer (`ComiketEntrySchedule`).
struct ComiketTicketsScreen: View {
    let edition: ComiketToolboxEdition
    @State private var layers = EventLayerStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var schedule: ComiketEntrySchedule {
        .resolve(edition: edition, layer: layers.layer(comiketNo: edition.eventNumber))
    }

    var body: some View {
        let schedule = self.schedule
        List {
            Section {
                ForEach(schedule.tickets) { ticket in
                    ticketRow(ticket)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("toolbox-ticket-\(ticket.id)")
                }
            } header: {
                Text("Entry Times", tableName: "Profile")
            } footer: {
                Text("Entry times are the official planned times. They can change on the day.", tableName: "Profile")
            }

            Section {
                ForEach(schedule.days) { day in
                    LabeledContent {
                        Text(verbatim: ComiketToolboxDayText.date(day))
                    } label: {
                        Text("Day \(day.day)", tableName: "Profile")
                    }
                }
            } header: {
                Text("Dates", tableName: "Profile")
            }

            if !edition.hours.isEmpty {
                Section {
                    ForEach(edition.hours) { hours in
                        hoursRow(hours)
                            .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Opening Hours", tableName: "Profile")
                }
            }

            Section {
                ForEach(ComiketToolboxCatalog.resources(ids: edition.entryResourceIDs)) { resource in
                    Link(destination: resource.url) {
                        ToolboxResourceRow(resource: resource)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("toolbox-resource-\(resource.id)")
                }
            } header: {
                Text("Official Links", tableName: "Profile")
            } footer: {
                Text(verbatim: informationText(schedule))
            }
        }
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Tickets and Entry", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            layers.load(comiketNo: edition.eventNumber)
            await layers.refresh(comiketNo: edition.eventNumber)
        }
    }

    /// The ticket's name with its entry time at the trailing edge, and the
    /// reception details under both. At accessibility sizes the time takes
    /// its own line, so the name keeps the row's width.
    @ViewBuilder
    private func ticketRow(_ ticket: ComiketEntrySchedule.Ticket) -> some View {
        let name = Text(verbatim: ticket.name)
            .font(.rowTitle)
            .wrapsFully()
        let time = ticket.entryTime.map { time in
            Text(verbatim: ticket.isApproximate ? ComiketToolboxDayText.about(time) : time.label)
                .font(.rowTitle.monospacedDigit())
                .foregroundStyle(.secondary)
                .singleLineToken()
        }

        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            if dynamicTypeSize.isAccessibilitySize {
                name
                time
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                    name
                        .frame(maxWidth: .infinity, alignment: .leading)
                    time
                }
            }
            if let detail = ticket.detail {
                Text(verbatim: detail)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
            }
        }
    }

    private func hoursRow(_ hours: ComiketToolboxHours) -> some View {
        let exceptions = hours.closesByDay.sorted { $0.key < $1.key }.map { day, time in
            String(localized: "Until \(time.label) on Day \(day)", table: "Profile")
        }
        return LabeledContent {
            Text(verbatim: "\(hours.opens.label)–\(hours.closes.label)")
                .monospacedDigit()
                .singleLineToken()
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(hours.title)
                if !exceptions.isEmpty {
                    Text(verbatim: exceptions.formatted(.list(type: .and)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .wrapsFully()
                }
            }
        }
    }

    /// The page mixes the edition's own text with the event layer's days
    /// and times, so it names the newer of the two dates: the day the
    /// edition was checked, or the layer's when the service sent a later one.
    private func informationText(_ schedule: ComiketEntrySchedule) -> String {
        let layerDay = schedule.layerInformationAsOf.flatMap { EventLayerFeatures.day($0) }
        let checked = ComiketToolboxDayText.checked(max(edition.verifiedAt, layerDay ?? .distantPast))
        return String(localized: "Official information as of \(checked). Check the latest notices before you travel.")
    }
}

/// Dates and times as the Toolbox writes them, in Japan time.
enum ComiketToolboxDayText {
    /// "Tue, Dec 29": the date of an event day, kept on one line.
    static func date(_ day: ComiketToolboxEventDay, locale: Locale = .current) -> String {
        guard let noon = day.noon else { return "" }
        let style = Date.FormatStyle(locale: locale, timeZone: ComiketEventReminderCatalog.tokyoCalendar.timeZone)
            .month(.abbreviated).day().weekday(.abbreviated)
        return NonBreaking.spaces(noon.formatted(style))
    }

    /// "Dec 24, 2026": the day in Japan on which information was checked,
    /// kept on one line. The device's own zone would name the day before
    /// in the Americas.
    static func checked(_ date: Date, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: ComiketEventReminderCatalog.tokyoCalendar.timeZone)
            .year().month().day()
        return NonBreaking.spaces(date.formatted(style))
    }

    /// "About 12:30", for a time that the official schedule gives as approximate.
    static func about(_ time: ComiketClockTime) -> String {
        String(localized: "About \(time.label)", table: "Profile")
    }
}

struct ComiketReminderSection: View {
    let store: ComiketReminderStore
    let edition: ComiketToolboxEdition
    let schedule: ComiketEntrySchedule
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Grows with Dynamic Type so the times stay aligned without clipping.
    @ScaledMetric(relativeTo: .headline) private var timeColumnWidth = 50.0

    private var needsSettingsButton: Bool {
        switch store.state {
        case .denied:
            true
        case .authorized(let timeSensitiveEnabled):
            !timeSensitiveEnabled
        case .checking, .notDetermined:
            false
        }
    }

    var body: some View {
        Section {
            Text(
                "Get a Time Sensitive alert 15 minutes before each selected time, on the days you choose.",
                tableName: "Profile"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .wrapsFully()

            if store.isSchedulable {
                ForEach(schedule.milestones) { milestone in
                    let kind = milestone.kind
                    Toggle(
                        isOn: Binding(
                            get: { store.isEnabled(kind) },
                            set: { enabled in
                                store.setEnabledOptimistically(enabled, for: kind)
                            }
                        )
                    ) {
                        reminderLabel(for: milestone)
                    }
                    // A milestone whose fire dates have all passed cannot schedule anything.
                    .disabled(!store.hasFutureFireDate(for: kind))
                    .accessibilityIdentifier("toolbox-reminder-\(kind.rawValue)")
                }

                reminderStatus

                if needsSettingsButton {
                    Button("Open notification settings") {
                        guard let url = URL(string: UIApplication.openNotificationSettingsURLString)
                        else { return }
                        UIApplication.shared.open(url)
                    }
                    .accessibilityIdentifier("toolbox-reminder-open-settings")
                }
            } else {
                Text("Reminders for \(edition.shortName) have ended.")
                    .foregroundStyle(.secondary)
                    .wrapsFully()
                    .accessibilityIdentifier("toolbox-reminders-ended")
            }
        } header: {
            Text("Event Reminders · \(edition.shortName)", tableName: "Profile")
        } footer: {
            if !showsDays {
                footer
            }
        }

        if showsDays {
            Section {
                ForEach(schedule.days) { day in
                    Toggle(
                        isOn: Binding(
                            get: { store.isDayEnabled(day.day) },
                            set: { enabled in
                                store.setDayEnabledOptimistically(enabled, day: day.day)
                            }
                        )
                    ) {
                        dayLabel(for: day)
                    }
                    // A day whose alerts have all passed cannot schedule anything.
                    .disabled(!store.hasFutureFireDate(onDay: day.day))
                    .accessibilityIdentifier("toolbox-reminder-day-\(day.day)")
                }
            } header: {
                Text("Reminder Days", tableName: "Profile")
            } footer: {
                footer
            }
        }
    }

    /// The days get their own switches when there is more than one to
    /// choose from and a reminder can still fire.
    private var showsDays: Bool {
        store.isSchedulable && schedule.days.count > 1
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            if store.isSchedulable {
                Text(
                    "Reminders are set on this device only. Delivery follows your iOS notification settings."
                )
            }
            Link(
                "Official \(edition.shortName) admission schedule",
                destination: edition.reminderScheduleURL
            )
        }
    }

    /// The time and the milestone side by side, or stacked at accessibility
    /// sizes so the title keeps a usable width next to the toggle. A day
    /// with another time is named under the title.
    @ViewBuilder
    private func reminderLabel(for milestone: ComiketReminderMilestone) -> some View {
        let time = Text(verbatim: milestone.time.label)
            .font(.rowTitle.monospacedDigit())
            .singleLineToken()
        let exceptions = milestone.timeByDay.sorted { $0.key < $1.key }.map { day, time in
            String(localized: "\(time.label) on Day \(day)", table: "Profile")
        }
        let title = VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            Text(milestone.kind.title)
                .font(.body)
                .wrapsFully()
            if !exceptions.isEmpty {
                Text(verbatim: exceptions.formatted(.list(type: .and)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
            }
        }

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                time
                title
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                time
                    .frame(minWidth: timeColumnWidth, alignment: .leading)
                title
                    .layoutPriority(1)
            }
        }
    }

    /// "Day 1" with its date beside it, or under it at accessibility sizes.
    @ViewBuilder
    private func dayLabel(for day: ComiketToolboxEventDay) -> some View {
        let title = Text("Day \(day.day)", tableName: "Profile")
            .font(.body)
        let date = Text(verbatim: ComiketToolboxDayText.date(day))
            .font(.body)
            .foregroundStyle(.secondary)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                title
                date
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                title
                date
            }
        }
    }

    @ViewBuilder
    private var reminderStatus: some View {
        switch store.state {
        case .checking, .notDetermined:
            EmptyView()
        case .denied:
            ToolboxReminderWarning(message: Text("Notifications are off for ComiNavi."))
        case .authorized(let timeSensitiveEnabled):
            if !timeSensitiveEnabled {
                ToolboxReminderWarning(
                    message: Text("Time Sensitive delivery is off in Settings; alerts may be delayed.")
                )
            }
        }
    }
}

/// An orange warning line under the reminder toggles, with a Lucide icon like
/// the rest of the Toolbox.
private struct ToolboxReminderWarning: View {
    let message: Text

    var body: some View {
        IconRow(
            icon: "exclamationmark.triangle.fill",
            iconSize: IconSize.caption,
            iconStyle: .orange,
            textStyle: .footnote
        ) {
            message
                .font(.meta)
                .foregroundStyle(.orange)
                .wrapsFully()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ToolboxResourceSectionView: View {
    let section: ComiketToolboxSection

    var body: some View {
        Section {
            ForEach(section.resources) { resource in
                Link(destination: resource.url) {
                    ToolboxResourceRow(resource: resource)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("toolbox-resource-\(resource.id)")
            }
        } header: {
            LucideLabel(resource: section.category.title, icon: section.category.icon)
        }
    }
}

/// The selected edition's dated notices: the event layer's when it carries
/// any, the edition's own otherwise.
private struct ToolboxEditionNotice: View {
    let edition: ComiketToolboxEdition
    let layer: EventLayer?

    private var served: [ComiketToolboxNotice]? {
        edition.servedNotices(layer: layer)
    }

    /// A date such as "Jul 30, 2026" that never splits across two lines.
    private var verifiedDate: String {
        if served != nil, let layer, let day = EventLayerFeatures.day(layer.informationAsOf) {
            return ComiketToolboxDayText.checked(day)
        }
        return ComiketToolboxDayText.checked(edition.verifiedAt)
    }

    var body: some View {
        Section {
            ForEach(served ?? edition.notices) { notice in
                Group {
                    switch notice.text {
                    case .localized(let resource): Text(resource)
                    case .verbatim(let text): Text(verbatim: text)
                    }
                }
                .wrapsFully()
                .accessibilityIdentifier("toolbox-notice-\(notice.id)")
            }
        } header: {
            Text("\(edition.shortName) notices")
        } footer: {
            Text(
                "Official information as of \(verifiedDate). Check the latest notices before you travel."
            )
        }
        .accessibilityIdentifier("toolbox-edition-notice")
    }
}

private struct ToolboxQuickAccess: View {
    @Binding var copiedVenue: Bool
    @Environment(\.appHapticFeedback) private var hapticFeedback

    var body: some View {
        Section {
            Link(destination: ComiketToolboxCatalog.venueMapsURL) {
                ToolboxActionRow(
                    title: "Transit to Tokyo Big Sight",
                    detail: "Public-transit directions in Maps.",
                    icon: "navigation",
                    accessory: .externalLink
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("toolbox-transit-to-venue")

            Button {
                let venue = String(localized: "Tokyo Big Sight")
                let address = String(localized: "3-11-1 Ariake, Koto City, Tokyo 135-0063")
                UIPasteboard.general.string =
                    "\(venue)\n\(address)\n\(ComiketToolboxCatalog.venueMapsURL.absoluteString)"
                copiedVenue = true
                hapticFeedback?.play(.copyConfirmation)
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    copiedVenue = false
                }
            } label: {
                ToolboxActionRow(
                    title: copiedVenue ? "Venue copied" : LocalizedStringResource("Copy Venue Address", table: "Profile"),
                    detail: "Copies the address and a Maps link.",
                    icon: copiedVenue ? "check" : "copy",
                    accessory: .none
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("toolbox-copy-venue")
        }
    }
}

private struct ToolboxActionRow: View {
    /// What the trailing glyph promises: leaving the app, or nothing for in-place actions.
    enum Accessory {
        case none
        case externalLink
    }

    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let icon: String
    let accessory: Accessory

    var body: some View {
        IconRow(icon: icon, textStyle: .headline) {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                ToolboxRowTitle(title: Text(title), opensExternally: accessory == .externalLink)
                Text(detail)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A row title with an optional external-link glyph. The glyph is drawn at
/// the end of the text and wraps with the last word (`TrailingGlyphText`), so
/// it never splits the title or leaves a word alone on the next line.
private struct ToolboxRowTitle: View {
    let title: Text
    let opensExternally: Bool

    var body: some View {
        Group {
            if opensExternally {
                TrailingGlyphText(title, glyph: "external-link")
            } else {
                title
            }
        }
        .font(.rowTitle)
        .foregroundStyle(.primary)
        .wrapsFully()
    }
}

private struct ToolboxChecklistSection: View {
    let store: ComiketChecklistStore

    private var items: [ComiketChecklistItem] {
        store.items
    }

    var body: some View {
        Section {
            ForEach(items) { item in
                let isCompleted = store.isCompleted(item)
                Button {
                    store.setCompleted(!isCompleted, for: item)
                } label: {
                    // The check circle leads, like Reminders, and is the only icon, so
                    // titles and details keep the full row width before they wrap.
                    IconRow(
                        icon: isCompleted ? "checkmark.circle.fill" : "circle",
                        iconStyle: isCompleted ? Color.accentColor : Color.secondary,
                        textStyle: .body
                    ) {
                        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                            Text(item.title)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .wrapsFully()
                            Text(item.detail)
                                .font(.rowSubtitle)
                                .foregroundStyle(.secondary)
                                .wrapsFully()
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // The label already combines the title and detail; the toggle trait
                // and value tell VoiceOver that activating the row checks it off.
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(Text(isCompleted ? "Checked" : "Not checked"))
                .accessibilityIdentifier("toolbox-checklist-\(item.id)")
            }

            if store.completedCount > 0 {
                Button("Reset checklist", role: .destructive) {
                    store.reset()
                }
                .accessibilityIdentifier("toolbox-reset-checklist")
            }
        } header: {
            Text("\(store.completedCount) of \(items.count) done")
                .monospacedDigit()
        } footer: {
            Text(
                "Your checklist is a reminder, not a replacement for official instructions."
            )
        }
    }
}

struct ToolboxResourceRow: View {
    let resource: ComiketToolboxResource

    var body: some View {
        IconRow(icon: resource.icon, textStyle: .headline) {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                ToolboxRowTitle(title: Text(resource.title), opensExternally: true)

                Text(resource.summary)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .wrapsFully()

                Text(resource.authority.label)
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
                    .padding(.top, Spacing.xxSmall)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens in browser")
    }
}

private extension View {
    /// The always-visible search drawer is a glass capsule on iOS 26. With
    /// the soft edge effect, row titles scrolled under it stayed sharp
    /// enough to collide with the prompt at accessibility sizes. The hard
    /// edge puts an opaque band behind the bar and the drawer.
    @ViewBuilder
    func hardTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self
        }
    }
}
