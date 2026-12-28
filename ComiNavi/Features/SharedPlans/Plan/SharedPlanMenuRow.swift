import SwiftUI

struct SharedPlanMenuRow: View {
    let item: ShinagakiItemList.Item
    let action: ShinagakiItemList.Item.PlanAction
    let addingForTeammate: Bool
    let canAdd: Bool
    let customize: () -> Void
    let add: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 8) {
            Button(action: customize) {
                VStack(alignment: .leading, spacing: 4) {
                    let layout = size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                    layout {
                        Text(item.name ?? String(localized: "Set"))
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let price = ShinagakiItemText.price(of: item) {
                            Text(price)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .layoutPriority(1)
                        }
                    }
                    let details = ShinagakiItemText.details(of: item)
                    if item.isNew {
                        Text("New")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.sharedPlanAccentText)
                    }
                    if !details.isEmpty {
                        Text(details.joined(separator: "\n"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Fills in the name and price", tableName: "SharedPlans", comment: "Hint for tapping a parsed item to customize it"))
            .accessibilityIdentifier("shared-plan-menu-item")

            Button(action: add) {
                Image(systemName: action == .inPlan ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(!canAdd || action == .inPlan)
            .accessibilityLabel(actionLabel)
            .accessibilityValue(Text(item.planName))
            .accessibilityIdentifier("shared-plan-menu-add")
        }
    }

    private var actionLabel: Text {
        switch action {
        case .meToo where !addingForTeammate:
            Text("Me Too", tableName: "SharedPlans")
        case .add, .meToo:
            Text("Add", tableName: "SharedPlans")
        case .inPlan:
            Text("In Plan", tableName: "SharedPlans")
        }
    }
}
