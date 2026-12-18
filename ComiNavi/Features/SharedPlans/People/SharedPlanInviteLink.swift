import Foundation

/// How long a new invite link works: the "Link Works Until" menu (design
/// §5.14).
enum SharedPlanInviteLinkDuration: String, CaseIterable, Identifiable, Sendable {
    case oneDay
    case oneWeek
    case untilEventEnds
    case thirtyDays
    case ninetyDays

    var id: String { rawValue }

    /// When a link made at `now` stops working.
    func expiry(from now: Date, lastEventDay: DateComponents?) -> Date {
        switch self {
        case .oneDay: now.addingTimeInterval(SharedPlanInviteLink.day)
        case .oneWeek: now.addingTimeInterval(7 * SharedPlanInviteLink.day)
        case .untilEventEnds: SharedPlanInviteLink.untilEventEnds(lastEventDay: lastEventDay, now: now)
        case .thirtyDays: now.addingTimeInterval(30 * SharedPlanInviteLink.day)
        case .ninetyDays: now.addingTimeInterval(90 * SharedPlanInviteLink.day)
        }
    }

    /// The menu's choices. Once the last event day has passed, "Until the
    /// Event Ends" would mean a week, the same as 1 Week, so it is left out.
    static func choices(lastEventDay: DateComponents?, now: Date) -> [Self] {
        SharedPlanInviteLink.isEventOver(lastEventDay: lastEventDay, now: now)
            ? allCases.filter { $0 != .untilEventEnds }
            : allCases
    }

    /// What the menu shows before a link exists.
    static func defaultChoice(lastEventDay: DateComponents?, now: Date) -> Self {
        choices(lastEventDay: lastEventDay, now: now).contains(.untilEventEnds) ? .untilEventEnds : .oneWeek
    }

    /// The choice a link was most likely made with: the one of `choices`
    /// whose expiry, counted from when the link was made, is nearest to the
    /// link's.
    static func closest(
        toLinkMadeAt createdAt: Date,
        expiringAt expiresAt: Date,
        lastEventDay: DateComponents?,
        among choices: [Self] = allCases
    ) -> Self {
        choices.min { lhs, rhs in
            abs(lhs.expiry(from: createdAt, lastEventDay: lastEventDay).timeIntervalSince(expiresAt))
                < abs(rhs.expiry(from: createdAt, lastEventDay: lastEventDay).timeIntervalSince(expiresAt))
        } ?? .oneWeek
    }
}

/// The rules of your invite link (design §5.14): one link per member per
/// plan, reused while it has a day left, made again when it has not.
enum SharedPlanInviteLink {
    static let day: TimeInterval = 24 * 60 * 60
    /// A link with less than this left is not shared again.
    static let reuseMargin: TimeInterval = day
    /// A plan holds at most this many people.
    static let memberLimit = 50

    private static var venueCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return calendar
    }

    /// The plan's last event day is known and over in Tokyo.
    static func isEventOver(lastEventDay: DateComponents?, now: Date) -> Bool {
        let calendar = venueCalendar
        guard let lastEventDay,
              let lastDay = calendar.date(from: DateComponents(
                  year: lastEventDay.year,
                  month: lastEventDay.month,
                  day: lastEventDay.day
              ))
        else { return false }
        return lastDay < calendar.startOfDay(for: now)
    }

    /// The end of the day after the plan's last event day in Tokyo, at most
    /// 90 days from now. Seven days when the dates are unknown or the event
    /// is over.
    static func untilEventEnds(lastEventDay: DateComponents?, now: Date) -> Date {
        let calendar = venueCalendar
        guard let lastEventDay,
              let lastDay = calendar.date(from: DateComponents(
                  year: lastEventDay.year,
                  month: lastEventDay.month,
                  day: lastEventDay.day
              )),
              lastDay >= calendar.startOfDay(for: now),
              let end = calendar.date(byAdding: .day, value: 2, to: lastDay)
        else { return now.addingTimeInterval(7 * day) }
        return min(end, now.addingTimeInterval(90 * day))
    }

    /// The link to share: the newest one you made for this plan that has a
    /// day left and that the server has not reported revoked.
    static func reusable(
        _ created: some Collection<SharedPlanCreatedInvitation>,
        planID: String,
        invitations: [SharedPlanInvitation],
        now: Date
    ) -> SharedPlanCreatedInvitation? {
        let revoked = Set(invitations.filter { $0.revokedAt != nil }.map(\.invitationID))
        return created
            .filter {
                $0.planID == planID
                    && !revoked.contains($0.invitationID)
                    && $0.expiresAt.timeIntervalSince(now) >= reuseMargin
            }
            .max { $0.expiresAt < $1.expiresAt }
    }

    /// The links of yours to stop when `current` replaces them.
    static func superseded(
        _ created: some Collection<SharedPlanCreatedInvitation>,
        planID: String,
        keeping current: SharedPlanCreatedInvitation?
    ) -> [SharedPlanCreatedInvitation] {
        created.filter { $0.planID == planID && $0.invitationID != current?.invitationID }
    }

    /// "Join my Comiket plan “Summer run” on ComiNavi".
    static func message(planName: String) -> String {
        String(
            localized: "Join my Comiket plan “\(planName)” on ComiNavi",
            table: "SharedPlans",
            comment: "Text shared with an invite link; the argument is the plan name"
        )
    }

    /// The one text item that the share sheet sends: the message, then the
    /// link on its own line. A URL item beside a message is two items, and
    /// Copy keeps only the message, so the link is lost.
    static func shareText(planName: String, url: URL) -> String {
        message(planName: planName) + "\n" + url.absoluteString
    }
}
