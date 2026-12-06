import SwiftUI

/// A destructive action asked about in place: what will happen, then the way
/// back and the action, side by side. It takes the place of the control that
/// asked, so the answer is where the finger already is and nothing covers
/// the page. Use it for an action whose effect stays on this page and fits
/// in a sentence; an action that ends the session gets a sheet.
///
/// ```swift
/// InlineConfirmation(
///     title: Text("Clear saved images?"),
///     message: Text("They download again when you need them."),
///     cancelTitle: Text("Cancel"),
///     actionTitle: Text("Clear Images"),
///     accessibilityIdentifier: "storage-clear-images",
///     onCancel: { isConfirming = false },
///     onConfirm: clearImages
/// )
/// ```
struct InlineConfirmation: View {
    enum Placement {
        /// In a `List` row or a card: text leading, an inset Cancel.
        case row
        /// Under a centred control on the page background, such as Change
        /// Photo: text centred, the buttons at most a card's width.
        case centered
    }

    var title: Text?
    let message: Text
    let cancelTitle: Text
    let actionTitle: Text
    var placement = Placement.row
    /// Identifies the question; the buttons add `-cancel` and `-confirm`.
    let accessibilityIdentifier: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @AccessibilityFocusState private var isQuestionFocused: Bool

    var body: some View {
        VStack(alignment: horizontalAlignment, spacing: Spacing.medium) {
            VStack(alignment: horizontalAlignment, spacing: Spacing.xxSmall) {
                if let title {
                    title
                        .font(.rowTitle)
                }
                message
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(placement == .centered ? .center : .leading)
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($isQuestionFocused)
            .accessibilityIdentifier("\(accessibilityIdentifier)-question")

            AdaptiveButtonRow {
                Button(action: onCancel) {
                    cancelTitle
                }
                .buttonStyle(.insetAction)
                .accessibilityIdentifier("\(accessibilityIdentifier)-cancel")
                Button(role: .destructive, action: onConfirm) {
                    actionTitle
                }
                .buttonStyle(.destructiveAction)
                .accessibilityIdentifier("\(accessibilityIdentifier)-confirm")
            }
            .frame(maxWidth: placement == .centered ? ReadableWidth.floatingCard : .infinity)
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        // VoiceOver reads the question first, as it would an alert's.
        .onAppear { isQuestionFocused = true }
    }

    private var horizontalAlignment: HorizontalAlignment {
        placement == .centered ? .center : .leading
    }

    private var frameAlignment: Alignment {
        placement == .centered ? .center : .leading
    }
}
