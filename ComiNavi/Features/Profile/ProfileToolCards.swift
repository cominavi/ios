import SwiftUI

/// The tools of the day on the Profile root as cards in two columns, one at
/// accessibility text sizes. Each card is a button that opens its tool and shows its state
/// where it has one, such as the checklist's progress (owner feedback
/// 2026-12-18, W8.6: make the components that help, not only stock rows).
///
/// The grid is a list row of its own, with no row background, so the cards
/// float on the grouped background as the account card does.
struct ProfileToolCardGrid<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: Spacing.small), GridItem(.flexible())]
        LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.small) {
            content
                // Each card is its own button; without this the row took
                // every tap as one.
                .buttonStyle(ProfileToolCardButtonStyle())
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// One tool: its glyph on a tinted plate, its name, and under it its state,
/// with a thin bar when the state is a share of a whole.
struct ProfileToolCard: View {
    let title: Text
    let systemImage: String
    var status: Text?
    /// From 0 to 1, drawn as a bar under the status.
    var progress: Double?
    @ScaledMetric(relativeTo: .body) private var plateSize: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(alignment: .top) {
                plate
                Spacer(minLength: Spacing.small)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                title
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .wrapsFully()
                if let status {
                    status
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(Color.accentColor)
                        .padding(.top, Spacing.xSmall)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(Spacing.medium)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: .rect(cornerRadius: Radius.panel, style: .continuous)
        )
        .contentShape(.rect(cornerRadius: Radius.panel, style: .continuous))
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .combine)
    }

    private var plate: some View {
        let size = min(plateSize, 44)
        let glyph = (size * ProfileRowLabel.glyphShare).rounded()
        return Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .foregroundStyle(Color.accentColor)
            .frame(width: glyph, height: glyph)
            .frame(width: size, height: size)
            .background(
                Color.accentColor.opacity(0.14),
                in: .rect(cornerRadius: size / 4, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// A card dims while it is pressed, as a list row highlights.
private struct ProfileToolCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
