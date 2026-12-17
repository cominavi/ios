import Observation
import UIKit

/// The favorite and shared plan actions under the circle page's header.
@MainActor
final class CircleDetailActionsView: UIView {
    enum PlanAvailability {
        case available(SharedPlanCircleDetailModel)
        /// The circle's public ID is still loading.
        case unavailable
        case signedOut
        /// "Circle Page" from inside a plan.
        case hidden
    }

    struct Content {
        var isFavorite: Bool
        var isFavoriteUnavailable: Bool
        var plan: PlanAvailability
    }

    var onToggleFavorite: () -> Void = {}
    var onSignIn: () -> Void = {}

    private let stack = UIStackView()
    private let row = UIAdaptiveButtonRow(spacing: Spacing.small)
    private let favoriteButton = UIActionButton(style: .secondary)
    private let planButton = UIActionButton(style: .secondary)
    private let unavailableNote = UILabel()
    private var plan: PlanAvailability = .hidden
    private var observedModel: SharedPlanCircleDetailModel?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "circle-detail-actions"
        accessibilityContainerType = .semanticGroup

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Spacing.small
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        stack.addArrangedSubview(row)

        unavailableNote.text = String(localized: "Favorites aren't available for this circle.")
        unavailableNote.font = UIFont.textStyle(.footnote, weight: .regular)
        unavailableNote.adjustsFontForContentSizeCategory = true
        unavailableNote.textColor = .secondaryLabel
        unavailableNote.numberOfLines = 0
        stack.addArrangedSubview(unavailableNote)

        favoriteButton.accessibilityHint = String(localized: "Adds or removes this circle from your favorites")
        favoriteButton.accessibilityIdentifier = "circle-favorite-action"
        favoriteButton.addAction(UIAction { [weak self] _ in self?.onToggleFavorite() }, for: .primaryActionTriggered)

        planButton.addAction(UIAction { [weak self] _ in self?.planTapped() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ content: Content) {
        // Favorite stays secondary: Add to Plan is the page's one lime
        // action (owner feedback 2026-12-18). The filled star says it is on.
        favoriteButton.style = .secondary
        favoriteButton.setTitle(
            content.isFavorite ? String(localized: "Favorited") : String(localized: "Favorite"),
            icon: content.isFavorite ? "star.fill" : "star"
        )
        favoriteButton.isEnabled = !content.isFavoriteUnavailable
        favoriteButton.isSelectedForAccessibility = content.isFavorite
        unavailableNote.isHidden = !content.isFavoriteUnavailable

        plan = content.plan
        if case .available(let model) = content.plan {
            if model !== observedModel {
                observedModel = model
                observe(model)
            }
        } else {
            observedModel = nil
            updatePlanButton()
        }
    }

    /// Follows the plan model, which changes on its own (the circle added to
    /// or removed from the current plan).
    private func observe(_ model: SharedPlanCircleDetailModel) {
        withObservationTracking {
            updatePlanButton()
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, model === self.observedModel else { return }
                self.observe(model)
            }
        }
    }

    private func updatePlanButton() {
        planButton.menu = nil
        planButton.showsMenuAsPrimaryAction = false
        planButton.isEnabled = true
        planButton.accessibilityHint = nil
        switch plan {
        case .hidden:
            row.setButtons([favoriteButton])
            return
        case .unavailable:
            planButton.style = .primary
            planButton.setTitle(String(localized: LocalizedStringResource("Add to Plan", table: "SharedPlans", comment: "Circle detail button")), icon: "cart.badge.plus")
            planButton.isEnabled = false
            planButton.accessibilityIdentifier = "circle-shared-plan-action"
        case .signedOut:
            // Signed out, the button says what plans are for and opens
            // sign-in, so no caption has to explain it.
            planButton.style = .secondary
            planButton.setTitle(String(localized: LocalizedStringResource("Plan with Friends", table: "SharedPlans", comment: "Circle detail button when signed out")), icon: "person.2")
            planButton.accessibilityHint = String(localized: "Opens sign-in")
            planButton.accessibilityIdentifier = "circle-shared-plan-action"
        case .available(let model):
            if let current = model.currentPlan, model.contains(planID: current.id) {
                planButton.style = .tinted
                planButton.setTitle(String(localized: LocalizedStringResource("In Plan", table: "SharedPlans", comment: "Add to Plan and circle detail: this circle is already in the plan")), icon: "checkmark.circle")
                planButton.accessibilityIdentifier = "circle-in-plan-action"
                // Built when it opens: building it reads the plan's model,
                // which loads and changes observed state, and doing that
                // inside the observation here looped forever.
                planButton.menu = UIMenu(children: [
                    UIDeferredMenuElement.uncached { [weak self, weak model] completion in
                        guard let self, let model else { return completion([]) }
                        completion(self.inPlanMenu(model, plan: current).children)
                    },
                ])
                planButton.showsMenuAsPrimaryAction = true
            } else {
                planButton.style = .primary
                planButton.setTitle(String(localized: LocalizedStringResource("Add to Plan", table: "SharedPlans", comment: "Circle detail button")), icon: "cart.badge.plus")
                planButton.accessibilityIdentifier = "circle-shared-plan-action"
            }
        }
        row.setButtons([favoriteButton, planButton])
    }

    private func planTapped() {
        switch plan {
        case .signedOut:
            onSignIn()
        case .available(let model):
            if let current = model.currentPlan, model.contains(planID: current.id) { return }
            model.add()
        case .unavailable, .hidden:
            break
        }
    }

    private func inPlanMenu(_ model: SharedPlanCircleDetailModel, plan: SharedPlan) -> UIMenu {
        let addItem = UIAction(
            title: String(localized: LocalizedStringResource("Add an Item", table: "SharedPlans", comment: "Row and sheet title: add an item at this circle")),
            image: UIImage(systemName: "plus")
        ) { [weak model] _ in
            model?.sheet = .addItem(planID: plan.id)
        }
        let open = UIAction(
            title: String(localized: LocalizedStringResource("Open in \(plan.name)", table: "SharedPlans", comment: "Circle detail: open this circle in the plan; the argument is the plan's name")),
            image: UIImage(systemName: "list.bullet.rectangle")
        ) { [weak model] _ in
            model?.open(plan.id)
        }
        let remove = UIAction(
            title: String(localized: LocalizedStringResource("Remove from Plan…", table: "SharedPlans", comment: "Action on a person or a circle")),
            image: UIImage(systemName: "minus.circle"),
            attributes: .destructive
        ) { [weak self, weak model] _ in
            guard let self, let model else { return }
            confirmRemoval(model, plan: plan)
        }
        if model.hasBoughtItems(in: plan.id) || model.model(plan.id).disabledReason != nil {
            remove.attributes.insert(.disabled)
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [addItem, open]),
            UIMenu(options: .displayInline, children: [remove]),
        ])
    }

    /// "Remove QP:flapper from Summer run?", anchored to the button.
    private func confirmRemoval(_ model: SharedPlanCircleDetailModel, plan: SharedPlan) {
        let alert = UIAlertController(
            title: String(localized: LocalizedStringResource("Remove \(model.circleName) from \(plan.name)?", table: "SharedPlans", comment: "Confirmation title; the arguments are a person or a circle, and the plan name")),
            message: model.hasItems(in: plan.id)
                ? String(localized: LocalizedStringResource("Its items leave the list for everyone.", table: "SharedPlans", comment: "Confirmation message when removing a circle that has items"))
                : nil,
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(
            title: String(localized: LocalizedStringResource("Remove from Plan", table: "SharedPlans", comment: "Confirmation button")),
            style: .destructive
        ) { [weak model] _ in
            model?.remove(from: plan)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = planButton
        alert.popoverPresentationController?.sourceRect = planButton.bounds
        window?.rootViewController?.topmostPresented.present(alert, animated: true)
    }
}

private extension UIViewController {
    var topmostPresented: UIViewController {
        presentedViewController?.topmostPresented ?? self
    }
}
