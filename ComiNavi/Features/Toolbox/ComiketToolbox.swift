import Foundation
import Observation

struct ComiketToolboxResource: Identifiable, Sendable {
    enum Category: String, CaseIterable, Identifiable, Sendable {
        case live
        case planning
        case venue
        case travel
        case safety
        case international

        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .live: "Live updates"
            case .planning: "Plan your day"
            case .venue: "At Tokyo Big Sight"
            case .travel: "Getting there"
            case .safety: "Weather and safety"
            case .international: "International visitors"
            }
        }

        var icon: String {
            switch self {
            case .live: "bell"
            case .planning: "list"
            case .venue: "building-2"
            case .travel: "navigation"
            case .safety: "briefcase-medical"
            case .international: "globe"
            }
        }
    }

    enum Authority: String, Sendable {
        case comiket
        case circlems
        case bigSight
        case transitOperator
        case publicAgency

        var label: LocalizedStringResource {
            switch self {
            case .comiket: "Comiket official"
            case .circlems: "Circle.ms official"
            case .bigSight: "Tokyo Big Sight official"
            case .transitOperator: "Transit operator"
            case .publicAgency: "Public agency"
            }
        }

        /// The publisher that owns `url`, judged from its host and, for shared
        /// social hosts, the account in the first path component.
        static func expected(for url: URL) -> Authority? {
            guard let host = url.host()?.lowercased() else { return nil }

            func isDomain(_ domain: String) -> Bool {
                host == domain || host.hasSuffix(".\(domain)")
            }

            if isDomain("x.com") || isDomain("posfie.com") {
                guard let account = url.pathComponents.dropFirst().first?
                    .lowercased()
                    .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
                else { return nil }
                switch account {
                case "comiketofficial", "comiket_intl", "comiket_cosplay": return .comiket
                case "circlems": return .circlems
                default: return nil
                }
            }
            if isDomain("comiket.co.jp") { return .comiket }
            if isDomain("circle.ms") { return .circlems }
            if isDomain("bigsight.jp") { return .bigSight }
            if ["twr.co.jp", "yurikamome.co.jp", "tokyo-brt.co.jp", "tobus.jp"].contains(where: isDomain) {
                return .transitOperator
            }
            if isDomain("go.jp") { return .publicAgency }
            return nil
        }
    }

    let id: String
    let category: Category
    let title: LocalizedStringResource
    let summary: LocalizedStringResource
    let authority: Authority
    let icon: String
    let url: URL
    let searchTerms: String
    /// The Comiket this link is specific to, or `nil` for links that apply to every event.
    let eventNumber: Int?
    /// The season this link is for, or `nil` for links that apply all year:
    /// heatstroke guidance has no place in the December list.
    let season: ComiketSeason?

    func matches(_ query: String) -> Bool {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        guard !normalizedQuery.isEmpty else { return true }

        let searchableText = [
            String(localized: title),
            String(localized: summary),
            String(localized: authority.label),
            searchTerms,
        ]
        .joined(separator: " ")
        .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        return searchableText.localizedStandardContains(normalizedQuery)
    }
}

struct ComiketToolboxSection: Identifiable, Sendable {
    let category: ComiketToolboxResource.Category
    let resources: [ComiketToolboxResource]

    var id: ComiketToolboxResource.Category { category }
}

struct ComiketToolboxNotice: Identifiable, Sendable {
    /// The app's own copy, or text that the event layer carries in the
    /// person's language already.
    enum Content: Sendable {
        case localized(LocalizedStringResource)
        case verbatim(String)
    }

    let id: String
    let text: Content
}

enum C108ToolboxNoticeCatalog {
    static let notices: [ComiketToolboxNotice] = [
        ComiketToolboxNotice(
            id: "station-crowding",
            text: .localized(
                "Expect severe crowding and possible entry controls at Kokusai-tenjijo and Tokyo Big Sight stations from about 13:00 to 18:00. Leave extra time."
            )
        ),
        ComiketToolboxNotice(
            id: "east-galleria",
            text: .localized(
                "Some passages on levels 1 and 2 of the East Exhibition Hall Galleria are narrowed. Watch your footing."
            )
        ),
        ComiketToolboxNotice(
            id: "closed-halls",
            text: .localized("East Halls 4–6 are closed for renovation.")
        ),
        ComiketToolboxNotice(
            id: "east-drinks",
            text: .localized("There is no convenience store in the East area. Get drinks before entering.")
        ),
        ComiketToolboxNotice(
            id: "admission",
            text: .localized("Admission requires a ticket or wristband. Only PM wristbands are sold on-site.")
        ),
    ]
}

/// What is different or easy to miss at C109, from the committee's entry
/// page, event overview, catalog notes and international ticket guide
/// (`docs/comiket-toolbox-sources.md`). An event layer with a `notices`
/// member replaces this list (`ComiketLayerNotices`).
enum C109ToolboxNoticeCatalog {
    static let notices: [ComiketToolboxNotice] = [
        ComiketToolboxNotice(
            id: "three-days",
            text: .localized(
                LocalizedStringResource(
                    "C109 runs for three days: December 29, 30, and 31. Check which day each circle attends.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "admission",
            text: .localized("Admission requires a ticket or wristband. Only PM wristbands are sold on-site.")
        ),
        ComiketToolboxNotice(
            id: "pm-west-south",
            text: .localized(
                LocalizedStringResource(
                    "PM Entry is from the West and South side only. On-site PM wristbands are sold on level 2 of the Entrance Plaza.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "east-ticket-after-noon",
            text: .localized(
                LocalizedStringResource(
                    "From 12:00, everyone enters from the West and South side. You cannot re-enter from the East side.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "qr-exchange-moved",
            text: .localized(
                LocalizedStringResource(
                    "The QR Ticket Exchange for e-tickets has moved next to Kokusai-tenjijo Station on the Rinkai Line. It is there from 08:00 to 12:30. From 12:30 it is at the Entrance Plaza.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "last-day-hours",
            text: .localized(
                LocalizedStringResource(
                    "On the last day, December 31, corporate booths and cosplay areas close at 16:00.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "closed-halls",
            text: .localized(
                LocalizedStringResource(
                    "East Halls 4–6 are closed for renovation. Circles are in East 1–3 and 7, West 1–2, and South 1–2.",
                    table: "Profile"
                )
            )
        ),
        ComiketToolboxNotice(
            id: "east-drinks",
            text: .localized("There is no convenience store in the East area. Get drinks before entering.")
        ),
    ]
}

/// Summer or winter Comiket. Since C99, odd numbers are the December events.
enum ComiketSeason: Sendable {
    case summer
    case winter

    init(eventNumber: Int) {
        self = eventNumber >= 99 && !eventNumber.isMultiple(of: 2) ? .winter : .summer
    }
}

struct ComiketToolboxEventDay: Sendable, Equatable, Identifiable {
    let day: Int
    let year: Int
    let month: Int
    let date: Int

    var id: Int { day }

    /// Noon of the day in Tokyo, for showing its date.
    var noon: Date? {
        let calendar = ComiketEventReminderCatalog.tokyoCalendar
        return calendar.date(
            from: DateComponents(timeZone: calendar.timeZone, year: year, month: month, day: date, hour: 12)
        )
    }
}

/// The event-specific part of the Toolbox for one Comiket.
///
/// Notices, reminders, and edition links are only true for one event and only
/// until it ends, so the Toolbox hides them unless the selected event matches
/// an edition that is still valid. Everything else in the catalog is evergreen.
struct ComiketToolboxEdition: Identifiable, Sendable {
    let eventNumber: Int
    let days: [ComiketToolboxEventDay]
    let notices: [ComiketToolboxNotice]
    let reminderScheduleURL: URL
    /// The moments reminders can be set for, with the times the app knew at
    /// release. `ComiketEntrySchedule` replaces the entry times with the
    /// event layer's.
    let milestones: [ComiketReminderMilestone]
    /// The ticket types in the app's own words, for the Tickets and Entry
    /// page. Empty for an edition without that page.
    let tickets: [ComiketToolboxTicket]
    let hours: [ComiketToolboxHours]
    /// The ids of the official links that the Tickets and Entry page repeats.
    let entryResourceIDs: [String]
    /// When the notices were last checked against official posts.
    let verifiedAt: Date
    /// After this instant the edition's notices, reminders, and links no longer apply.
    let validUntil: Date

    var id: Int { eventNumber }
    var shortName: String { "C\(eventNumber)" }
    var season: ComiketSeason { ComiketSeason(eventNumber: eventNumber) }

    /// The notices that the event layer carries for this Comiket, or nil
    /// when it carries none.
    @MainActor
    func servedNotices(
        layer: EventLayer?,
        language: String = ComiketEntrySchedule.displayLanguage
    ) -> [ComiketToolboxNotice]? {
        guard let layer, layer.comiketNo == eventNumber else { return nil }
        return ComiketLayerNotices.notices(in: layer, language: language)
    }

    /// The notices to show: the event layer's when it carries any, so a
    /// change after release needs no app update, and the edition's otherwise.
    @MainActor
    func resolvedNotices(
        layer: EventLayer?,
        language: String = ComiketEntrySchedule.displayLanguage
    ) -> [ComiketToolboxNotice] {
        servedNotices(layer: layer, language: language) ?? notices
    }

    func applies(at now: Date) -> Bool {
        now < validUntil
    }

    static let c108 = ComiketToolboxEdition(
        eventNumber: 108,
        days: [
            ComiketToolboxEventDay(day: 1, year: 2026, month: 8, date: 15),
            ComiketToolboxEventDay(day: 2, year: 2026, month: 8, date: 16),
        ],
        notices: C108ToolboxNoticeCatalog.notices,
        reminderScheduleURL: URL(
            string: "https://www.comiket.co.jp/info-a/TAFO/C108TAFO/ticket.html"
        )!,
        milestones: [
            ComiketReminderMilestone(kind: .earlyEntry, time: ComiketClockTime(10, 30)),
            ComiketReminderMilestone(kind: .amEntry, time: ComiketClockTime(11)),
            ComiketReminderMilestone(kind: .pmEntry, time: ComiketClockTime(12, 30)),
            ComiketReminderMilestone(kind: .circleClose, time: ComiketClockTime(16)),
        ],
        tickets: [],
        hours: [],
        entryResourceIDs: [],
        verifiedAt: tokyoDate(year: 2026, month: 8, day: 13, hour: 12),
        // The day after the last event day, so the content stays up through closing.
        validUntil: tokyoDate(year: 2026, month: 8, day: 17, hour: 0)
    )

    /// C109: three days, December 29 to 31, 2026. Times and places are the
    /// committee's, from the entry page (`C109EntryTicket2.html`, read
    /// 2026-12-24), the event overview and the catalog notes, pages 5, 18
    /// and 19.
    static let c109 = ComiketToolboxEdition(
        eventNumber: 109,
        days: [
            ComiketToolboxEventDay(day: 1, year: 2026, month: 12, date: 29),
            ComiketToolboxEventDay(day: 2, year: 2026, month: 12, date: 30),
            ComiketToolboxEventDay(day: 3, year: 2026, month: 12, date: 31),
        ],
        notices: C109ToolboxNoticeCatalog.notices,
        reminderScheduleURL: URL(
            string: "https://www.comiket.co.jp/info-a/C109/C109EntryTicket2.html"
        )!,
        milestones: [
            ComiketReminderMilestone(kind: .reception, time: ComiketClockTime(8)),
            ComiketReminderMilestone(
                kind: .earlyEntry,
                time: ComiketClockTime(10, 30),
                layerTicketIDs: ["early-east", "early-ws"]
            ),
            ComiketReminderMilestone(kind: .amEntry, time: ComiketClockTime(11), layerTicketIDs: ["am"]),
            ComiketReminderMilestone(kind: .pmEntry, time: ComiketClockTime(12, 30), layerTicketIDs: ["pm"]),
            ComiketReminderMilestone(kind: .circleClose, time: ComiketClockTime(16)),
            ComiketReminderMilestone(
                kind: .corporateClose,
                time: ComiketClockTime(17),
                timeByDay: [3: ComiketClockTime(16)]
            ),
        ],
        tickets: [
            ComiketToolboxTicket(
                id: "early-east",
                name: LocalizedStringResource("Early Entry (East)", table: "Profile"),
                entryTime: ComiketClockTime(10, 30),
                detail: LocalizedStringResource(
                    "Reception from 08:00 to 10:00 at the East Entry, in the East parking area. Come at the reception time printed on your ticket. Your ticket is exchanged for a wristband. Bring the original of your passport or of a photo ID issued by a Japanese public authority. From 12:00, enter from the West and South side.",
                    table: "Profile"
                )
            ),
            ComiketToolboxTicket(
                id: "early-ws",
                name: LocalizedStringResource("Early Entry (West/South)", table: "Profile"),
                entryTime: ComiketClockTime(10, 30),
                detail: LocalizedStringResource(
                    "Reception from 08:00 to 10:00 at the West/South Entry, on level 2 of the Entrance Plaza. Come at the reception time printed on your ticket. Your ticket is exchanged for a wristband. Bring the original of your passport or of a photo ID issued by a Japanese public authority.",
                    table: "Profile"
                )
            ),
            ComiketToolboxTicket(
                id: "cos-early",
                name: LocalizedStringResource("Changing Room Early Entry", table: "Profile"),
                entryTime: ComiketClockTime(11),
                detail: LocalizedStringResource(
                    "Reception and changing at the TFT Building: slot A from 08:00 to 09:30, slot B from 09:30 to 11:00. Bring the original of your passport or of a photo ID issued by a Japanese public authority. After changing, wait in the Garden cosplay area until entry to the halls starts.",
                    table: "Profile"
                )
            ),
            ComiketToolboxTicket(
                id: "am",
                name: LocalizedStringResource("AM Entry", table: "Profile"),
                entryTime: ComiketClockTime(11),
                detail: LocalizedStringResource(
                    "No reception. Join the East or the West waiting line. From 12:00, enter from the West and South side. Exchange an e-ticket at the QR Ticket Exchange: next to Kokusai-tenjijo Station from 08:00 to 12:30, then at the Entrance Plaza.",
                    table: "Profile"
                )
            ),
            ComiketToolboxTicket(
                id: "pm",
                name: LocalizedStringResource("PM Entry", table: "Profile"),
                entryTime: ComiketClockTime(12, 30),
                isApproximate: true,
                detail: LocalizedStringResource(
                    "Starts after AM Entry has finished, from the West and South side only. On-site wristbands are sold on level 2 of the Entrance Plaza.",
                    table: "Profile"
                )
            ),
        ],
        hours: [
            ComiketToolboxHours(
                id: "circles",
                title: LocalizedStringResource("Circle spaces", table: "Profile"),
                opens: ComiketClockTime(10, 30),
                closes: ComiketClockTime(16)
            ),
            ComiketToolboxHours(
                id: "corporate",
                title: LocalizedStringResource("Corporate booths", table: "Profile"),
                opens: ComiketClockTime(10, 30),
                closes: ComiketClockTime(17),
                closesByDay: [3: ComiketClockTime(16)]
            ),
        ],
        entryResourceIDs: ["c109-entry", "c109-tickets-english", "c109-notes"],
        verifiedAt: tokyoDate(year: 2026, month: 12, day: 24, hour: 12),
        // The day after the last event day, so the content stays up through closing.
        validUntil: tokyoDate(year: 2027, month: 1, day: 1, hour: 0)
    )

    /// Newest first: without a selected event, `current` takes the first
    /// that is still valid.
    static let all: [ComiketToolboxEdition] = [.c109, .c108]

    /// The Comiket whose edition the Toolbox shows for the open catalog. A
    /// build with the Test Build tools follows the event layer preview, so
    /// the C109 pages can be checked over the demo catalog.
    @MainActor
    static func eventNumber(forCatalog eventNumber: Int?) -> Int? {
        eventNumber.map { EventLayerComiket.number(forCatalog: $0) }
    }

    /// Whether a Comiket held on `days` is over at `now`: its last day has
    /// ended in Tokyo. A Comiket without known days is not over, so the
    /// rows that wait for its notices and reminders still say they come.
    static func hasEnded(days: [DateComponents], now: Date = Date()) -> Bool {
        let calendar = ComiketEventReminderCatalog.tokyoCalendar
        let lastDay = days
            .compactMap { components -> Date? in
                var components = components
                components.timeZone = calendar.timeZone
                return calendar.date(from: components)
            }
            .max()
        guard let lastDay, let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay))
        else { return false }
        return now >= end
    }

    /// The edition for the selected event, if it is still valid at `now`.
    ///
    /// Without a selected event, the newest edition that is still valid is used.
    static func current(
        forEventNumber eventNumber: Int?,
        now: Date = EventClock.now
    ) -> ComiketToolboxEdition? {
        all.first { edition in
            (eventNumber == nil || edition.eventNumber == eventNumber) && edition.applies(at: now)
        }
    }

    private static func tokyoDate(year: Int, month: Int, day: Int, hour: Int) -> Date {
        let calendar = ComiketEventReminderCatalog.tokyoCalendar
        let components = DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour
        )
        guard let date = calendar.date(from: components) else {
            preconditionFailure("Invalid Toolbox edition date")
        }
        return date
    }
}

enum ComiketToolboxCatalog {
    static let venueMapsURL = makeURL(
        "https://maps.apple.com/?daddr=Tokyo+Big+Sight,+3-11-1+Ariake,+Koto+City,+Tokyo&dirflg=r"
    )

    static let resources: [ComiketToolboxResource] = [
        resource(
            "comiket-x",
            .live,
            "Official Comiket X",
            "Latest announcements and same-day changes from the Comic Market Committee.",
            .comiket,
            "simple-icons-x",
            "https://x.com/comiketofficial",
            "twitter sns 公式 当日 最新 comiketofficial"
        ),
        resource(
            "c108-last-minute-roundup",
            .live,
            "C108 last-minute official roundup",
            "The committee’s current pre-event guidance, including today’s revisions and international materials.",
            .comiket,
            "list-checks",
            "https://posfie.com/@comiketofficial/p/KaBB6nx",
            "直前 まとめ latest guidance beginner international Dr.P",
            eventNumber: 108
        ),
        resource(
            "international-x",
            .live,
            "International Comiket X",
            "English-language notices for international participants.",
            .comiket,
            "simple-icons-x",
            "https://x.com/comiket_intl",
            "twitter english overseas 英語 海外 comiket_intl"
        ),
        resource(
            "cosplay-x",
            .live,
            "Official cosplay X",
            "Changing-room, cosplay-area, and photography updates.",
            .comiket,
            "simple-icons-x",
            "https://x.com/comiket_cosplay",
            "twitter cosplay コスプレ 撮影 更衣室 comiket_cosplay"
        ),
        resource(
            "comiket-web",
            .live,
            "Official Comiket website",
            "Formal announcements, revisions, and links for the current event.",
            .comiket,
            "globe",
            "https://www.comiket.co.jp/",
            "ホームページ web news お知らせ 更新"
        ),
        resource(
            "circlems-x",
            .live,
            "Circle.ms X",
            "Service information and updates for Comike Web Catalog.",
            .circlems,
            "simple-icons-x",
            "https://x.com/circlems",
            "twitter webcatalog web catalog サークルエムエス 障害"
        ),
        resource(
            "c108-overview",
            .planning,
            "C108 event overview",
            "Dates, hours, halls, transport guidance, and event-specific changes.",
            .comiket,
            "calendar-days",
            "https://www.comiket.co.jp/info-a/C108/C108Info.html",
            "開催概要 時間 ホール 日程 交通",
            eventNumber: 108
        ),
        resource(
            "c109-overview",
            .planning,
            LocalizedStringResource("C109 event overview", table: "Profile"),
            "Dates, hours, halls, transport guidance, and event-specific changes.",
            .comiket,
            "calendar-days",
            "https://www.comiket.co.jp/info-a/C109/C109Info.html",
            "開催概要 時間 ホール 日程 交通 3日間 三日間",
            eventNumber: 109
        ),
        resource(
            "c108-entry",
            .planning,
            "Admission and wristbands",
            "Entry types, required credentials, exchange times, and admission schedule.",
            .comiket,
            "door-open",
            "https://www.comiket.co.jp/info-a/C108/C108EntryTicket2.html",
            "ticket チケット リストバンド 入場 午前 午後 アーリー",
            eventNumber: 108
        ),
        resource(
            "c109-entry",
            .planning,
            "Admission and wristbands",
            "Entry types, required credentials, exchange times, and admission schedule.",
            .comiket,
            "door-open",
            "https://www.comiket.co.jp/info-a/C109/C109EntryTicket2.html",
            "ticket チケット リストバンド 入場 午前 午後 アーリー 更衣室先行",
            eventNumber: 109
        ),
        resource(
            "c108-notes",
            .planning,
            "Catalog rules and notices (PDF)",
            "The full official rules and event-day notes participants are expected to read.",
            .comiket,
            "file-text",
            "https://www.comiket.co.jp/info-a/C108/C108CtlgNotes.pdf",
            "catalog notes rules 諸注意 カタログ ルール 禁止事項 pdf",
            eventNumber: 108
        ),
        resource(
            "c109-notes",
            .planning,
            "Catalog rules and notices (PDF)",
            "The full official rules and event-day notes participants are expected to read.",
            .comiket,
            "file-text",
            "https://www.comiket.co.jp/info-a/C109/C109CtlgNotes.pdf",
            "catalog notes rules 諸注意 カタログ ルール 禁止事項 pdf",
            eventNumber: 109
        ),
        resource(
            "beginner-guide",
            .planning,
            "Official beginner guide",
            "How to prepare, what to bring, how to read placements, and day-of etiquette.",
            .comiket,
            "info",
            "https://harenohi.comiket.co.jp/index.php/beginnersguide/generals/",
            "初心者 guide 持ち物 服装 マナー 配置 調べ方"
        ),
        resource(
            "web-catalog",
            .planning,
            "Comike Web Catalog",
            "Search circles, review cuts, and check official catalog data.",
            .circlems,
            "search",
            "https://webcatalog.circle.ms/",
            "circle search catalog サークル検索 カット 配置"
        ),
        resource(
            "c108-circle-maps",
            .planning,
            "Official C108 circle maps",
            "Download the official hall and circle-space maps for offline reference.",
            .comiket,
            "map",
            "https://www.comiket.co.jp/info-a/C108/C108CtlgMap.html",
            "地図 map offline pdf サークルスペース ホール",
            eventNumber: 108
        ),
        resource(
            "c109-circle-maps",
            .planning,
            LocalizedStringResource("Official C109 circle maps", table: "Profile"),
            "Download the official hall and circle-space maps for offline reference.",
            .comiket,
            "map",
            "https://www.comiket.co.jp/info-a/C109/C109CtlgMap.html",
            "地図 map offline pdf サークルスペース ホール",
            eventNumber: 109
        ),
        resource(
            "c108-food",
            .venue,
            "C108 food and drink",
            "Current catering, restaurant, shop, and drink availability by area.",
            .comiket,
            "shopping-cart",
            "https://www.comiket.co.jp/info-a/C108/C108Food.html",
            "food drink restaurant convenience store フード 飲食 コンビニ 水分",
            eventNumber: 108
        ),
        resource(
            "c109-food",
            .venue,
            LocalizedStringResource("C109 food and drink", table: "Profile"),
            "Current catering, restaurant, shop, and drink availability by area.",
            .comiket,
            "shopping-cart",
            "https://www.comiket.co.jp/info-a/C109/C109Food.html",
            "food drink restaurant convenience store フード 飲食 コンビニ ケータリング",
            eventNumber: 109
        ),
        resource(
            "big-sight-floor-maps",
            .venue,
            "Tokyo Big Sight floor maps",
            "Official building-level maps for facilities, toilets, elevators, and services.",
            .bigSight,
            "map",
            "https://www.bigsight.jp/visitor/floormap/",
            "floor map toilet elevator フロアマップ トイレ エレベーター"
        ),
        resource(
            "big-sight-services",
            .venue,
            "Venue services directory",
            "Official directory for food, delivery, information desks, and visitor services.",
            .bigSight,
            "building-2",
            "https://www.bigsight.jp/visitor/services/",
            "service information desk 宅配 案内所 サービス"
        ),
        resource(
            "big-sight-lockers",
            .venue,
            "Lockers and luggage storage",
            "Locker locations, sizes, prices, and staffed luggage options.",
            .bigSight,
            "database",
            "https://www.bigsight.jp/visitor/services/locker.html",
            "locker baggage luggage 荷物 預かり コインロッカー"
        ),
        resource(
            "big-sight-accessibility",
            .venue,
            "Accessibility at Big Sight",
            "Wheelchair loans, accessible toilets, elevators, and facility information.",
            .bigSight,
            "person-standing",
            "https://www.bigsight.jp/visitor/services/accessibility.html",
            "accessibility wheelchair accessible toilet バリアフリー 車椅子 オストメイト"
        ),
        resource(
            "big-sight-wifi",
            .venue,
            "Free Wi-Fi at Big Sight",
            "Current OpenRoaming registration and coverage information.",
            .bigSight,
            "radio-tower",
            "https://www.bigsight.jp/visitor/services/wi-fi.html",
            "wifi wi-fi internet openroaming 通信 無料"
        ),
        resource(
            "lost-and-found",
            .venue,
            "Comiket lost and found",
            "Current counters, collection times, and post-event contact rules.",
            .comiket,
            "search",
            "https://www.comiket.co.jp/info-a/LostsAndFounds.html",
            "lost found lost property 遺失物 落とし物 忘れ物"
        ),
        resource(
            "cosplay-guide",
            .venue,
            "Cosplay and photography rules",
            "Changing rooms, registration, areas, props, costumes, and consent rules.",
            .comiket,
            "drama",
            "https://www.comiket.co.jp/info-p/",
            "cosplay photo camera コスプレ 撮影 更衣室 衣装"
        ),
        resource(
            "big-sight-access",
            .travel,
            "Official Big Sight access guide",
            "Rail, BRT, bus, airport, and walking access from nearby stations.",
            .bigSight,
            "navigation",
            "https://www.bigsight.jp/visitor/access/",
            "access train bus rail transit アクセス 電車 バス 駅"
        ),
        resource(
            "rinkai-line",
            .travel,
            "Rinkai Line schedules",
            "Timetables and extra trains for Kokusai-tenjijo Station.",
            .transitOperator,
            "calendar-clock",
            "https://www.twr.co.jp/route/tabid/102/Default.aspx",
            "rinkai twr 国際展示場 りんかい線 時刻表 臨時ダイヤ 混雑 入場規制 13時 18時"
        ),
        resource(
            "yurikamome-c108",
            .travel,
            "Yurikamome C108 timetable",
            "Extra C108 trains and timetables for Tokyo Big Sight Station.",
            .transitOperator,
            "calendar-clock",
            "https://www.yurikamome.co.jp/company/news/bbee2796dd59429f6aa22fb274f5ace8_1.pdf",
            "yurikamome 東京ビッグサイト駅 ゆりかもめ 時刻表 臨時ダイヤ pdf 混雑 入場規制 13時 18時",
            eventNumber: 108
        ),
        resource(
            "haneda-airport-limousine-c108",
            .travel,
            "Haneda airport limousine bus",
            "Extra service runs between Haneda Airport and Tokyo Big Sight on August 15–16.",
            .comiket,
            "navigation",
            "https://x.com/comiketofficial/status/2087798510016208907",
            "haneda airport limousine bus 羽田空港 リムジンバス 臨時便",
            eventNumber: 108
        ),
        resource(
            "tokyo-brt-c108",
            .travel,
            "Tokyo BRT C108 extra service",
            "Temporary extra service between Shimbashi and Kokusai-tenjijo.",
            .transitOperator,
            "calendar-clock",
            "https://tokyo-brt.co.jp/caution/547",
            "brt 新橋 国際展示場 臨時便 バス",
            eventNumber: 108
        ),
        resource(
            "toei-bus",
            .travel,
            "Toei Bus live information",
            "Live service and arrival information for Tokyo metropolitan buses.",
            .transitOperator,
            "radio-tower",
            "https://tobus.jp/",
            "toei bus 都営バス 運行情報 到着"
        ),
        resource(
            "comiket-heatstroke",
            .safety,
            "Official heatstroke guidance",
            "Hydration, rest, cooling, and the warning signs to watch for.",
            .comiket,
            "briefcase-medical",
            "https://www.comiket.co.jp/info-a/Heatstroke.html",
            "heat heatstroke hydration cooling 熱中症 水分 塩分 冷却 休憩",
            season: .summer
        ),
        resource(
            "jma-tokyo-weather",
            .safety,
            "Tokyo weather forecast",
            "The Japan Meteorological Agency's current forecast for the Tokyo area.",
            .publicAgency,
            "umbrella",
            "https://www.data.jma.go.jp/multi/yoho/yoho_detail.html?code=130010&lang=jp",
            "jma weather rain temperature 気象庁 天気 雨 気温"
        ),
        resource(
            "environment-wbgt",
            .safety,
            "Tokyo heat index (WBGT)",
            "Current and forecast heat-risk levels from Japan's Ministry of the Environment.",
            .publicAgency,
            "triangle-alert",
            "https://www.wbgt.env.go.jp/sp/wbgt_data.php?region=03&tab=td",
            "wbgt heat alert 暑さ指数 環境省 熱中症警戒アラート",
            season: .summer
        ),
        resource(
            "big-sight-first-aid",
            .safety,
            "First aid and AED information",
            "Venue guidance on first-aid rooms, AEDs, and when to seek medical care.",
            .bigSight,
            "briefcase-medical",
            "https://www.bigsight.jp/organizer/faq/",
            "first aid aed doctor medicine 救護室 医師 看護師 医薬品"
        ),
        resource(
            "c108-international",
            .international,
            "C108 international participant guide",
            "English admission, cosplay, hall, genre, and visitor information.",
            .comiket,
            "globe",
            "https://www.comiket.co.jp/info-a/TAFO/C108TAFO/index.html",
            "english overseas foreign international 英語 海外 参加",
            eventNumber: 108
        ),
        resource(
            "c109-international",
            .international,
            LocalizedStringResource("C109 international participant guide", table: "Profile"),
            "English admission, cosplay, hall, genre, and visitor information.",
            .comiket,
            "globe",
            "https://www.comiket.co.jp/info-a/TAFO/C109TAFO/index.html",
            "english overseas foreign international 英語 海外 参加",
            eventNumber: 109
        ),
        resource(
            "c109-tickets-english",
            .international,
            LocalizedStringResource("C109 tickets in English", table: "Profile"),
            LocalizedStringResource(
                "How overseas visitors buy, exchange, and use e-tickets.",
                table: "Profile"
            ),
            .comiket,
            "door-open",
            "https://www.comiket.co.jp/info-a/TAFO/C109TAFO/ticket.html",
            "english ticket e-ticket eplus qr exchange overseas 英語 チケット 引換",
            eventNumber: 109
        ),
        resource(
            "c109-international-map",
            .international,
            LocalizedStringResource("C109 International Information Map (PDF)", table: "Profile"),
            LocalizedStringResource(
                "The official English map of entrances, waiting lines, and routes.",
                table: "Profile"
            ),
            .comiket,
            "map",
            "https://www.comiket.co.jp/info-a/TAFO/C109TAFO/C109_InternationalMap.pdf",
            "english map entrance waiting line route 英語 地図 入場 待機列 pdf",
            eventNumber: 109
        ),
        resource(
            "beginner-guide-zh-hans",
            .international,
            "Beginner guide in Simplified Chinese",
            "Official preparation, packing, and day-of guidance in Simplified Chinese.",
            .comiket,
            "globe",
            "https://harenohi.comiket.co.jp/index.php/beginnersguide/beginnersguide-sc/",
            "simplified chinese 中文 简体 初心者 guide 中国語"
        ),
    ]

    static let sections: [ComiketToolboxSection] = ComiketToolboxResource.Category.allCases
        .compactMap {
            category in
            let matchingResources = Self.resources.filter { $0.category == category }
            return matchingResources.isEmpty
                ? nil
                : ComiketToolboxSection(category: category, resources: matchingResources)
        }

    static func sections(matching query: String) -> [ComiketToolboxSection] {
        sections.compactMap { section in
            let matches = section.resources.filter { $0.matches(query) }
            return matches.isEmpty
                ? nil
                : ComiketToolboxSection(category: section.category, resources: matches)
        }
    }

    /// Sections that apply to `edition`. Edition-specific links are left out when
    /// they belong to another event or when no edition is valid, and seasonal
    /// links when the edition is of the other season.
    static func sections(
        for edition: ComiketToolboxEdition?,
        matching query: String = ""
    ) -> [ComiketToolboxSection] {
        sections(matching: query).compactMap { section in
            let applicable = section.resources.filter { resource in
                (resource.eventNumber == nil || resource.eventNumber == edition?.eventNumber)
                    && (resource.season == nil || edition == nil || resource.season == edition?.season)
            }
            return applicable.isEmpty
                ? nil
                : ComiketToolboxSection(category: section.category, resources: applicable)
        }
    }

    private static func resource(
        _ id: String,
        _ category: ComiketToolboxResource.Category,
        _ title: LocalizedStringResource,
        _ summary: LocalizedStringResource,
        _ authority: ComiketToolboxResource.Authority,
        _ icon: String,
        _ url: String,
        _ searchTerms: String,
        eventNumber: Int? = nil,
        season: ComiketSeason? = nil
    ) -> ComiketToolboxResource {
        let resourceURL = makeURL(url)
        // The authority label tells people whose word a link is, so it must match the host.
        assert(
            ComiketToolboxResource.Authority.expected(for: resourceURL) == authority,
            "Toolbox resource \(id) has authority \(authority) but links to \(resourceURL)"
        )
        return ComiketToolboxResource(
            id: id,
            category: category,
            title: title,
            summary: summary,
            authority: authority,
            icon: icon,
            url: resourceURL,
            searchTerms: searchTerms,
            eventNumber: eventNumber,
            season: season
        )
    }

    /// The links with `ids`, in that order.
    static func resources(ids: [String]) -> [ComiketToolboxResource] {
        ids.compactMap { id in resources.first { $0.id == id } }
    }

    private static func makeURL(_ value: String) -> URL {
        guard let url = URL(string: value) else {
            preconditionFailure("Invalid toolbox URL: \(value)")
        }
        return url
    }
}

struct ComiketChecklistItem: Identifiable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let icon: String
}

enum ComiketChecklistCatalog {
    /// The checklist of a Comiket: the December list packs for the cold
    /// outdoor queue where the August list packs for the heat.
    static func items(eventNumber: Int) -> [ComiketChecklistItem] {
        guard ComiketSeason(eventNumber: eventNumber) == .winter else { return items }
        return items.map { $0.id == "heat" ? cold : $0 }
    }

    static let cold = ComiketChecklistItem(
        id: "cold",
        title: LocalizedStringResource("Cold protection", table: "Profile"),
        detail: LocalizedStringResource(
            "Dress in layers and pack gloves and hand warmers for the outdoor queue.",
            table: "Profile"
        ),
        icon: "triangle-alert"
    )

    static let items: [ComiketChecklistItem] = [
        item(
            "admission", "Ticket or wristband", "Check the correct day and entry type.", "door-open"
        ),
        item(
            "identification", "Photo ID",
            "Bring the original ID required by your ticket or purchases.", "circle-user"),
        item(
            "phone-power", "Phone and power bank",
            "Charge both before leaving and save key information offline.", "smartphone"),
        item(
            "water-salt", "Water and electrolytes",
            "Carry enough to drink for the whole day.", "droplet"),
        item(
            "heat", "Heat protection", "Pack a hat, sunscreen, cooling items, and a towel.",
            "triangle-alert"),
        item(
            "medicine", "Regular medicine", "The venue first-aid rooms do not provide medicine.",
            "pill"),
        item(
            "transit", "Charged transit IC card", "Top it up before reaching the crowded stations.",
            "credit-card"),
        item(
            "cash", "Small cash and coins", "Exact payment keeps circle transactions quick.",
            "coins"),
        item(
            "offline-plan", "Offline circle list and maps",
            "Save your priorities in case mobile service is congested.", "map"),
        item(
            "bags", "Strong shopping bags", "Protect purchases without blocking crowded aisles.",
            "shopping-cart"),
        item(
            "weather", "Weather and rain gear", "Check the forecast again before departure.",
            "umbrella"),
    ]

    private static func item(
        _ id: String,
        _ title: LocalizedStringResource,
        _ detail: LocalizedStringResource,
        _ icon: String
    ) -> ComiketChecklistItem {
        ComiketChecklistItem(id: id, title: title, detail: detail, icon: icon)
    }
}

@MainActor
@Observable
final class ComiketChecklistStore {
    /// Ticks are kept per Comiket, so last summer's ticks do not carry over.
    /// The checklist without an open catalog uses event 0.
    static func completedKey(eventNumber: Int) -> String {
        "comiket.toolbox.checklist.completed.v2.c\(eventNumber)"
    }

    let eventNumber: Int
    let items: [ComiketChecklistItem]
    private let defaults: UserDefaults
    private let completedKey: String
    private(set) var completedIDs: Set<String>

    init(eventNumber: Int, defaults: UserDefaults = .standard) {
        self.eventNumber = eventNumber
        self.defaults = defaults
        items = ComiketChecklistCatalog.items(eventNumber: eventNumber)
        completedKey = Self.completedKey(eventNumber: eventNumber)
        let knownIDs = Set(items.map(\.id))
        let storedIDs = Set(defaults.stringArray(forKey: completedKey) ?? [])
        completedIDs = storedIDs.intersection(knownIDs)
    }

    var completedCount: Int { completedIDs.count }
    var totalCount: Int { items.count }

    func isCompleted(_ item: ComiketChecklistItem) -> Bool {
        completedIDs.contains(item.id)
    }

    func setCompleted(_ completed: Bool, for item: ComiketChecklistItem) {
        if completed {
            completedIDs.insert(item.id)
        } else {
            completedIDs.remove(item.id)
        }
        persist()
    }

    func reset() {
        completedIDs.removeAll()
        persist()
    }

    private func persist() {
        defaults.set(completedIDs.sorted(), forKey: completedKey)
    }
}
