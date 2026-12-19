import SwiftUI
import UIKit

/// The one action at the bottom of a Profile page, always attached: a
/// prominent glass capsule over the content on iOS 26, a button on a bar
/// slab on iOS 18.
struct ProfileBottomBarButton: View {
    enum Prominence {
        case primary
        case secondary
    }

    private let title: AnyView
    private let prominence: Prominence
    private let isBusy: Bool
    private let action: () -> Void

    init(title: Text, prominence: Prominence = .primary, isBusy: Bool = false, action: @escaping () -> Void) {
        self.title = AnyView(title)
        self.prominence = prominence
        self.isBusy = isBusy
        self.action = action
    }

    /// A title that breaks only at its spaces, so a name in it such as
    /// "Circle.ms" stays whole (`PhraseText(breakingAtSpaces:)`).
    init(
        breakingAtSpaces title: String,
        prominence: Prominence = .primary,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = AnyView(PhraseText(breakingAtSpaces: title, alignment: .center))
        self.prominence = prominence
        self.isBusy = isBusy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.small) {
                if isBusy { ProgressView() }
                title
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .modifier(BarButtonStyle(prominence: prominence))
    }

    /// The label of a disabled primary capsule on iOS 26: the primary
    /// label at 60% in light and 85% in dark, the least that reads at
    /// 4.5:1 on every grey a disabled `.glassProminent` capsule takes over
    /// the page, so it still looks off. The system's own secondary label
    /// measured about 3:1.
    static let disabledLabel = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.85)
            : UIColor(white: 0, alpha: 0.6)
    }
}

private struct BarButtonStyle: ViewModifier {
    let prominence: ProfileBottomBarButton.Prominence
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            switch prominence {
            case .primary:
                content
                    .font(.largeControl)
                    // The near-black label is for the lime fill; on the
                    // grey of a disabled capsule in dark mode it was 2:1.
                    .foregroundStyle(isEnabled
                        ? Color.onAccentFill
                        : Color(uiColor: ProfileBottomBarButton.disabledLabel))
                    .buttonStyle(.glassProminent)
                    .tint(Color.accentFill)
                    .buttonBorderShape(.capsule)
            case .secondary:
                content
                    .font(.largeControl)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
            }
        } else {
            content
                .buttonStyle(ActionButtonStyle(
                    role: prominence == .primary ? .primary : .secondary,
                    size: .large
                ))
        }
    }
}

extension View {
    /// Attaches `bar` to the bottom edge of a scrolling Profile page.
    ///
    /// `maxWidth` is the bar's widest, centred: pass the width of the page's
    /// cards, so on iPad the capsule lines up with the column above it
    /// instead of running across the whole screen (cominavi/cominavi#110
    /// PA15). On iPhone the screen is narrower and the bar fills it.
    @ViewBuilder
    func profileBottomBar<Bar: View>(
        maxWidth: CGFloat = .infinity,
        @ViewBuilder _ bar: () -> Bar
    ) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom) {
                bar()
                    .frame(maxWidth: maxWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Spacing.large)
                    .padding(.bottom, Spacing.small)
            }
            // The soft edge left the rows legible through the glass capsule
            // and under it, where the bottom inset is tall (the iPhone Duo's
            // cover display, cominavi/cominavi#110); the hard edge backs the
            // bar so the rows end above it.
            .scrollEdgeEffectStyle(.hard, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom) {
                bar()
                    .frame(maxWidth: maxWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Spacing.large)
                    .padding(.vertical, Spacing.medium)
                    .background(.bar)
            }
        }
    }
}
