import SwiftUI

extension SharedPlanBoard.Lens {
    var title: String {
        switch self {
        case .all: String(localized: "All", table: "SharedPlans", comment: "Lens: every item")
        case .toBuy: String(localized: "To Buy", table: "SharedPlans", comment: "Lens: items you are buying")
        case .needsBuyer: String(localized: "Needs a Buyer", table: "SharedPlans", comment: "Lens: items nobody is buying yet")
        }
    }
}

/// The three lens chips under the navigation bar (design §5.2.3). One
/// highlight slides between them; counts keep two digits of room so a
/// count gaining a digit never shifts the chips beside it.
struct SharedPlanLensBar: View {
    @Binding var lens: SharedPlanBoard.Lens
    let counts: SharedPlanBoard.LensCounts
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal) {
            chips
                .padding(.horizontal, 16)
                .padding(.vertical, 5)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .sensoryFeedback(.selection, trigger: lens)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Show", tableName: "SharedPlans", comment: "VoiceOver label of the lens chips"))
    }

    @ViewBuilder
    private var chips: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(SharedPlanBoard.Lens.allCases, id: \.self) { chip($0) }
                }
            }
        } else {
            HStack(spacing: 8) {
                ForEach(SharedPlanBoard.Lens.allCases, id: \.self) { chip($0) }
            }
        }
    }

    private func chip(_ item: SharedPlanBoard.Lens) -> some View {
        let isSelected = lens == item
        let count = counts.count(for: item)
        return Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.15)) {
                lens = item
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: item.title)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: count.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isSelected ? Color.onAccentFill.opacity(0.7) : .secondary)
                    .contentTransition(.numericText(value: Double(count)))
                    .frame(minWidth: 16)
            }
            .foregroundStyle(isSelected ? Color.onAccentFill : .primary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background {
                if isSelected {
                    Capsule()
                        .fill(Color.accentFill)
                        .matchedGeometryEffect(id: "lens", in: highlight)
                }
            }
            .modifier(SharedPlanChipSurface(isSelected: isSelected))
            .contentShape(.capsule)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(Text(verbatim: item.title))
        .accessibilityValue(Text("\(count) items", tableName: "SharedPlans", comment: "VoiceOver: a number of items"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("lens:\(item.rawValue)")
    }
}

/// Glass on iOS 26, a material on iOS 18; the selected chip is lime.
private struct SharedPlanChipSurface: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        if isSelected {
            content
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.thinMaterial, in: .capsule)
        }
    }
}
