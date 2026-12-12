import Observation

/// What the UIKit circle details page shares with the SwiftUI chrome around
/// it (`CircleDetailView` with `CircleDetailUIKitSwitch` on). The chrome,
/// the bar title, the tag push and the sheets, stays SwiftUI and reads this
/// model; `CircleDetailViewController` writes it.
@MainActor
@Observable
final class CircleDetailScreenModel {
    /// The bar title: the back menu, the VoiceOver screen name, and the
    /// principal item once the header has scrolled away.
    var title: String
    /// The space and day under the principal title; nil until the address
    /// loads.
    var subtitle: String?
    /// Whether the header has scrolled under the bar. The controller writes
    /// it only when it changes, so SwiftUI updates once per crossing rather
    /// than once per scroll frame.
    var isHeaderScrolledAway = false
    /// The tag whose page is pushed (`navigationDestination(item:)`).
    var openedTag: String?
    /// The data sources sheet, from the footer button.
    var isShowingDataSources = false
    /// The sign-in sheet, from the signed-out plan button.
    var isShowingSignIn = false
    /// The item list post whose match confidence sheet is up.
    var confidencePost: CatalogShinagakiPost?

    init(title: String) {
        self.title = title
    }

    func openTag(_ tag: String) {
        openedTag = tag
    }

    func setHeaderScrolledAway(_ isScrolledAway: Bool) {
        guard isHeaderScrolledAway != isScrolledAway else { return }
        isHeaderScrolledAway = isScrolledAway
    }
}
