import SwiftUI

/// The Plan screen's real rows with placeholder data, redacted, while the
/// plan is not on this device yet (§5.2.7). Never a lone spinner.
struct SharedPlanSkeleton: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                ForEach(0 ..< 3, id: \.self) { index in
                    VStack(spacing: 0) {
                        SharedPlanCircleRow(
                            data: SharedPlanCircleRowData(
                                wcID: index, name: "Circle name here", detail: "East A00a",
                                isSoldOut: false, itemCount: 2, hasCut: false, accessibilityLabel: ""
                            ),
                            cut: nil
                        )
                        .padding(.trailing, 16)
                        ForEach(0 ..< 2, id: \.self) { row in
                            Divider().padding(.leading, 52)
                            SharedPlanItemRow(data: SharedPlanSampleRows.placeholder(index * 2 + row))
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityLabel(Text("Getting the plan…", tableName: "SharedPlans", comment: "Subtitle while the plan is first downloaded"))
    }
}

/// Sample rows for the skeleton and the intro block.
enum SharedPlanSampleRows {
    static func placeholder(_ index: Int) -> SharedPlanItemRowData {
        SharedPlanItemRowData(
            wcID: -1, hash: "placeholder\(index)", style: .standard,
            name: "Item name", priceText: "¥1,000", showsAddPrice: false,
            chips: [.init(id: "a", member: nil, name: "Name", quantity: 1, isFullyBought: false, isMe: false)],
            showsMeToo: false, glyph: .buying, statusText: "Someone is buying",
            isUnsent: false, isJustChanged: false, verb: nil, isTicked: false,
            canEdit: false, disabledReason: nil, accessibilityLabel: "",
            highlightGeneration: 0, removedBy: nil
        )
    }
}
