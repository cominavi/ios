import SwiftUI

/// Dates, times and lists as the Profile pages write them.
enum ProfileFormatting {
    /// "Today 14:02", "Yesterday 09:10", or "Aug 2 14:02".
    static func relativeDayAndTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        switch RelativeDay(date, now: now, calendar: calendar) {
        case .today: return String(localized: "Today \(time)", table: "Profile")
        case .yesterday: return String(localized: "Yesterday \(time)", table: "Profile")
        case .earlier: return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
    }

    /// "Today", "Yesterday", or "Aug 2" / 「8月2日」: the day of
    /// `relativeDayAndTime`, for a line too short for the time.
    static func relativeDay(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch RelativeDay(date, now: now, calendar: calendar) {
        case .today: String(localized: "Today", table: "Profile")
        case .yesterday: String(localized: "Yesterday", table: "Profile")
        case .earlier: date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    /// The parts on one line with the separator the language uses: " · ",
    /// 「・」 in Japanese. Empty parts are left out.
    static func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.reduce(into: "") { joined, part in
            joined = joined.isEmpty ? part : String(localized: "\(joined) · \(part)", table: "Profile")
        }
    }

    private enum RelativeDay {
        case today, yesterday, earlier

        init(_ date: Date, now: Date, calendar: Calendar) {
            if calendar.isDate(date, inSameDayAs: now) {
                self = .today
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                      calendar.isDate(date, inSameDayAs: yesterday)
            {
                self = .yesterday
            } else {
                self = .earlier
            }
        }
    }
}

/// Short parts on one line with the language's separator when they fit,
/// otherwise one part per line, so no line ends in a separator.
struct ProfileSeparatedText: View {
    let parts: [String]

    var body: some View {
        let parts = parts.filter { !$0.isEmpty }
        // Text only, so building both candidates costs nothing. Avoid ForEach
        // inside ViewThatFits: SwiftUI can evaluate ForEachState.item off the
        // main actor during layout, tripping Swift 6's @MainActor assertion
        // (Sentry COMINAVI-17).
        ViewThatFits(in: .horizontal) {
            Text(ProfileFormatting.joined(parts))
                .lineLimit(1)
            Text(parts.joined(separator: "\n"))
                .multilineTextAlignment(.leading)
        }
    }
}
