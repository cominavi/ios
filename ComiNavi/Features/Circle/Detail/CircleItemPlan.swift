import UIKit

/// Read once for the page in SwiftUI, so changes to the current plan and
/// board update the UIKit buttons without a board lookup for every row.
@MainActor
struct CircleItemPlan {
    private let availability: CircleDetailActionsView.PlanAvailability
    private let onSignIn: () -> Void
    private let current: SharedPlan?
    private let circle: SharedPlanBoard.Circle?
    private let hasOtherPlans: Bool

    init?(availability: CircleDetailActionsView.PlanAvailability, onSignIn: @escaping () -> Void) {
        if case .hidden = availability { return nil }
        self.onSignIn = onSignIn
        if case let .available(detail) = availability {
            self.availability = detail.store.isLoaded ? availability : .unavailable
            current = detail.currentPlan
            circle = current.flatMap { detail.menuCircle(in: $0.id) }
            hasOtherPlans = detail.plans.count > 1
        } else {
            self.availability = availability
            current = nil
            circle = nil
            hasOtherPlans = false
        }
    }

    func configure(_ button: UIButton, for item: SharedPlanMenuItem) {
        button.menu = nil
        button.isEnabled = true
        button.accessibilityHint = nil
        var inPlan = false
        let identifier = UIAction.Identifier("shinagaki-plan")
        button.removeAction(identifiedBy: identifier, for: .primaryActionTriggered)
        switch availability {
        case .hidden, .unavailable:
            button.isEnabled = false
        case .signedOut:
            button.accessibilityHint = String(localized: "Opens sign-in")
            button.addAction(UIAction(identifier: identifier) { [onSignIn] _ in onSignIn() }, for: .primaryActionTriggered)
        case let .available(detail):
            inPlan = item.existing(in: circle, me: detail.me) != nil
            button.addAction(UIAction(identifier: identifier) { [weak detail] _ in
                detail?.quickAdd(item)
            }, for: .primaryActionTriggered)
            if hasOtherPlans {
                button.accessibilityHint = String(localized: "Touch and hold to choose another plan.", table: "SharedPlans", comment: "Item list button hint")
                button.menu = UIMenu(children: [
                    UIDeferredMenuElement.uncached { [weak detail] completion in
                        guard let detail else { return completion([]) }
                        completion(detail.plans.map { plan in
                            let exists = item.existing(in: detail.menuCircle(in: plan.id), me: detail.me) != nil
                            let title = exists
                                ? String(localized: "Open in \(plan.name)", table: "SharedPlans", comment: "Circle detail: open this circle in the plan; the argument is the plan's name")
                                : String(localized: "Add to \(plan.name)", table: "SharedPlans", comment: "Add to Plan sheet title; the argument is the plan's name")
                            return UIAction(title: title, image: UIImage(systemName: exists ? "checkmark.circle" : "plus")) { [weak detail] _ in
                                detail?.quickAdd(item, to: plan.id)
                            }
                        })
                    },
                ])
            }
        }
        button.setImage(UIImage(systemName: inPlan ? "checkmark.circle.fill" : "plus.circle"), for: .normal)
        button.accessibilityLabel = inPlan
            ? String(localized: "In Plan", table: "SharedPlans", comment: "Add to Plan and circle detail: this circle is already in the plan")
            : String(localized: "Add to Plan", table: "SharedPlans", comment: "Circle detail button")
        button.accessibilityValue = [item.name, current?.name].compactMap { $0 }.joined(separator: ", ")
    }
}
