import SwiftUI

/// A plan's Circle screen pushed from a circle's detail page. It keeps its
/// own model and holds the plan's sync while it is open.
struct SharedPlanCircleBridge: View {
    let store: SharedPlanStore
    let planID: String
    let wcID: Int
    let currentUserID: String
    let catalogDataSource: CirclemsDataSource?

    @State private var model: SharedPlanPlanModel?
    @State private var addsItem = false

    var body: some View {
        Group {
            if let model {
                SharedPlanCircleScreen(model: model, wcID: wcID) { _ in
                    addsItem = true
                }
                .sheet(isPresented: $addsItem) {
                    SharedPlanAddItemSheet(model: model, wcID: wcID)
                }
            } else {
                SharedPlanSkeleton()
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .task {
            let model = model ?? SharedPlanPlanModel(
                store: store,
                planID: planID,
                me: currentUserID,
                directory: SharedPlanCatalogDirectory(),
                catalogDataSource: catalogDataSource
            )
            self.model = model
            async let loaded: Void = model.load()
            async let held: Void = store.holdSync(planID: planID)
            _ = await (loaded, held)
        }
    }
}

/// One item of a plan at this circle, on the circle's detail page: the
/// name, the price and the item's status.
struct SharedPlanCircleDetailItemRow: View {
    let need: SharedPlanPurchaseNeed

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: need.itemName)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let unitPrice = need.unitPrice {
                    Text(verbatim: SharedPlanText.yen(unitPrice))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text(verbatim: status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The row is a plain-style link; without a shape only its text
        // answers a tap.
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        guard need.fulfilledQuantity > 0 else {
            return String(localized: "Wanted: \(need.wantedQuantity)", table: "SharedPlans", comment: "Circle detail, under an item of a plan: how many copies are wanted")
        }
        return String(localized: "Bought \(need.fulfilledQuantity) of \(need.wantedQuantity)", table: "SharedPlans", comment: "Circle detail, under an item of a plan: how many of the wanted copies are bought")
    }
}
