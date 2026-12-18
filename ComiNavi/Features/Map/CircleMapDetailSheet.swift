import Combine
import SwiftUI
import UIKit

struct CircleMapDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var copiedAddress = false

    let selection: MapScreenModel.Selection
    let bookmarks: [Int: MapBookmark]
    let dataSource: CirclemsDataSource?
    let eventNumber: Int
    let mapID: Int
    let onPinDestination: () -> Void
    let onOpenDetail: (CatalogMapCircle, Bool) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    if selection.isLoading {
                        ProgressView("Loading circles…")
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else if selection.circles.isEmpty {
                        LucideContentUnavailableView(
                            "No circle assigned",
                            icon: "person.slash",
                            description: Text(
                                "This physical table has no public circle for the selected day.")
                        )
                    } else {
                        circleSummaries
                        SharedPlanMapSelectionCard(
                            eventNumber: eventNumber,
                            circles: selection.circles.compactMap { circle in
                                circle.publicCircleID.map { ($0, circle.circleName) }
                            }
                        ) {
                            dismiss()
                        }
                        locationCard
                        pinDestinationButton
                    }
                }
                .padding(Spacing.screenGutter)
            }
            .navigationTitle("Circle details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton {
                        dismiss()
                    }
                    .accessibilityIdentifier("map-circle-sheet-close")
                }
            }
        }
        .onChange(of: selection.selectedCircleID) {
            copiedAddress = false
        }
        .accessibilityIdentifier("map-circle-sheet")
    }

    private var locationCard: some View {
        Button {
            let shared = SharedComiketLocation(
                eventNumber: eventNumber,
                sceneID: .init(day: selection.selectedAddress.day, mapID: mapID),
                tableID: selection.table.id,
                subspace: selection.selectedAddress.subspace
            )
            UIPasteboard.general.string =
                shared?.clipboardText(
                    locationText: selection.selectedAddress.canonicalText
                ) ?? selection.selectedAddress.canonicalText
            copiedAddress = true
            hapticFeedback?.play(.copyConfirmation)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.iconToText) {
                LucideIcon(
                    copiedAddress ? "checkmark.circle.fill" : "mappin.and.ellipse",
                    size: IconSize.row
                )
                .foregroundStyle(copiedAddress ? Color.green : Color.accentColor)
                .accessibilityHidden(true)

                // The short address is the one shown everywhere on the map
                // path. The Japanese address is only the captioned staff
                // line, because venue staff and signs use it.
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    Text(verbatim: selection.selectedAddress.displayText(.short))
                        .font(.spaceCode)
                        .foregroundStyle(.primary)

                    Text("Japanese address (for staff and signs)")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .padding(.top, Spacing.xSmall)

                    Text(verbatim: selection.selectedAddress.canonicalText)
                        .font(.rowSubtitle)
                        .foregroundStyle(.secondary)
                }
                .wrapsFully()
                .layoutPriority(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(copiedAddress ? "Copied" : "Copy")
                    .font(.control)
                    .foregroundStyle(copiedAddress ? Color.green : Color.accentColor)
                    .singleLineToken()
            }
            .surface(.card)
            .contentShape(.rect(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy \(selection.selectedAddress.canonicalText)")
        .accessibilityHint("Copies the venue-aware circle address and a ComiNavi link")
        .accessibilityIdentifier("map-circle-address-copy")
    }

    private var pinDestinationButton: some View {
        Button {
            onPinDestination()
        } label: {
            LucideLabel("Pin as Destination", icon: "mappin.and.ellipse")
        }
        .buttonStyle(ActionButtonStyle(role: .primary, size: .large))
        .accessibilityHint("Keeps this space marked on the map until you clear it")
        .accessibilityIdentifier("map-circle-pin-destination")
    }

    private var circleSummaries: some View {
        // Side by side, or one over the other at the accessibility text
        // sizes, where half the sheet's width cuts a name to a few letters.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.medium))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.medium))
        return layout {
            ForEach(circleGroups.indices, id: \.self) { index in
                let circles = circleGroups[index]
                let circle = circles[0]
                CircleMapSummaryCard(
                    circles: circles,
                    imageData: selection.imageDataByCircleID[circle.id],
                    dataSource: dataSource,
                    locationLabel: circles.count == 2
                        ? selection.selectedAddress.spaceCode
                        : selection.selectedAddress
                            .selecting(subspace: circle.subspace)
                            .spaceCode,
                    favoriteColor: circles.lazy.compactMap { member in
                        member.publicCircleID.flatMap { bookmarks[$0]?.color }
                    }.first,
                    onOpenDetail: {
                        onOpenDetail(circle, circles.count != 2)
                    }
                )
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-circle-ab-summary")
    }

    private var circleGroups: [[CatalogMapCircle]] {
        guard CatalogCirclePairing.isCombinedAB(selection.circles) else {
            return selection.circles.map { [$0] }
        }
        return [selection.circles]
    }

}

private struct CircleMapSummaryCard: View {
    let circles: [CatalogMapCircle]
    let imageData: Data?
    let dataSource: CirclemsDataSource?
    let locationLabel: String
    let favoriteColor: BookmarkColor?
    let onOpenDetail: () -> Void

    @State private var catalogCircles: [CirclemsDataSchema.ComiketCircleWC] = []
    @State private var isOpeningDetail = false
    @State private var showsDetail = false
    @State private var didAutomaticallyOpenCombinedDetail = false

    var body: some View {
        Button(action: openDetails) {
            VStack(alignment: .leading, spacing: 0) {
                if !isCombinedAB {
                    Text(circle.subspace == 0 ? "A" : "B")
                        .font(.rowTitle.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(Spacing.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                artwork
                    .overlay(alignment: .topTrailing) {
                        Group {
                            if isOpeningDetail {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                LucideIcon("arrow.up.right", size: IconSize.chipAccessory)
                            }
                        }
                        .foregroundStyle(.primary)
                        // 28 pt: a compact marker on the artwork. The whole
                        // card is the button, so it needs no own hit area.
                        .frame(width: 28, height: 28)
                        .background(.regularMaterial, in: .circle)
                        .padding(Spacing.xSmall)
                        .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing.medium)
                    .padding(.top, isCombinedAB ? Spacing.medium : 0)

                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    // A dense two-column grid: a circle name may use two lines.
                    Text(displayName)
                        .font(.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text(nonBreaking: locationLabel)
                        .font(.spaceCode)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !circle.penName.isEmpty {
                        Text(circle.penName)
                            .font(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(Spacing.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .surface(.card, padding: 0)
            .contentShape(.rect(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .navigationDestination(isPresented: $showsDetail) {
            if !catalogCircles.isEmpty, let dataSource {
                CircleDetailView(circles: catalogCircles, dataSource: dataSource)
            }
        }
        .accessibilityLabel("Open \(displayName) details")
        .accessibilityHint("Opens the full circle detail page")
        .accessibilityIdentifier(
            "map-circle-artwork-\(isCombinedAB ? "a+b" : (circle.subspace == 0 ? "a" : "b"))"
        )
        .task {
            guard isCombinedAB, !didAutomaticallyOpenCombinedDetail else { return }
            didAutomaticallyOpenCombinedDetail = true
            openDetails()
        }
    }

    private func openDetails() {
        onOpenDetail()
        guard let dataSource else { return }

        if !catalogCircles.isEmpty {
            showsDetail = true
            return
        }
        guard !isOpeningDetail else { return }
        isOpeningDetail = true

        Task { @MainActor in
            let loaded = await withTaskGroup(
                of: CirclemsDataSchema.ComiketCircleWC?.self,
                returning: [CirclemsDataSchema.ComiketCircleWC].self
            ) { group in
                for member in circles {
                    group.addTask { [dataSource] in
                        await dataSource.getCircle(circleID: member.id)
                    }
                }
                var result: [CirclemsDataSchema.ComiketCircleWC] = []
                for await member in group {
                    if let member { result.append(member) }
                }
                return result.sorted { ($0.spaceNoSub ?? 0) < ($1.spaceNoSub ?? 0) }
            }
            catalogCircles = loaded
            isOpeningDetail = false
            showsDetail = !loaded.isEmpty
        }
    }

    private var artwork: some View {
        Group {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        ProgressView()
                    }
            }
        }
        .aspectRatio(180 / 256, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemFill))
        .clipShape(.rect(cornerRadius: artworkRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: artworkRadius, style: .continuous)
                .strokeBorder(Color.hairline, lineWidth: 0.5)
        }
        .overlay {
            CircleFavoriteMark(color: favoriteColor)
        }
    }

    private var displayName: String {
        circle.circleName.isEmpty ? String(localized: "Unnamed circle") : circle.circleName
    }

    private var circle: CatalogMapCircle { circles[0] }
    private var isCombinedAB: Bool { circles.count == 2 }
    /// The artwork sits `Spacing.medium` inside the card, so its corners
    /// share a center with the card's corners.
    private var artworkRadius: CGFloat {
        Radius.concentric(outer: Radius.card, inset: Spacing.medium)
    }
}
