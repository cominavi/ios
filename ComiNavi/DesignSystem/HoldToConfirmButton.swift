import SwiftUI

/// A destructive action that happens only after the person holds it: a red
/// capsule that fills from the leading edge while the finger stays down and
/// confirms when it is full. Letting go early empties it and calls
/// `onReleaseEarly`, so the screen can say to hold. For an action that
/// can't be undone, in place of a confirmation alert.
///
/// VoiceOver activates it at once: a VoiceOver double-tap is already a
/// deliberate act, and the screen around it says what happens.
///
/// ```swift
/// HoldToConfirmButton(
///     title: Text("Hold to Delete Account"),
///     accessibilityTitle: Text("Delete Account"),
///     onConfirm: delete,
///     onReleaseEarly: { showsHint = true }
/// )
/// ```
struct HoldToConfirmButton: View {
    let title: Text
    /// What VoiceOver reads, without "Hold to", since it activates at once.
    let accessibilityTitle: Text
    /// How long the finger must stay down.
    var duration: Duration = HoldToConfirmButton.defaultDuration
    let onConfirm: () -> Void
    var onReleaseEarly: () -> Void = {}

    /// 1.5 s: long enough that a tap or a brush never confirms, short enough
    /// that a decided person is not kept waiting.
    static let defaultDuration: Duration = .milliseconds(1500)

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var isPressing = false
    @State private var didConfirm = false
    @State private var startCount = 0
    @State private var confirmCount = 0

    var body: some View {
        title
            .font(.largeControl)
            .multilineTextAlignment(.center)
            // Off, the label is the secondary label on a grey capsule
            // rather than a faded red: fading the whole control let the page
            // show through it, and faded red read as pressed.
            .foregroundStyle(isEnabled ? Color.red : Color.secondary)
            .padding(.horizontal, Spacing.large)
            .padding(.vertical, Spacing.small)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background { DestructiveCapsule(progress: progress, isEnabled: isEnabled) }
            .contentShape(.capsule)
            .scaleEffect(isPressing && !reduceMotion ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: isPressing)
            .onLongPressGesture(
                minimumDuration: duration.seconds,
                maximumDistance: 40,
                perform: confirm,
                onPressingChanged: pressingChanged
            )
            .sensoryFeedback(.impact(weight: .light), trigger: startCount)
            .sensoryFeedback(.impact(weight: .heavy), trigger: confirmCount)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if isEnabled { onConfirm() } }
    }

    private func pressingChanged(_ pressing: Bool) {
        guard isEnabled else { return }
        isPressing = pressing
        if pressing {
            didConfirm = false
            startCount += 1
            withAnimation(.linear(duration: duration.seconds)) { progress = 1 }
        } else if !didConfirm {
            withAnimation(.spring(duration: 0.35)) { progress = 0 }
            onReleaseEarly()
        }
    }

    private func confirm() {
        guard isEnabled else { return }
        didConfirm = true
        confirmCount += 1
        // The capsule stays full; the screen replaces it with progress.
        withAnimation(.easeOut(duration: 0.1)) { progress = 1 }
        onConfirm()
    }
}

/// The red capsule of a destructive action that sits over scrolling
/// content: opaque, so the content never shows through the red tint, and
/// filled further from the leading edge by `progress`. Off, it is a plain
/// grey capsule.
struct DestructiveCapsule: View {
    var progress: CGFloat = 0
    var isEnabled = true

    var body: some View {
        Capsule()
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            // 0.12: the destructive fill of the Color rules.
            .overlay {
                Capsule().fill(isEnabled ? Color.red.opacity(0.12) : Color(uiColor: .tertiarySystemFill))
            }
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    // 0.16 more: the filled part reads as a second, deeper
                    // red while the label stays readable on it.
                    Rectangle()
                        .fill(Color.red.opacity(0.16))
                        .frame(width: geometry.size.width * progress)
                }
                .clipShape(.capsule)
            }
            .overlay {
                Capsule().strokeBorder(isEnabled ? Color.red.opacity(0.24) : Color.hairline, lineWidth: 0.5)
            }
    }
}

private extension Duration {
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
