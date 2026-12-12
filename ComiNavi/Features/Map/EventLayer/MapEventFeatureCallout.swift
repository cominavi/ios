import SwiftUI

/// The detail of the event layer features that the user tapped on the map:
/// what each is, its tickets and time, and its official source, which opens
/// in the browser. Two features can share one place (a waiting area and a
/// cosplay area in the garden), so the callout lists each.
struct MapEventFeatureCallout: View {
    let details: [EventLayerFeatureDetail]
    /// The space between the top panel and the controls under the callout.
    /// Longer details scroll inside it, so the close button stays in view
    /// at the accessibility text sizes.
    var maxHeight: CGFloat?
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            ViewThatFits(in: .vertical) {
                detailList
                ScrollView {
                    detailList
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .accessibilityIdentifier("map-event-feature-callout")

            Button(action: onClose) {
                LucideIcon("xmark", size: IconSize.caption)
                    .foregroundStyle(.secondary)
                    .minimumHitArea()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("map-event-feature-callout-close")
        }
        .padding(.leading, Spacing.large)
        .padding(.vertical, Spacing.small)
        .frame(maxWidth: ReadableWidth.floatingCard)
        .modifier(HeightCap(maxHeight: maxHeight))
        .clipShape(.rect(cornerRadius: Radius.panel, style: .continuous))
        .mapChromeSurface(.panel)
    }

    private var detailList: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            ForEach(Array(details.enumerated()), id: \.element.id) { index, detail in
                if index > 0 { Divider() }
                FeatureDetail(detail: detail)
            }
            // The event features of one callout come from one layer, so
            // the statement shows once, under their sources.
            if let information = details.lazy.compactMap(\.information).first {
                Text(verbatim: information)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
                    .accessibilityIdentifier("map-event-feature-information")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FeatureDetail: View {
    let detail: EventLayerFeatureDetail

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            Text(verbatim: detail.kind)
                .font(.meta)
                .foregroundStyle(.secondary)
            Text(verbatim: detail.title)
                .font(.control)
                .foregroundStyle(.primary)
            ForEach(detail.tickets, id: \.self) { ticket in
                Text(verbatim: ticket)
                    .font(.meta)
                    .foregroundStyle(.primary)
            }
            if let when = detail.when {
                Text(verbatim: when)
                    .font(.meta)
                    .foregroundStyle(.primary)
            }
            source
                .padding(.top, Spacing.xxSmall)
        }
        .wrapsFully()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var source: some View {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            if let url = detail.sourceURL {
                Link(destination: url) {
                    Text("Source: \(detail.source)", comment: "On the event map: the official source of a feature, e.g. Source: comiket.co.jp, p. 18")
                        .font(.meta)
                        .underline()
                        // A Link centres wrapped lines; the callout reads
                        // from the leading edge.
                        .multilineTextAlignment(.leading)
                }
                .accessibilityIdentifier("map-event-feature-source")
            } else {
                Text("Source: \(detail.source)", comment: "On the event map: the official source of a feature, e.g. Source: comiket.co.jp, p. 18")
                    .font(.meta)
                    .foregroundStyle(.secondary)
            }
            if let note = detail.sourceNote {
                Text(verbatim: note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Text("Checked \(detail.checkedOnText)", comment: "On the event map: the date a person last checked a feature against its source, e.g. Checked Dec 6, 2026")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// As tall as the content, and no taller than `maxHeight`: the content gets
/// at most `maxHeight` to fit in, so a short detail keeps its own height and
/// a long one scrolls. `.frame(maxHeight:)` would take all of `maxHeight`.
private struct HeightCap: ViewModifier {
    let maxHeight: CGFloat?

    func body(content: Content) -> some View {
        CappedHeightLayout(maxHeight: maxHeight) { content }
    }
}

private struct CappedHeightLayout: Layout {
    let maxHeight: CGFloat?

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        guard let maxHeight else { return ProposedViewSize(width: proposal.width, height: nil) }
        return ProposedViewSize(width: proposal.width, height: min(proposal.height ?? maxHeight, maxHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(capped(proposal))
        return CGSize(width: size.width, height: min(size.height, maxHeight ?? size.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
