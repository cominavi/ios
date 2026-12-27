import SwiftUI
import UIKit

/// Requests from outside the Shared Plans tab (design §4.2): open a plan
/// after joining it, a circle from circle detail, or what a notification
/// was about. The shell switches to
/// the tab; the tab carries the request out and clears it.
@MainActor
@Observable
final class SharedPlanRouter {
    enum Request: Equatable {
        /// Select the plan, even one for another Comiket. `joinedName` shows
        /// the toast "You joined Summer run".
        case plan(id: String, joinedName: String?)
        /// Select the plan and push the circle's screen.
        case circle(planID: String, wcID: Int)
        /// Select the plan and open the event's circle, with its item or
        /// question on top (a tapped push notification).
        case event(planID: String, eventID: String, source: NotificationSource)
        /// Select the plan on its To Buy lens (the accessory with nothing
        /// left, §5.5).
        case toBuy(planID: String)

        var notificationSource: NotificationSource? {
            if case let .event(_, _, source) = self { return source }
            return nil
        }

        var planID: String {
            switch self {
            case let .plan(id, _): id
            case let .circle(planID, _): planID
            case let .event(planID, _, _): planID
            case let .toBuy(planID): planID
            }
        }
    }

    private(set) var request: Request?
    /// Changes with every request, so the shell switches tabs each time.
    private(set) var generation = 0

    func open(_ request: Request) {
        self.request = request
        generation += 1
    }

    /// The request, once; nil after.
    func take() -> Request? {
        defer { request = nil }
        return request
    }
}

/// What became of a request whose plan is not in the plan list (§4.2).
enum SharedPlanMissingPlan: Equatable, Sendable {
    /// The plan came with the server's list.
    case found
    /// The server's list came without the plan: you are not in it anymore.
    case gone
    /// The list could not be fetched, so nothing is known about the plan.
    case unknown

    /// Asks the server for the plan list once. The list on the device can
    /// be older than the request, such as a push about a plan you joined
    /// on another device.
    @MainActor
    static func lookUp(planID: String, in store: SharedPlanStore) async -> SharedPlanMissingPlan {
        let listIsCurrent = await store.refreshPlansForDecision()
        if store.plans.contains(where: { $0.id == planID }) { return .found }
        return listIsCurrent ? .gone : .unknown
    }

    /// What the toast says when the request cannot open; nil when it can.
    var message: String? {
        switch self {
        case .found:
            nil
        case .gone:
            String(localized: "You can no longer open this plan", table: "SharedPlans", comment: "Toast after a tap on a notification whose plan is not among your plans anymore")
        case .unknown:
            String(localized: "Couldn't load your plans", table: "SharedPlans", comment: "Shared Plans tab when the plan list could not be fetched and none is stored")
        }
    }
}

/// A sheet presented from the app's root waits until whatever sheet or
/// cover is on screen has finished dismissing (dx §12.2 #12), because two
/// presentations cannot animate at once and SwiftUI drops the second.
@MainActor
enum SharedPlanPresentationGate {
    static var isPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    /// Returns once nothing is presented.
    static func waitUntilClear() async {
        while isPresenting, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Runs `show` once nothing is presented. A toast attaches to the view
    /// of the topmost view controller, so a toast shown while a sheet is
    /// closing leaves the screen with the sheet, unseen. One at a time: a
    /// toast removes the one on screen, and two that waited for the same
    /// sheet would come together.
    static func whenClear(_ show: @escaping @MainActor () -> Void) {
        let previous = lastToast
        lastToast = Task { @MainActor in
            await previous?.value
            await waitUntilClear()
            show()
            try? await Task.sleep(for: AppToast.timeOnScreen)
        }
    }

    private static var lastToast: Task<Void, Never>?
}
