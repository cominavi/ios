import SwiftUI

/// The detail of the event layer features that the user tapped on the map:
/// what each is, its tickets and time, and its official source, which opens
/// in the browser. Two features can share one place (a waiting area and a
/// cosplay area in the garden), so the callout lists each.
struct MapEventFeatureCallout: View {
    let details: [EventLayerFeatureDetail]
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            VStack(alignment: .leading, spacing: Spacing.small) {
                ForEach(Array(details.enumerated()), id: \.element.id) { index, detail in
                    if index > 0 { Divider() }
                    FeatureDetail(detail: detail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        .clipShape(.rect(cornerRadius: Radius.panel, style: .continuous))
        .mapChromeSurface(.panel)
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
            Text("Checked \(detail.checkedOn)", comment: "On the event map: the date a person last checked a feature against its source, e.g. Checked 2026-12-06")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
