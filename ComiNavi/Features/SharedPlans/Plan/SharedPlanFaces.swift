import SwiftUI
import UIKit

extension SharedPlanRGB {
    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }
}

/// Member colours as views draw them (design §3.8). The colour is identity
/// only and always sits next to a name or "You".
enum SharedPlanMemberColor {
    static func fill(_ index: Int) -> Color {
        SharedPlanMemberIdentity.palette[index % SharedPlanMemberIdentity.palette.count].fill.color
    }

    /// The chip tint: 12% light, 22% dark, 20% with Increase Contrast in
    /// light mode. Dark mode lightens the hue so it stays visible on the
    /// dark cell.
    static func chipTint(_ index: Int, scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        let entry = SharedPlanMemberIdentity.palette[index % SharedPlanMemberIdentity.palette.count]
        switch scheme {
        case .dark:
            return entry.fill.mixed(withWhite: SharedPlanMemberIdentity.darkModeWhiteMix).color
                .opacity(contrast == .increased ? 0.32 : 0.22)
        default:
            return entry.fill.color.opacity(contrast == .increased ? 0.2 : 0.12)
        }
    }
}

/// The accent used for text, ticks and the bought glyph: olive in light
/// mode, lime in dark (the asset catalog's AccentColor).
extension Color {
    static var sharedPlanAccentText: Color { .accentColor }

    /// The decision glyph: orange that passes 4.5:1 on the cell in both
    /// appearances.
    static var sharedPlanDecision: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255, alpha: 1)
                : UIColor(red: 0xB4 / 255, green: 0x53 / 255, blue: 0x09 / 255, alpha: 1)
        })
    }
}

/// A person's face: their picture, or a monogram on their member colour.
/// Faces never do anything when tapped (design §2.1).
struct SharedPlanFace: View {
    let member: SharedPlanBoard.Member?
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(SharedPlanMemberColor.fill(member?.colorIndex ?? 6))
            Text(verbatim: member?.monogram ?? "?")
                .font(.system(size: size * (monogramIsShort ? 0.48 : 0.38), weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(size * 0.08)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: member?.avatarURL) {
            image = nil
            guard let url = member?.avatarURL else { return }
            let key = RemoteImagePipeline.authenticatedCacheKey(for: url, revision: nil)
            let data: Data
            if let cached = await RemoteImagePipeline.cachedImageData(forKey: key, category: .profileImages) {
                data = cached
            } else if let downloaded = try? await AppData.avatarLoader.loadAvatarData(from: url) {
                data = downloaded
                await RemoteImagePipeline.storeImageData(downloaded, forKey: key, category: .profileImages)
            } else {
                return
            }
            guard !Task.isCancelled else { return }
            image = AvatarImageProcessor.circularImage(from: data, pointSize: size, displayScale: displayScale)
        }
    }

    private var monogramIsShort: Bool { (member?.monogram.count ?? 1) <= 1 }
}

/// One wanter on the "Wanted by" line: a display-only capsule with a face,
/// the name, ×N from two, and a check when their want is bought (§5.3.1).
struct SharedPlanWantChip: View {
    let member: SharedPlanBoard.Member?
    let name: String
    let quantity: Int
    let isFullyBought: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var faceSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 4) {
            // A fully bought want shows the row's filled tick in place of
            // the face, so the chip keeps its width: a tick never folds a
            // name into "+1" under the finger that made it.
            if isFullyBought {
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.sharedPlanAccentText)
                    .frame(width: faceSize, height: faceSize)
                    .accessibilityHidden(true)
            } else {
                SharedPlanFace(member: member, size: faceSize)
            }
            Text(verbatim: name)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            // Given less than its width, the chip shortens the name and
            // keeps the count.
            if let suffix = SharedPlanText.quantitySuffix(quantity) {
                Text(verbatim: suffix)
                    .font(.footnote.monospacedDigit())
                    .fixedSize()
            }
        }
        .foregroundStyle(.primary)
        .padding(.leading, 3)
        .padding(.trailing, 8)
        .frame(minHeight: 26)
        .background(
            SharedPlanMemberColor.chipTint(member?.colorIndex ?? 6, scheme: colorScheme, contrast: contrast),
            in: .capsule
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The chips of one line: as many as fit, then "+2". Your own chip is
/// never the hidden one. At accessibility sizes every chip wraps (§5.3.1).
struct SharedPlanChipLine: View {
    struct Chip: Identifiable, Equatable {
        let id: String
        let member: SharedPlanBoard.Member?
        let name: String
        let quantity: Int
        let isFullyBought: Bool
        let isMe: Bool
    }

    let chips: [Chip]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            SharedPlanFlowLayout(spacing: 6) {
                ForEach(chips) { chip($0) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(0 ... chips.count, id: \.self) { hidden in
                    variant(hiding: hidden)
                }
            }
        }
    }

    /// The chips with `hidden` of them folded into "+N": the last ones,
    /// skipping yours.
    private func variant(hiding hidden: Int) -> some View {
        var shown = chips
        var removed = 0
        var index = shown.count - 1
        while removed < hidden, index >= 0 {
            if !shown[index].isMe {
                shown.remove(at: index)
                removed += 1
            }
            index -= 1
        }
        return HStack(spacing: 6) {
            ForEach(shown) { chip($0).fixedSize() }
            if removed > 0 {
                Text(verbatim: "+\(removed)")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private func chip(_ chip: Chip) -> some View {
        SharedPlanWantChip(
            member: chip.member,
            name: chip.name,
            quantity: chip.quantity,
            isFullyBought: chip.isFullyBought
        )
    }
}

/// A left-aligned wrapping row.
struct SharedPlanFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = Self.size(of: subview, width: width)
            if x > 0, x + size.width > width {
                y += lineHeight + spacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(widest, width), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = Self.size(of: subview, width: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + spacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }

    /// A subview's own size, but never wider than a line.
    private static func size(of subview: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > width else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}

/// The people button's faces: up to three, overlapping by 8 pt, then "+3"
/// (§5.2.2). The faces carry no rings.
struct SharedPlanFacePile: View {
    let members: [SharedPlanBoard.Member]

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: -8) {
                ForEach(members.prefix(3)) { member in
                    SharedPlanFace(member: member, size: 28)
                }
            }
            if members.count > 3 {
                Text(verbatim: "+\(members.count - 3)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        // The toolbar proposes less than the pile needs; the count must
        // never be the part that is cut off.
        .fixedSize()
    }
}
