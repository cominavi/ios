import SwiftUI

/// What the accessory needs from outside a plan: the Circle screen on
/// screen and the circles you put Later today, kept on this device only
/// (design §5.5).
@MainActor
@Observable
final class SharedPlanNextCircleState {
    struct Stop: Equatable {
        let planID: String
        let wcID: Int
    }

    /// The Circle screen at the top of the Shared Plans stack, if any.
    var visibleCircle: Stop?
    private var laterCache: [String: [Int]] = [:]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func later(planID: String, me: String, day: Int) -> [Int] {
        let key = Self.key(planID: planID, me: me, day: day)
        if let cached = laterCache[key] { return cached }
        let stored = defaults.array(forKey: key) as? [Int] ?? []
        laterCache[key] = stored
        return stored
    }

    func putLater(_ wcID: Int, planID: String, me: String, day: Int) {
        let key = Self.key(planID: planID, me: me, day: day)
        let later = SharedPlanNextCircle.deferring(wcID, in: later(planID: planID, me: me, day: day))
        laterCache[key] = later
        defaults.set(later, forKey: key)
    }

    private static func key(planID: String, me: String, day: Int) -> String {
        "SharedPlanNextCircle.later.\(me).\(planID).\(day)"
    }
}

/// The next circle at the thumb (design §5.5): one tap target with the
/// circle, where it is and how many you buy there, and **Later**.
struct SharedPlanNextCircleBar: View {
    let model: SharedPlanPlanModel
    let day: Int
    let state: SharedPlanNextCircleState
    /// The tab bar is minimized and the accessory sits inline beside it.
    var isInline = false
    /// Opens the circle, or the To Buy lens when nothing is left.
    let open: (SharedPlanNextCircle) -> Void

    var body: some View {
        if let me = model.me, let board = model.board {
            let pick = SharedPlanNextCircle.pick(
                board: board,
                day: day,
                me: me,
                later: state.later(planID: model.planID, me: me, day: day),
                visible: state.visibleCircle?.planID == model.planID ? state.visibleCircle?.wcID : nil
            )
            content(pick, me: me)
        }
    }

    private func content(_ pick: SharedPlanNextCircle, me: String) -> some View {
        HStack(spacing: 12) {
            Button {
                open(pick)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isNothingLeft(pick) ? "checkmark.circle" : "bag")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(pick))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if !isInline, let subtitle = subtitle(pick) {
                            Text(subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel(pick))
            .accessibilityActions {
                if case let .circle(wcID, _, _) = pick {
                    Button(String(localized: "Later", table: "SharedPlans", comment: "Next-circle accessory: move this circle to the end of today's order")) {
                        later(wcID, me: me)
                    }
                }
            }

            if case let .circle(wcID, _, _) = pick, !isInline {
                Button(String(localized: "Later", table: "SharedPlans", comment: "Next-circle accessory: move this circle to the end of today's order")) {
                    later(wcID, me: me)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(.primary)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, isInline ? 16 : 10)
        .frame(maxWidth: .infinity, minHeight: 44)
        .animation(.snappy, value: pick)
    }

    private func isNothingLeft(_ pick: SharedPlanNextCircle) -> Bool {
        if case .nothingLeft = pick { return true }
        return false
    }

    private func later(_ wcID: Int, me: String) {
        state.putLater(wcID, planID: model.planID, me: me, day: day)
    }

    private func title(_ pick: SharedPlanNextCircle) -> String {
        switch pick {
        case let .circle(wcID, _, isAfterVisible):
            let name = model.circleName(wcID)
            if !isAfterVisible, state.visibleCircle == .init(planID: model.planID, wcID: wcID) {
                return String(localized: "Last stop today: \(name)", table: "SharedPlans", comment: "Next-circle accessory on the Circle screen of the only circle left to buy at today")
            }
            return isAfterVisible
                ? String(localized: "After this: \(name)", table: "SharedPlans", comment: "Next-circle accessory on a Circle screen: the circle after this one")
                : String(localized: "Next: \(name)", table: "SharedPlans", comment: "Next-circle accessory: the next circle to walk to")
        case let .nothingLeft(bought) where bought > 0:
            return String(localized: "Nothing left to buy today · \(bought) bought", table: "SharedPlans", comment: "Next-circle accessory when everything on your list today is bought or sold out")
        case .nothingLeft:
            return String(localized: "Nothing to buy today", table: "SharedPlans", comment: "Next-circle accessory when you are buying nothing today")
        }
    }

    private func subtitle(_ pick: SharedPlanNextCircle) -> String? {
        guard case let .circle(wcID, toBuy, _) = pick else { return nil }
        let count = String(localized: "\(toBuy) to buy", table: "SharedPlans", comment: "Next-circle accessory: copies you buy at this circle")
        guard let space = model.catalog(wcID)?.space else { return count }
        return space + SharedPlanText.separator + count
    }

    private func accessibilityLabel(_ pick: SharedPlanNextCircle) -> String {
        guard case let .circle(wcID, _, isAfterVisible) = pick else { return title(pick) }
        let isPlainNext = !isAfterVisible && state.visibleCircle != .init(planID: model.planID, wcID: wcID)
        let name = isPlainNext
            ? String(localized: "Next circle: \(model.circleName(wcID))", table: "SharedPlans", comment: "VoiceOver: the next-circle accessory")
            : title(pick)
        return [name, subtitle(pick)].compactMap(\.self).joined(separator: ", ")
    }
}

/// The accessory's place on iOS 26: under every tab, beside the tab bar
/// when it is minimized.
@available(iOS 26.0, *)
struct SharedPlanNextCircleAccessoryContent: View {
    let model: SharedPlanPlanModel
    let day: Int
    let state: SharedPlanNextCircleState
    let open: (SharedPlanNextCircle) -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        SharedPlanNextCircleBar(
            model: model,
            day: day,
            state: state,
            isInline: placement == .inline,
            open: open
        )
    }
}
