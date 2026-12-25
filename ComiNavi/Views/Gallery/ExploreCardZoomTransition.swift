import SwiftUI
import UIKit

/// Where a circle page zooms out of and back into: the cover of its card in
/// the Explore gallery.
@MainActor
protocol ExploreCardZoomGallery: AnyObject {
    /// The circle's cover, taken from its card, or nil when the card is not
    /// on screen now.
    func takeCover(ofCircle circleID: Int) -> ExploreCardCoverView?
}

/// Holds a card's cover while a circle page zooms out of it and back. The
/// card draws its cover with layers, and the zoom takes a view.
final class ExploreCardCoverView: UIView {
    /// The card the cover goes back to. Nil once it has gone back.
    weak var card: ExploreGalleryCardView?
    /// The last page that took the cover. A page that is still going away
    /// when its circle opens again does not give the new page's cover back.
    fileprivate weak var page: ExploreCardZoomViewController?
}

/// Connects the gallery, a UIKit view, to the circle pages SwiftUI pushes.
@MainActor
final class ExploreCardZoomSource {
    weak var gallery: (any ExploreCardZoomGallery)?
    /// The circle a tap on its gallery card opened. The other ways to a
    /// circle page (the list, a tag page) leave it nil and push as usual.
    var openedCircleID: Int?
}

extension View {
    /// Opens this page of a navigation stack with the system zoom out of the
    /// card that was tapped, when it was opened from the gallery.
    func zoomsOutOfExploreCard(_ source: ExploreCardZoomSource, circleID: Int) -> some View {
        modifier(ExploreCardZoomModifier(source: source, circleID: circleID))
    }
}

private struct ExploreCardZoomModifier: ViewModifier {
    let source: ExploreCardZoomSource
    let circleID: Int
    /// Decided once, when the page is made: another answer later would build
    /// the open page again.
    @State private var isFromCard: Bool
    @Namespace private var namespace

    init(source: ExploreCardZoomSource, circleID: Int) {
        self.source = source
        self.circleID = circleID
        _isFromCard = State(initialValue: source.openedCircleID == circleID)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isFromCard {
            content
                .background {
                    ExploreCardZoomTransition(source: source, circleID: circleID)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
                // SwiftUI puts a zoom on the controller before it pushes it,
                // and UIKit picks the kind of transition then. The view above
                // is made after that, and gives the zoom its source. Alone it
                // is too late: the page slides in and a drag down does not
                // close it.
                .navigationTransition(.zoom(sourceID: circleID, in: namespace))
        } else {
            content
        }
    }
}

/// Zooms the page around it out of a card of the gallery. SwiftUI's own zoom
/// takes only a SwiftUI source view, and the gallery's cards are UIKit cells.
private struct ExploreCardZoomTransition: UIViewControllerRepresentable {
    let source: ExploreCardZoomSource
    let circleID: Int

    func makeUIViewController(context: Context) -> ExploreCardZoomViewController {
        ExploreCardZoomViewController(source: source, circleID: circleID)
    }

    func updateUIViewController(_ controller: ExploreCardZoomViewController, context: Context) {
        controller.setTransitionOfPage()
    }

    /// SwiftUI can take the page away without a `viewDidDisappear`.
    static func dismantleUIViewController(_ controller: ExploreCardZoomViewController, coordinator: ()) {
        controller.giveCoverBack()
    }
}

final class ExploreCardZoomViewController: UIViewController {
    private let source: ExploreCardZoomSource
    private let circleID: Int
    private weak var cover: ExploreCardCoverView?
    /// Asks for the cover at each transition, also at the start of the way
    /// back: the cards can have moved, or this one can be gone, since the
    /// page opened. Without a view the system zooms from the middle.
    private lazy var transition = UIViewController.Transition.zoom { [weak self] _ in
        self?.takeCover()
    }

    init(source: ExploreCardZoomSource, circleID: Int) {
        self.source = source
        self.circleID = circleID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let view = UIView()
        view.isUserInteractionEnabled = false
        self.view = view
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        setTransitionOfPage()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        setTransitionOfPage()
    }

    /// Runs when the way back has ended, not when it is cancelled, and also
    /// when a page opens over this one. The next transition asks for the
    /// cover again.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        giveCoverBack()
    }

    private func takeCover() -> UIView? {
        let taken = source.gallery?.takeCover(ofCircle: circleID)
        if taken !== cover {
            giveCoverBack()
        }
        taken?.page = self
        cover = taken
        return taken
    }

    fileprivate func giveCoverBack() {
        guard let cover, cover.page === self else { return }
        self.cover = nil
        cover.card?.releaseCoverView()
    }

    func setTransitionOfPage() {
        guard parent != nil else { return }
        var page: UIViewController = self
        while let next = page.parent, !(next is UINavigationController) {
            page = next
        }
        if page.preferredTransition !== transition {
            page.preferredTransition = transition
        }
    }
}
