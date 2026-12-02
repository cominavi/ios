import SwiftUI

enum SharedPlanPurchaseItemPreset: String, CaseIterable, Identifiable, Sendable {
    case newReleaseSet
    case newReleaseOnly
    case acrylicKeychain
    case acrylicStand
    case stickerSet

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .newReleaseSet:
            "New-release set"
        case .newReleaseOnly:
            "New release only"
        case .acrylicKeychain:
            "Acrylic keychain"
        case .acrylicStand:
            "Acrylic stand"
        case .stickerSet:
            "Sticker set"
        }
    }

    var itemName: String {
        String(localized: title)
    }
}

struct SharedPlanPurchaseItemPresetRow: View {
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // The chip style pads each 32 pt capsule to a 44 pt target, so
            // the row needs no extra vertical padding.
            HStack(spacing: Spacing.small) {
                ForEach(SharedPlanPurchaseItemPreset.allCases) { preset in
                    Button {
                        onSelect(preset.itemName)
                    } label: {
                        Text(preset.title)
                    }
                    // The row sits in a `Form` row, so the chips use the
                    // inset fill instead of the row's own grouped fill.
                    .buttonStyle(.chip(tone: .inset))
                    .accessibilityIdentifier("shared-plan-purchase-preset-\(preset.rawValue)")
                    .accessibilityHint("Fills the item name field.")
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Common purchase items")
    }
}
