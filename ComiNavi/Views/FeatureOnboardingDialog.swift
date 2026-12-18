import Foundation
import SwiftUI

struct FeatureOnboardingID: Hashable, RawRepresentable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static let exploreGalleryZoom = FeatureOnboardingID(
        rawValue: "explore-gallery-zoom-v1"
    )

    static let gpsLocationModeWarning = FeatureOnboardingID(
        rawValue: "gps-location-mode-warning-v1"
    )
}

struct FeatureOnboardingStore {
    private static let keyPrefix = "cominavi.onboarding.completed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func shouldPresent(_ onboarding: FeatureOnboardingID) -> Bool {
        !defaults.bool(forKey: storageKey(for: onboarding))
    }

    func markCompleted(_ onboarding: FeatureOnboardingID) {
        defaults.set(true, forKey: storageKey(for: onboarding))
    }

    private func storageKey(for onboarding: FeatureOnboardingID) -> String {
        "\(Self.keyPrefix).\(onboarding.rawValue)"
    }
}

extension View {
    func featureOnboardingDialog<Illustration: View>(
        isPresented: Binding<Bool>,
        accessibilityIdentifier: String,
        title: LocalizedStringResource,
        message: LocalizedStringResource,
        dismissButtonTitle: LocalizedStringResource,
        onDismiss: @escaping () -> Void,
        @ViewBuilder illustration: () -> Illustration
    ) -> some View {
        modifier(FeatureOnboardingDialogModifier(
            isPresented: isPresented,
            dialogAccessibilityIdentifier: accessibilityIdentifier,
            title: title,
            message: message,
            dismissButtonTitle: dismissButtonTitle,
            onDismiss: onDismiss,
            illustration: illustration()
        ))
    }
}

private struct FeatureOnboardingDialogModifier<Illustration: View>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Binding var isPresented: Bool
    let dialogAccessibilityIdentifier: String
    let title: LocalizedStringResource
    let message: LocalizedStringResource
    let dismissButtonTitle: LocalizedStringResource
    let onDismiss: () -> Void
    let illustration: Illustration

    func body(content: Content) -> some View {
        ZStack {
            content
                .allowsHitTesting(!isPresented)
                .accessibilityHidden(isPresented)

            if isPresented {
                Color.black.opacity(0.34)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)

                FeatureOnboardingDialog(
                    accessibilityIdentifier: dialogAccessibilityIdentifier,
                    title: title,
                    message: message,
                    dismissButtonTitle: dismissButtonTitle,
                    onDismiss: dismiss,
                    illustration: illustration
                )
                .padding(.horizontal, Spacing.screenGutter)
                .padding(.vertical, Spacing.xxxLarge)
                .transition(
                    accessibilityReduceMotion
                        ? .opacity
                        : .scale(scale: 0.96).combined(with: .opacity)
                )
                .zIndex(1)
            }
        }
        .animation(
            accessibilityReduceMotion ? nil : .easeOut(duration: 0.28),
            value: isPresented
        )
    }

    private func dismiss() {
        onDismiss()
        isPresented = false
    }
}

private struct FeatureOnboardingDialog<Illustration: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let accessibilityIdentifier: String
    let title: LocalizedStringResource
    let message: LocalizedStringResource
    let dismissButtonTitle: LocalizedStringResource
    let onDismiss: () -> Void
    let illustration: Illustration

    var body: some View {
        VStack(spacing: Spacing.xxLarge) {
            // The text scrolls only when it does not fit, so large text or a
            // landscape iPhone never pushes the button off the card.
            ViewThatFits(in: .vertical) {
                explanation

                ScrollView {
                    explanation
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            Button(action: onDismiss) {
                Text(dismissButtonTitle)
            }
            .buttonStyle(ActionButtonStyle(role: .primary, size: .large))
            .accessibilityIdentifier("\(accessibilityIdentifier)-dismiss")
        }
        .padding(Spacing.xxLarge)
        .frame(maxWidth: ReadableWidth.floatingCard)
        .background(
            Color(uiColor: .secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onDismiss)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var explanation: some View {
        VStack(spacing: 0) {
            // At accessibility sizes the illustration takes the room the text
            // needs, and the text already explains the gesture.
            if !dynamicTypeSize.isAccessibilitySize {
                illustration
                    .padding(.bottom, Spacing.xLarge)
            }

            Text(title)
                .font(.sectionTitle)
                .multilineTextAlignment(.center)
                .wrapsFully()

            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .wrapsFully()
                .padding(.top, Spacing.small)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ExploreGalleryZoomOnboardingIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    var body: some View {
        PhaseAnimator(phases) { phase in
            ExploreGalleryZoomOnboardingScene(phase: phase)
        } animation: { phase in
            accessibilityReduceMotion ? nil : phase.animation
        }
        .frame(height: 136)
        .accessibilityHidden(true)
    }

    private var phases: [ExploreGalleryZoomOnboardingPhase] {
        accessibilityReduceMotion
            ? [.overview]
            : ExploreGalleryZoomOnboardingPhase.allCases
    }
}

private enum ExploreGalleryZoomOnboardingPhase: CaseIterable {
    case overview
    case touching
    case zoomedIn
    case released

    /// The gallery is a grid, like the real Explore gallery: many small
    /// columns before the pinch, fewer and larger columns after it (owner
    /// feedback 2026-12-18, W6.2: one row did not read as the gallery).
    var isZoomedIn: Bool {
        switch self {
        case .overview, .touching: false
        case .zoomedIn, .released: true
        }
    }

    var touchSeparation: CGFloat {
        switch self {
        case .overview, .touching: 28
        case .zoomedIn, .released: 68
        }
    }

    var touchOpacity: Double {
        switch self {
        case .overview, .released: 0
        case .touching, .zoomedIn: 1
        }
    }

    var animation: Animation {
        switch self {
        case .overview: .easeOut(duration: 0.55)
        case .touching: .easeOut(duration: 0.25)
        case .zoomedIn: .easeInOut(duration: 0.8)
        case .released: .easeOut(duration: 0.3)
        }
    }
}

/// Where each tile of the illustration sits for a column count; the row of
/// the anchor tile is at the vertical centre, where the two fingers are.
/// The pinch grows the grid of 7 columns about the centre while the grid of
/// 4 grows into place over it: a reflow of every tile crossed tiles over
/// each other mid-way.
struct ExploreGalleryZoomOnboardingGrid {
    static let overviewColumns = 7
    static let zoomedColumns = 4
    static let tileCount = 21
    static let anchorIndex = 10
    static let spacing: CGFloat = 4
    static let inset: CGFloat = 8
    /// Width over height of a tile: a circle cut is a portrait image.
    static let tileAspectRatio: CGFloat = 0.75

    let size: CGSize
    let columns: Int

    /// The tiles under the fingers, in the anchor row.
    var highlightedIndices: Set<Int> {
        columns == Self.zoomedColumns ? [8, 11] : [9, 11]
    }

    /// How much larger a zoomed tile is than an overview tile.
    static func zoomScale(in size: CGSize) -> CGFloat {
        let overview = ExploreGalleryZoomOnboardingGrid(size: size, columns: overviewColumns).tileSize.width
        let zoomed = ExploreGalleryZoomOnboardingGrid(size: size, columns: zoomedColumns).tileSize.width
        return zoomed / max(overview, 1)
    }

    var tileSize: CGSize {
        let available = size.width - 2 * Self.inset - CGFloat(columns - 1) * Self.spacing
        let width = max(available / CGFloat(columns), 1)
        return CGSize(width: width, height: width / Self.tileAspectRatio)
    }

    func center(of index: Int) -> CGPoint {
        let tile = tileSize
        let column = index % columns
        let row = index / columns
        let anchorRow = Self.anchorIndex / columns
        let x = Self.inset + tile.width / 2 + CGFloat(column) * (tile.width + Self.spacing)
        let y = size.height / 2 + CGFloat(row - anchorRow) * (tile.height + Self.spacing)
        return CGPoint(x: x, y: y)
    }
}

private struct ExploreGalleryZoomOnboardingScene: View {
    let phase: ExploreGalleryZoomOnboardingPhase

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemBackground)

            GeometryReader { proxy in
                let zoom = ExploreGalleryZoomOnboardingGrid.zoomScale(in: proxy.size)
                ZStack {
                    grid(columns: ExploreGalleryZoomOnboardingGrid.overviewColumns, size: proxy.size)
                        .scaleEffect(phase.isZoomedIn ? zoom : 1)
                        .opacity(phase.isZoomedIn ? 0 : 1)
                    grid(columns: ExploreGalleryZoomOnboardingGrid.zoomedColumns, size: proxy.size)
                        .scaleEffect(phase.isZoomedIn ? 1 : 1 / zoom)
                        .opacity(phase.isZoomedIn ? 1 : 0)
                }
            }

            ForEach([-1.0, 1.0], id: \.self) { direction in
                Circle()
                    .fill(Color(uiColor: .systemBackground))
                    .frame(width: 22, height: 22)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 4)
                    }
                    .offset(
                        x: direction * phase.touchSeparation,
                        y: 28
                    )
                    .opacity(phase.touchOpacity)
            }
        }
        .compositingGroup()
        .clipShape(.rect(cornerRadius: Radius.control, style: .continuous))
    }

    private func grid(columns: Int, size: CGSize) -> some View {
        let grid = ExploreGalleryZoomOnboardingGrid(size: size, columns: columns)
        let tile = grid.tileSize
        return ZStack {
            ForEach(0 ..< ExploreGalleryZoomOnboardingGrid.tileCount, id: \.self) { index in
                ExploreGalleryZoomOnboardingTile(
                    isHighlighted: grid.highlightedIndices.contains(index),
                    size: tile
                )
                .position(grid.center(of: index))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

private struct ExploreGalleryZoomOnboardingTile: View {
    let isHighlighted: Bool
    let size: CGSize

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            .fill(isHighlighted ? Color.accentColor.opacity(0.2) : Color(uiColor: .tertiarySystemFill))
            .overlay {
                // The glyph grows with its tile, so the zoom reads at a glance.
                // Decorative: `.accessibilityHidden` on the illustration does
                // not reach into the PhaseAnimator, and VoiceOver read every
                // tile as "lucide-images" (cominavi/cominavi#110 PA13).
                Image(decorative: LucideIcon.assetName(for: "photo.stack"))
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .frame(width: size.width * 0.4, height: size.width * 0.4)
                    .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary.opacity(0.7))
            }
            .frame(width: size.width, height: size.height)
    }
}

#Preview("Explore zoom onboarding") {
    @Previewable @State var isPresented = true

    Color(uiColor: .systemGroupedBackground)
        .featureOnboardingDialog(
            isPresented: $isPresented,
            accessibilityIdentifier: "explore-zoom-onboarding",
            title: "Make Explore yours",
            message: "Pinch the gallery to make circle images larger or fit more on screen.",
            dismissButtonTitle: "Got it",
            onDismiss: {}
        ) {
            ExploreGalleryZoomOnboardingIllustration()
        }
}
