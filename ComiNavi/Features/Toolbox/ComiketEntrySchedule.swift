import Foundation

/// A time of day in Japan, as the event layer writes it: `HH:MM`.
struct ComiketClockTime: Sendable, Hashable, Comparable {
    let hour: Int
    let minute: Int

    init(_ hour: Int, _ minute: Int = 0) {
        self.hour = hour
        self.minute = minute
    }

    /// Nil unless `text` is `HH:MM` with a real hour and minute.
    init?(_ text: String) {
        guard EventLayer.isTime(text) else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        self.init(parts[0], parts[1])
    }

    var label: String { String(format: "%02d:%02d", hour, minute) }

    static func < (lhs: ComiketClockTime, rhs: ComiketClockTime) -> Bool {
        (lhs.hour, lhs.minute) < (rhs.hour, rhs.minute)
    }
}

/// A moment of the event day that a reminder can be set for.
struct ComiketReminderMilestone: Sendable, Equatable, Identifiable {
    let kind: ComiketReminderKind
    /// The time on every event day that `timeByDay` does not name.
    let time: ComiketClockTime
    /// Days with another time: corporate booths close earlier on the last day.
    var timeByDay: [Int: ComiketClockTime] = [:]
    /// The event layer tickets whose `entryTime` replaces `time`. With
    /// several, the earliest counts: both Early Entry tickets enter together.
    var layerTicketIDs: [String] = []

    var id: ComiketReminderKind { kind }

    func time(onDay day: Int) -> ComiketClockTime {
        timeByDay[day] ?? time
    }
}

/// A ticket type as the app's own copy describes it, for when the event
/// layer has no text in the person's language or is not there at all.
struct ComiketToolboxTicket: Sendable, Identifiable {
    /// The ticket's id in the event layer.
    let id: String
    let name: LocalizedStringResource
    let entryTime: ComiketClockTime
    /// The official schedule gives the time as "about" (PM Entry).
    var isApproximate = false
    /// Where and when reception is, and what the ticket does not allow.
    let detail: LocalizedStringResource
}

/// The hours of one part of the event.
struct ComiketToolboxHours: Sendable, Identifiable {
    let id: String
    let title: LocalizedStringResource
    let opens: ComiketClockTime
    let closes: ComiketClockTime
    /// Days that close at another time.
    var closesByDay: [Int: ComiketClockTime] = [:]
}

/// What the Toolbox says about entry to one Comiket: its days, the moments
/// reminders can be set for, and its tickets.
///
/// The days and the entry times come from the event layer when the app has
/// one for the Comiket, so a late official change reaches the reminders and
/// the Tickets and Entry page without an app update. Everything the layer
/// does not carry (reception, closing times, the app's own wording) comes
/// from the edition in the binary.
struct ComiketEntrySchedule: Sendable {
    struct Ticket: Sendable, Equatable, Identifiable {
        let id: String
        let name: String
        let entryTime: ComiketClockTime?
        let isApproximate: Bool
        let detail: String?
    }

    let eventNumber: Int
    let days: [ComiketToolboxEventDay]
    let milestones: [ComiketReminderMilestone]
    let tickets: [Ticket]
    /// `YYYY-MM-DD`: the date of the event layer's official information,
    /// or nil when the schedule is the edition's own.
    let layerInformationAsOf: String?

    var shortName: String { "C\(eventNumber)" }

    func milestone(_ kind: ComiketReminderKind) -> ComiketReminderMilestone? {
        milestones.first { $0.kind == kind }
    }

    /// The schedule of `edition`, with the days and entry times of `layer`
    /// when it is that Comiket's layer. `language` is the event layer's
    /// name key for the app's display language.
    static func resolve(
        edition: ComiketToolboxEdition,
        layer: EventLayer?,
        language: String = displayLanguage
    ) -> ComiketEntrySchedule {
        let layer = layer.flatMap { $0.comiketNo == edition.eventNumber ? $0 : nil }
        let layerDays = layer.flatMap { days(of: $0, edition: edition) }
        let layerTimes: [String: ComiketClockTime] = Dictionary(
            (layer?.tickets ?? []).compactMap { ticket in
                ticket.entryTime.flatMap { ComiketClockTime($0) }.map { (ticket.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        let milestones = edition.milestones.map { milestone -> ComiketReminderMilestone in
            guard let time = milestone.layerTicketIDs.compactMap({ layerTimes[$0] }).min() else { return milestone }
            return ComiketReminderMilestone(
                kind: milestone.kind,
                time: time,
                timeByDay: milestone.timeByDay,
                layerTicketIDs: milestone.layerTicketIDs
            )
        }

        return ComiketEntrySchedule(
            eventNumber: edition.eventNumber,
            days: layerDays ?? edition.days,
            milestones: milestones,
            tickets: tickets(edition: edition, layer: layer, language: language),
            layerInformationAsOf: layer?.informationAsOf
        )
    }

    /// The layer's days in order, or nil when it has none, or one that is
    /// not a date, or two with one number, or one far from the edition's
    /// days: then the edition's days stand. A Comiket moves by a day at
    /// most; a date in another week or year is a mistake in the file, and
    /// would drop every reminder as past.
    private static func days(of layer: EventLayer, edition: ComiketToolboxEdition) -> [ComiketToolboxEventDay]? {
        let earliest = edition.days.compactMap(\.noon).min().map { $0.addingTimeInterval(-7 * 24 * 60 * 60) }
        let days = layer.days.compactMap { day -> ComiketToolboxEventDay? in
            let parts = day.date.split(separator: "-").compactMap { Int($0) }
            guard day.day > 0, parts.count == 3, EventLayer.isDate(day.date) else { return nil }
            let eventDay = ComiketToolboxEventDay(day: day.day, year: parts[0], month: parts[1], date: parts[2])
            guard let noon = eventDay.noon, let earliest, noon >= earliest, noon < edition.validUntil else { return nil }
            return eventDay
        }
        guard !days.isEmpty, days.count == layer.days.count, Set(days.map(\.day)).count == days.count else {
            return nil
        }
        return days.sorted { $0.day < $1.day }
    }

    /// The layer's tickets in its order, or the edition's without a layer.
    /// A name comes from the layer only in the person's language; the
    /// app's own translation is better than the layer's English.
    private static func tickets(
        edition: ComiketToolboxEdition,
        layer: EventLayer?,
        language: String
    ) -> [Ticket] {
        let bundled = Dictionary(edition.tickets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let layer, !layer.tickets.isEmpty else {
            return edition.tickets.map { ticket in
                Ticket(
                    id: ticket.id,
                    name: String(localized: ticket.name),
                    entryTime: ticket.entryTime,
                    isApproximate: ticket.isApproximate,
                    detail: String(localized: ticket.detail)
                )
            }
        }
        var seen = Set<String>()
        return layer.tickets.compactMap { ticket in
            guard seen.insert(ticket.id).inserted else { return nil }
            let own = bundled[ticket.id]
            let layerName = ticket.name?[language].flatMap { $0.isEmpty ? nil : $0 }
            let name =
                layerName
                ?? own.map { String(localized: $0.name) }
                ?? ticket.name.flatMap { VenueBaseMap.label(for: $0, language: language) }
                ?? ticket.id
            return Ticket(
                id: ticket.id,
                name: name,
                entryTime: ticket.entryTime.flatMap { ComiketClockTime($0) } ?? own?.entryTime,
                isApproximate: own?.isApproximate ?? false,
                detail: own.map { String(localized: $0.detail) }
            )
        }
    }

    static var displayLanguage: String {
        VenueBaseMap.displayLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
    }

    // MARK: The current Comiket

    /// The schedule that reminders follow: the newest edition that is still
    /// valid, with the event layer the app holds for it.
    @MainActor
    static func current(now: Date = EventClock.now, store: EventLayerStore = .shared) -> ComiketEntrySchedule? {
        guard let edition = ComiketToolboxEdition.current(forEventNumber: nil, now: now) else { return nil }
        return resolve(edition: edition, layer: store.layer(comiketNo: edition.eventNumber))
    }
}

/// Notices that the event layer carries, for a change after the app's
/// release: an optional top-level `notices` member,
/// `[{"id": "...", "text": {"ja": "...", "en": "..."}}]`. The app reads it
/// from the file as served; `EventLayer` itself does not know the member.
struct ComiketLayerNotices: Decodable {
    struct Notice: Decodable {
        let id: String
        let text: [String: String]
    }

    /// A notice, or nil for a member of the list that is not one: one bad
    /// notice does not take the others with it.
    private struct Entry: Decodable {
        let notice: Notice?

        init(from decoder: Decoder) throws {
            notice = try? Notice(from: decoder)
        }
    }

    private let notices: [Entry]?

    /// The layer's notices in `language` (then English, then Japanese), or
    /// nil when the file has none that can be shown. The last answer is
    /// kept: a view asks on every update, and the file is not small.
    @MainActor
    static func notices(in layer: EventLayer, language: String) -> [ComiketToolboxNotice]? {
        let key = CacheKey(data: layer.data, language: language)
        if let cached, cached.key == key { return cached.notices }
        let notices = decode(layer.data, language: language)
        cached = (key, notices)
        return notices
    }

    static func decode(_ data: Data, language: String) -> [ComiketToolboxNotice]? {
        guard let decoded = try? JSONDecoder().decode(ComiketLayerNotices.self, from: data),
              let notices = decoded.notices
        else { return nil }
        var seen = Set<String>()
        let shown = notices.compactMap(\.notice).compactMap { notice -> ComiketToolboxNotice? in
            guard let text = VenueBaseMap.label(for: notice.text, language: language),
                  seen.insert(notice.id).inserted
            else { return nil }
            return ComiketToolboxNotice(id: notice.id, text: .verbatim(text))
        }
        return shown.isEmpty ? nil : shown
    }

    /// The file itself, not its `publishedAt`: two files can carry one date.
    private struct CacheKey: Equatable {
        let data: Data
        let language: String
    }

    @MainActor private static var cached: (key: CacheKey, notices: [ComiketToolboxNotice]?)?
}
