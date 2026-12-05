import SwiftUI

/// A plan circle's state on the Map (design §5.20), as a glyph so it is
/// never told by colour alone.
enum SharedPlanMapMarker: String, Equatable, Sendable {
    /// You are buying something unbought here.
    case buying
    /// Something here needs a buyer.
    case needsBuyer
    /// Everything wanted here is bought.
    case allBought
    /// The circle, or everything still wanted here, is sold out.
    case soldOut

    var symbolName: String {
        switch self {
        case .buying: "bag"
        case .needsBuyer: "circle.dashed"
        case .allBought: "checkmark"
        case .soldOut: "xmark"
        }
    }

    /// Nil when there is nothing to tell: no wants yet, or others are
    /// buying everything still unbought.
    static func marker(for circle: SharedPlanBoard.Circle) -> SharedPlanMapMarker? {
        if circle.soldOut != nil { return .soldOut }
        let items = circle.items
        guard !items.isEmpty else { return nil }
        if items.contains(where: { $0.lenses.contains(.toBuy) }) { return .buying }
        if items.contains(where: { $0.lenses.contains(.needsBuyer) }) { return .needsBuyer }
        if items.allSatisfy({ $0.bought >= $0.wanted }) { return .allBought }
        if items.allSatisfy({ $0.bought >= $0.wanted || $0.soldOut != nil }) { return .soldOut }
        return nil
    }
}

extension SharedPlanBoard.Circle {
    /// Copies you are buying here that are not bought yet and not sold out.
    func copiesToBuy(me: String) -> Int {
        items.lazy.filter { $0.lenses.contains(.toBuy) }.reduce(0) { sum, item in
            sum + item.wants.reduce(0) { copies, want in
                guard want.remaining > 0, let buyer = want.buyer(me) else { return copies }
                return copies + min(buyer.unbought, want.remaining)
            }
        }
    }
}

/// The line the Map's selection sheet adds for a circle in the tab's
/// current plan (design §5.20): "2 items wanted here · You're buying 1"
/// with **Open in Plan**, which lands on its Circle screen.
struct SharedPlanMapSelectionCard: View {
    let eventNumber: Int
    /// The selected space's circles, A before B, with their names.
    let circles: [(wcID: Int, name: String)]
    /// Closes the Map's sheet before the tab changes.
    let dismiss: () -> Void
    var store: SharedPlanStore = AppData.sharedPlanStore
    var router: SharedPlanRouter = AppData.sharedPlanRouter
    var me: String? = AppData.profileStore.profile?.id

    /// The Map loads the plan's board when it draws the plan's circles, so
    /// the card reads it as it is.
    var body: some View {
        if let planID = SharedPlanPrimaryMapCircleProvider.primaryPlanID(
            store: store,
            userID: me,
            eventNumber: eventNumber
        ),
            let board = store.board(planID: planID, me: me)
        {
            let inPlan = board.circles.filter { circle in circles.contains { $0.wcID == circle.key.wcID } }
            ForEach(inPlan) { circle in
                row(circle, planID: planID, namesCircle: inPlan.count > 1)
            }
        }
    }

    private func row(_ circle: SharedPlanBoard.Circle, planID: String, namesCircle: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: SharedPlanMapMarker.marker(for: circle)?.symbolName ?? "list.bullet")
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(caption(circle, planID: planID, namesCircle: namesCircle))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(line(circle))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Button(String(localized: "Open in Plan", table: "SharedPlans", comment: "Map selection: open this circle in the Shared Plans tab")) {
                    dismiss()
                    router.open(.circle(planID: planID, wcID: circle.key.wcID))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .surface(.card)
        .accessibilityIdentifier("map-circle-shared-plan")
    }

    /// "Summer Run", or "smycke · Summer Run" when both circles of the
    /// space are in the plan.
    private func caption(_ circle: SharedPlanBoard.Circle, planID: String, namesCircle: Bool) -> String {
        let plan = store.plans.first { $0.id == planID }?.name ?? ""
        guard namesCircle, let name = circles.first(where: { $0.wcID == circle.key.wcID })?.name else { return plan }
        return name + SharedPlanText.separator + plan
    }

    private func line(_ circle: SharedPlanBoard.Circle) -> String {
        let count = circle.items.count
        let wanted = String(localized: "\(count) items wanted here", table: "SharedPlans", comment: "Map selection: how many items the plan wants at this circle")
        guard let me else { return wanted }
        let buying = circle.copiesToBuy(me: me)
        guard buying > 0 else { return wanted }
        return wanted + SharedPlanText.separator
            + String(localized: "You're buying \(buying)", table: "SharedPlans", comment: "Map selection: copies you buy at this circle")
    }
}
