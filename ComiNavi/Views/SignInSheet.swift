import SwiftUI

/// `SignInView` presented as a sheet over the app, from Profile or from a
/// circle page. It has one dismiss control, `SheetCloseButton` at the top
/// trailing edge: the sheet confirms nothing itself and holds no typing, so
/// closing it loses nothing (docs/design-system.md, Sheet toolbars).
///
/// The forced sign-in at launch is not a sheet and has no close.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SignInView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        // Before iOS 26: "Cancel", as closing leaves sign-in
                        // without doing it.
                        SheetCloseButton(fallback: .cancel) { dismiss() }
                            .accessibilityIdentifier("sign-in-sheet-close")
                    }
                }
        }
        .trackPage(.signIn, .sheet)
    }
}
