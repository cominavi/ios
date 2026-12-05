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

/// The three lens chips (design §5.2.3). One highlight is drawn under the
/// row and slides to the selected chip; the list itself swaps at once
/// (§7.4). Counts keep two digits of room so a count gaining a digit never
/// shifts the chips beside it. When the chips outgrow the width, the row
/// scrolls and fades at the trailing edge.
struct SharedPlanLensBar: View {
    @Binding var lens: SharedPlanBoard.Lens
    let counts: SharedPlanBoard.LensCounts
    /// The leading and trailing inset: 16 pt under the navigation bar, 0
    /// as the list's first row, which has the list's own margins.
    var horizontalInset: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fadesTrailingEdge = false

    var body: some View {
        ScrollView(.horizontal) {
            chips
                .padding(.horizontal, horizontalInset)
                .padding(.vertical, 5)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.width - geometry.contentOffset.x - geometry.containerSize.width > 1
        } action: { _, fades in
            fadesTrailingEdge = fades
        }
        .mask {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(
                    colors: [.black, .black.opacity(fadesTrailingEdge ? 0 : 1)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                // Wide enough to read as "more this way" over a chip's
                // text, not only its capsule edge.
                .frame(width: 48)
            }
        }
        .sensoryFeedback(.selection, trigger: lens)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Show", tableName: "SharedPlans", comment: "VoiceOver label of the lens chips"))
    }

    @ViewBuilder
    private var chips: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) { row }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            ForEach(SharedPlanBoard.Lens.allCases, id: \.self) { chip($0) }
        }
        .backgroundPreferenceValue(SharedPlanLensChipBounds.self) { bounds in
            GeometryReader { proxy in
                if let anchor = bounds[lens] {
                    let frame = proxy[anchor]
                    Capsule()
                        .fill(Color.accentFill)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.15), value: lens)
        }
    }

    private func chip(_ item: SharedPlanBoard.Lens) -> some View {
        let isSelected = lens == item
        let count = counts.count(for: item)
        return Button {
            // No animation here: the list swaps at once; only the
            // highlight under the row slides.
            lens = item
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
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(isSelected ? Color.onAccentFill : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .anchorPreference(key: SharedPlanLensChipBounds.self, value: .bounds) { [item: $0] }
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

/// Where each lens chip's capsule is, for the one sliding highlight.
private struct SharedPlanLensChipBounds: PreferenceKey {
    static let defaultValue: [SharedPlanBoard.Lens: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [SharedPlanBoard.Lens: Anchor<CGRect>],
        nextValue: () -> [SharedPlanBoard.Lens: Anchor<CGRect>]
    ) {
        value.merge(nextValue()) { $1 }
    }
}

/// Glass on iOS 26, a material on iOS 18. The selected chip has no surface
/// of its own: the lime highlight under the row shows through. The chip
/// keeps one structure either way, so its label is never removed and
/// inserted again when the selection moves.
private struct SharedPlanChipSurface: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(isSelected ? .identity : .regular.interactive(), in: .capsule)
        } else {
            content.background(isSelected ? AnyShapeStyle(.clear) : AnyShapeStyle(.thinMaterial), in: .capsule)
        }
    }
}
