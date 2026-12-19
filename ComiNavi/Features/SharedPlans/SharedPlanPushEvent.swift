import Foundation
import UserNotifications

/// The Shared Plan part of a push notification (design §9 item 6): the
/// server sends `cominavi: {version: 1, kind: "sharedPlanEvent", eventID,
/// planID, eventType, payloadVersion}` beside `aps`.
struct SharedPlanPushEvent: Equatable, Sendable {
    let planID: String
    let eventID: String

    /// The category of every plan alert, as the server names it. It says what
    /// a stack of them, or one with hidden previews, is about.
    static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: "shared-plan",
            actions: [],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: String(localized: "Changes in a Shared Plan", table: "Profile"),
            categorySummaryFormat: String(localized: "%u more plan changes", table: "Profile"),
            options: [.hiddenPreviewsShowTitle]
        )
    }

    /// Nil for any other notification, or a version this app does not read.
    static func parse(_ userInfo: [AnyHashable: Any]) -> SharedPlanPushEvent? {
        guard let cominavi = userInfo["cominavi"] as? [String: Any],
              Self.integer(cominavi["version"]) == 1,
              cominavi["kind"] as? String == "sharedPlanEvent",
              let planID = Self.identifier(cominavi["planID"]),
              let eventID = Self.identifier(cominavi["eventID"])
        else { return nil }
        return SharedPlanPushEvent(planID: planID, eventID: eventID)
    }

    /// IDs arrive as strings; a number is read as its decimal string.
    private static func identifier(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }
}

extension SharedPlanActivity {
    /// Where one inbox event opens, as a line of its own would (§4.2): the
    /// circle, its item, or its question. A question that was settled since
    /// still opens its circle.
    static func target(
        eventID: String,
        notifications: [SharedPlanNotificationItem],
        ledger: [SharedPlanBoardSource.LedgerEntry]
    ) -> Target? {
        guard let notification = notifications.first(where: { $0.id == eventID }) else { return nil }
        var conflictIDs: Set<String> = []
        if case let .conflict(conflict) = notification.payload { conflictIDs.insert(conflict.conflictID) }
        let events = events(
            [notification],
            planID: notification.planID,
            ledger: ledger,
            me: nil,
            openConflictIDs: conflictIDs
        )
        return events.first.flatMap { Group(events: [$0]).target }
    }
}
