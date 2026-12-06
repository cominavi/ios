import SwiftUI

/// The control that closes a sheet without confirming anything: the
/// system's round glass "x" on iOS 26 and later, a text button before it.
///
/// A sheet that only shows something, or whose choices apply as they are
/// made, has this as its one dismiss control at the top trailing edge:
///
/// ```swift
/// ToolbarItem(placement: .topBarTrailing) {
///     SheetCloseButton { dismiss() }
///         .accessibilityIdentifier("…-close")
/// }
/// ```
///
/// A sheet that confirms something puts it at the leading edge
/// (`.cancellationAction`), opposite the confirm. "Done" is a confirm; do
/// not use it to close. See docs/design-system.md, Sheet toolbars.
///
/// On iOS 26 this is `Button(role: .close)`: the system draws the round
/// button (a custom "x" label in a bar gets a capsule instead) and gives it
/// the label "Close" in every language. Its glyph stays neutral even in a
/// sheet tinted with the accent colour.
struct SheetCloseButton: View {
    /// The title before iOS 26, which had no close button in bars.
    enum Fallback {
        /// "Done": the sheet only shows something, or applies as you go.
        case done
        /// "Cancel": closing leaves a flow without doing it.
        case cancel
    }

    private let fallback: Fallback
    private let action: () -> Void

    init(fallback: Fallback = .done, action: @escaping () -> Void) {
        self.fallback = fallback
        self.action = action
    }

    var body: some View {
        if #available(iOS 26, *) {
            // Neutral like the system's own: a sheet that sets the accent
            // tint for its content would otherwise colour the "x", and
            // only a confirm is coloured.
            Button(role: .close, action: action)
                .tint(.primary)
        } else {
            Button(action: action) {
                switch fallback {
                case .done: Text("Done")
                case .cancel: Text("Cancel")
                }
            }
        }
    }
}
