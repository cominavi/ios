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

/// The wanters of an item on one line: their faces, overlapping, then
/// their names as plain text, "自分 ×2・Ren・Hina" (§5.3.1). No tinted
/// capsules: a row of colours read as noise (owner feedback 2026-12-18).
/// A face whose want is bought carries a small tick. Your name comes
/// first and never leaves the line; the others fold into "+2" when the
/// names would be cut. At accessibility sizes the names wrap.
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
    @ScaledMetric(relativeTo: .footnote) private var faceSize: CGFloat = 20

    /// At most this many faces; the names still list everyone who fits.
    private static let maximumFaces = 3

    static let maximumFittingCandidates = 8

    /// Hidden-chip counts tried as non-truncating candidates in
    /// `ViewThatFits`, capped at `maximumFittingCandidates` so the candidate
    /// list can be unrolled without `ForEach` (avoiding SwiftUI's off-main
    /// `ForEachState.item` layout crash, COMINAVI-17).
    static func candidateHiddenCounts(forChipCount count: Int) -> [Int] {
        guard count > 1 else { return [0] }
        if count <= maximumFittingCandidates {
            return Array(0 ..< count)
        }
        let tailStart = count - (maximumFittingCandidates - 1)
        return [0] + Array(tailStart ..< count)
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                faces
                names(chips, hidden: 0)
            }
        } else {
            let counts = Self.candidateHiddenCounts(forChipCount: chips.count)
            let maxHidden = max(0, chips.count - 1)
            HStack(spacing: 8) {
                faces
                ViewThatFits(in: .horizontal) {
                    if counts.count > 0 { fittingCandidate(hiding: counts[0]) }
                    if counts.count > 1 { fittingCandidate(hiding: counts[1]) }
                    if counts.count > 2 { fittingCandidate(hiding: counts[2]) }
                    if counts.count > 3 { fittingCandidate(hiding: counts[3]) }
                    if counts.count > 4 { fittingCandidate(hiding: counts[4]) }
                    if counts.count > 5 { fittingCandidate(hiding: counts[5]) }
                    if counts.count > 6 { fittingCandidate(hiding: counts[6]) }
                    if counts.count > 7 { fittingCandidate(hiding: counts[7]) }
                    names(shown(hiding: maxHidden), hidden: maxHidden)
                        .lineLimit(1)
                }
            }
        }
    }

    private func fittingCandidate(hiding hidden: Int) -> some View {
        names(shown(hiding: hidden), hidden: hidden)
            .lineLimit(1)
            .fixedSize()
    }

    private var faces: some View {
        HStack(spacing: -faceSize * 0.3) {
            let shownFaces = Array(chips.prefix(Self.maximumFaces))
            ForEach(Array(shownFaces.enumerated()), id: \.element.id) { index, chip in
                SharedPlanFace(member: chip.member, size: faceSize)
                    .padding(1.5)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .circle)
                    .overlay(alignment: .bottomTrailing) {
                        if chip.isFullyBought {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: faceSize * 0.5, weight: .bold))
                                .foregroundStyle(Color.sharedPlanAccentText)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .circle)
                                .offset(x: 3, y: 2)
                        }
                    }
                    // Earlier faces sit on top, so a tick on one is never
                    // under the next face.
                    .zIndex(Double(shownFaces.count - index))
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    /// The chips with `hidden` of them left out: the last ones, never yours.
    func shown(hiding hidden: Int) -> [Chip] {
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
        return shown
    }

    private func names(_ shown: [Chip], hidden: Int) -> some View {
        var text = Text(verbatim: "")
        for (index, chip) in shown.enumerated() {
            if index > 0 {
                text = text + Text(verbatim: SharedPlanText.separator).foregroundStyle(.tertiary)
            }
            text = text + Text(verbatim: chip.name)
                .foregroundStyle(chip.isMe ? Color.primary : Color.secondary)
            if let suffix = SharedPlanText.quantitySuffix(chip.quantity) {
                text = text + Text(verbatim: " " + suffix)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        if hidden > 0 {
            text = text + Text(verbatim: " +\(hidden)").foregroundStyle(.secondary)
        }
        return text.font(.footnote.weight(.medium))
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
