import SwiftUI

/// On the event's days the selected plan keeps syncing while the app is in
/// the foreground on any tab, so "Ren bought yours" is already on the device
/// when you open the plan (design §9.5). Control Centre and the lock
/// animation make the scene inactive for a moment; the session stays.
struct SharedPlanEventDaySyncHold: ViewModifier {
    let store: SharedPlanStore
    let comiket: Comiket?
    let userID: String?

    @Environment(\.scenePhase) private var scenePhase
    /// Bumped when the selected plan changes, so the hold follows it.
    @State private var preferenceGeneration = 0

    private struct HoldKey: Equatable {
        let planID: String
        let generation: Int
    }

    func body(content: Content) -> some View {
        content
            .task(id: holdKey) {
                guard let planID = holdKey?.planID else { return }
                await store.holdSync(planID: planID)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .sharedPlanPrimaryPlanDidChange)
            ) { _ in
                preferenceGeneration += 1
            }
    }

    private var holdKey: HoldKey? {
        guard scenePhase != .background,
              let comiket,
              let userID,
              Self.isEventDay(comiket.days, at: EventClock.now),
              let planID = SharedPlanPrimaryPlanPreference().planID(
                  userID: userID,
                  comiketNo: comiket.number
              ),
              let plan = store.plans.first(where: { $0.id == planID }),
              plan.lifecycle == .active,
              plan.role != .viewer
        else { return nil }
        return HoldKey(planID: planID, generation: preferenceGeneration)
    }

    /// Whether `date` falls on one of the event's days, in the venue's time
    /// zone (each day's own, Tokyo when the catalog gives none).
    static func isEventDay(_ days: [UFDSchema.Day], at date: Date) -> Bool {
        eventDay(days, at: date) != nil
    }

    /// The catalog day index that `date` falls on, if any.
    static func eventDay(_ days: [UFDSchema.Day], at date: Date) -> Int? {
        days.first { day in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = day.date.timeZone
                ?? TimeZone(identifier: "Asia/Tokyo")
                ?? .current
            let today = calendar.dateComponents([.year, .month, .day], from: date)
            return today.year == day.date.year
                && today.month == day.date.month
                && today.day == day.date.day
        }?.dayIndex
    }
}
