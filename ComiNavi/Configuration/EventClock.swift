import Foundation

/// The moment the app uses to decide which day it is: whether today is one
/// of the event's days, the plan's "Today · Day 1", and the next-circle
/// accessory. Times shown on events and marks stay real.
///
/// A Debug launch with `-cominavi-scenario-date 2024-08-11T10:30` moves it
/// to that moment in venue time (Asia/Tokyo) and lets it run on from there,
/// so a scenario can show an event day on any date. Release builds read the
/// real clock.
enum EventClock {
    static var now: Date { Date().addingTimeInterval(offset) }

    /// The venue's time zone, in which catalog days are dated.
    static let venueTimeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current

    private static let offset: TimeInterval = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-cominavi-scenario-date"),
              arguments.indices.contains(index + 1),
              let date = parse(arguments[index + 1])
        else { return 0 }
        return date.timeIntervalSinceNow
        #else
        return 0
        #endif
    }()

    /// `2024-08-11T10:30`, `2024-08-11T10:30:00` or `2024-08-11` in venue
    /// time, or a full ISO 8601 time with its own offset.
    static func parse(_ text: String) -> Date? {
        let withZone = ISO8601DateFormatter()
        if let date = withZone.date(from: text) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = venueTimeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
