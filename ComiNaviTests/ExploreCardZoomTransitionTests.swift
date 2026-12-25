import SwiftUI
import UIKit
import XCTest

@testable import ComiNavi

/// A circle page opens out of its card in the gallery and goes back into it
/// (`ExploreCardZoomSource`).
@MainActor
final class ExploreCardZoomTransitionTests: XCTestCase {
    // MARK: The card of a circle

    func testTheCoverIsTheCoverOfTheCardWithItsRoundedCorners() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }

        let cover = try XCTUnwrap(screen.source.gallery?.takeCover(ofCircle: 2))
        let card = try XCTUnwrap(cell(ofCircle: 2, in: window)?.card)
        XCTAssertTrue(cover.isDescendant(of: card))
        XCTAssertEqual(cover.frame, card.coverFrame)
        XCTAssertLessThan(cover.frame.height, card.bounds.height, "The text is not a part of the cover")
        XCTAssertEqual(cover.layer.cornerRadius, Radius.small)
        XCTAssertTrue(card.artwork.layer.superlayer === cover.layer)
        XCTAssertTrue(screen.source.gallery?.takeCover(ofCircle: 2) === cover, "One zoom asks many times")
    }

    func testTheCoverIsFoundByItsCircleAfterTheListChanged() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }
        _ = try XCTUnwrap(screen.source.gallery?.takeCover(ofCircle: 3))

        screen.circles = Array(circles(1...4).reversed()) + circles(5...6)
        try await waitUntil { firstCardIDs(in: window, count: 2) == [4, 3] }

        let cover = try XCTUnwrap(screen.source.gallery?.takeCover(ofCircle: 3))
        let card = try XCTUnwrap(cell(ofCircle: 3, in: window)?.card)
        XCTAssertTrue(cover.isDescendant(of: card))

        screen.circles = circles(5...6)
        try await waitUntil { firstCardIDs(in: window, count: 2) == [5, 6] }
        XCTAssertNil(screen.source.gallery?.takeCover(ofCircle: 3), "The circle is not in the list now")
        for id in [5, 6] {
            let card = try XCTUnwrap(cell(ofCircle: id, in: window)?.card)
            XCTAssertTrue(card.artwork.layer.superlayer === card.layer, "Another circle's card has its own cover")
        }
    }

    func testACardOffTheScreenGivesNoCover() async throws {
        let screen = Screen(circles: circles(1...200))
        let window = try await show(screen)
        defer { window.isHidden = true }

        XCTAssertNotNil(screen.source.gallery?.takeCover(ofCircle: 1))
        XCTAssertNil(screen.source.gallery?.takeCover(ofCircle: 200))
    }

    func testACoverThatTheZoomLeftHiddenShowsAgainInItsCard() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }

        let cover = try XCTUnwrap(screen.source.gallery?.takeCover(ofCircle: 1))
        cover.isHidden = true
        let card = try XCTUnwrap(cover.card)
        card.releaseCoverView()

        XCTAssertNil(cover.superview)
        XCTAssertTrue(card.artwork.layer.superlayer === card.layer)
        XCTAssertEqual(card.artwork.layer.frame, card.coverFrame)
    }

    // MARK: The page that a navigation stack pushes

    /// The zoom has to be on the pushed controller before the push starts:
    /// set later, the page slides in.
    func testThePageAsksForItsCardBeforeItAppearsAndGivesTheCoverBack() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }

        screen.open(1)
        try await waitUntil { screen.pageHasAppeared }
        XCTAssertTrue(screen.coverWasTakenWhenThePageAppeared, "The page opened with a plain push")
        try await waitUntil { navigation(in: window)?.transitionCoordinator == nil }
        XCTAssertNotNil(navigation(in: window)?.topViewController?.preferredTransition)

        screen.selected = nil
        try await waitUntil { navigation(in: window)?.viewControllers.count == 1 }
        let card = try XCTUnwrap(cell(ofCircle: 1, in: window)?.card)
        try await waitUntil { card.artwork.layer.superlayer === card.layer }
    }

    /// A feed update can move the card, or take it away, under the open page.
    func testThePageGoesBackWhenTheListChangedUnderIt() async throws {
        for (changed, isInList) in [(Array(circles(1...4).reversed()), true), (circles(2...4), false)] {
            let screen = Screen(circles: circles(1...4))
            let window = try await show(screen)
            defer { window.isHidden = true }
            screen.open(1)
            try await waitUntil { screen.pageHasAppeared }

            let asked = AskedGallery(try XCTUnwrap(screen.source.gallery))
            screen.source.gallery = asked
            screen.circles = changed
            screen.selected = nil
            try await waitUntil { navigation(in: window)?.viewControllers.count == 1 }
            try await waitUntil {
                navigation(in: window)?.transitionCoordinator == nil
                    && firstCardIDs(in: window, count: 1) == [changed[0].id]
                    && everyCardDrawsItsCover(in: window)
            }
            XCTAssertFalse(asked.answers.isEmpty)
            XCTAssertTrue(asked.answers.allSatisfy { $0 == isInList }, "\(asked.answers)")
        }
    }

    /// SwiftUI can update the page while it is open, and must not put its
    /// own zoom, which has no card, back on it.
    func testThePageKeepsItsCardWhenItsAppearanceChanges() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }
        screen.open(1)
        try await waitUntil { screen.pageHasAppeared && navigation(in: window)?.transitionCoordinator == nil }
        let page = try XCTUnwrap(navigation(in: window)?.topViewController)
        let transition = page.preferredTransition

        window.overrideUserInterfaceStyle = .dark
        window.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        window.layoutIfNeeded()
        try await waitUntil { page.traitCollection.userInterfaceStyle == .dark && page.view.bounds.width > 402 }
        XCTAssertTrue(page.preferredTransition === transition)

        let asked = AskedGallery(try XCTUnwrap(screen.source.gallery))
        screen.source.gallery = asked
        screen.selected = nil
        try await waitUntil { navigation(in: window)?.viewControllers.count == 1 }
        XCTAssertEqual(asked.answers.first, true)
    }

    /// The way back can start before the page has finished to open.
    func testAPageThatClosesWhileItOpensLeavesEveryCoverInItsCard() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }

        for id in [1, 2, 1] {
            screen.open(id)
            try await waitUntil { navigation(in: window)?.viewControllers.count == 2 }
            screen.selected = nil
            try await waitUntil { navigation(in: window)?.viewControllers.count == 1 }
        }
        try await waitUntil {
            navigation(in: window)?.transitionCoordinator == nil && everyCardDrawsItsCover(in: window)
        }
    }

    func testAPageThatNoCardOpenedPushesAsBefore() async throws {
        let screen = Screen(circles: circles(1...4))
        let window = try await show(screen)
        defer { window.isHidden = true }

        screen.selected = screen.circles[0]
        try await waitUntil { screen.pageHasAppeared }
        XCTAssertNil(navigation(in: window)?.topViewController?.preferredTransition)
        XCTAssertFalse(screen.coverWasTakenWhenThePageAppeared)
    }

    // MARK: Helpers

    private func circles(_ ids: ClosedRange<Int>) -> [ExploreCircle] {
        ids.map { id in
            ExploreCircle(
                circle: CirclemsDataSchema.ComiketCircleWC(
                    comiketNo: 104, id: id, pageNo: 1, cutIndex: id, day: 1,
                    blockId: 1, spaceNo: id, spaceNoSub: 0, genreId: 1,
                    circleName: "Circle \(id)", circleKana: nil, penName: "A",
                    bookName: nil, url: nil, mailAddr: nil, description: nil,
                    memo: nil, updateId: 100 + id, updateData: nil, circlems: nil,
                    rss: nil, updateFlag: nil
                ),
                genreName: nil, blockName: "A", tags: []
            )
        }
    }

    private func show(_ screen: Screen) async throws -> UIWindow {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: ScreenView(screen: screen))
        window.isHidden = false
        try await waitUntil { cell(ofCircle: 1, in: window) != nil }
        return window
    }

    private func gallery(in view: UIView) -> UICollectionView? {
        if let gallery = view as? ExploreTouchCancellingCollectionView { return gallery }
        return view.subviews.lazy.compactMap { self.gallery(in: $0) }.first
    }

    private func shownCells(in window: UIWindow) -> [ExploreGalleryCardCell] {
        (gallery(in: window)?.visibleCells ?? [])
            .compactMap { $0 as? ExploreGalleryCardCell }
            .filter { $0.alpha > 0 && !$0.isHidden }
    }

    private func cell(ofCircle id: Int, in window: UIWindow) -> ExploreGalleryCardCell? {
        shownCells(in: window).first { $0.accessibilityIdentifier == "explore-gallery-circle-\(id)" }
    }

    private func everyCardDrawsItsCover(in window: UIWindow) -> Bool {
        let cards = shownCells(in: window).map(\.card)
        return !cards.isEmpty && cards.allSatisfy { $0.artwork.layer.superlayer === $0.layer }
    }

    private func firstCardIDs(in window: UIWindow, count: Int) -> [Int] {
        shownCells(in: window)
            .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            .prefix(count)
            .compactMap { $0.accessibilityIdentifier?.split(separator: "-").last.flatMap { Int($0) } }
    }

    private func navigation(in window: UIWindow) -> UINavigationController? {
        func find(_ controller: UIViewController) -> UINavigationController? {
            (controller as? UINavigationController)
                ?? controller.children.lazy.compactMap(find).first
        }
        return window.rootViewController.flatMap(find)
    }

    private func waitUntil(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("The condition did not become true", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// Passes each question on, and keeps if the card was there.
@MainActor
private final class AskedGallery: ExploreCardZoomGallery {
    private let gallery: any ExploreCardZoomGallery
    private(set) var answers: [Bool] = []

    init(_ gallery: any ExploreCardZoomGallery) {
        self.gallery = gallery
    }

    func takeCover(ofCircle circleID: Int) -> ExploreCardCoverView? {
        let cover = gallery.takeCover(ofCircle: circleID)
        answers.append(cover != nil)
        return cover
    }
}

/// Explore's navigation around the real gallery, with an empty page.
@MainActor
@Observable
private final class Screen {
    var circles: [ExploreCircle]
    var selected: ExploreCircle?
    let model: ExploreModel
    let source = ExploreCardZoomSource()
    var pageHasAppeared = false
    var coverWasTakenWhenThePageAppeared = false

    init(circles: [ExploreCircle]) {
        self.circles = circles
        model = ExploreModel(circles: circles, selectedDay: 1)
    }

    func open(_ id: Int) {
        source.openedCircleID = id
        selected = circles.first { $0.id == id }
    }
}

private struct ScreenView: View {
    @Bindable var screen: Screen

    var body: some View {
        NavigationStack {
            ExploreGalleryCollection(
                circles: screen.circles, model: screen.model, favoriteColorLabels: [:],
                onSelect: { screen.open($0) }, onLongPress: { _ in },
                zoomSource: screen.source, headerLayoutVersion: 0
            ) { EmptyView() }
                .exploreCircleDestination(selection: $screen.selected) { circle in
                    Page { cover in
                        screen.coverWasTakenWhenThePageAppeared = cover
                        screen.pageHasAppeared = true
                    }
                    .zoomsOutOfExploreCard(screen.source, circleID: circle.id)
                }
        }
    }
}

/// Reports, at its `viewDidAppear`, if a card's cover is taken.
private struct Page: UIViewControllerRepresentable {
    let onAppear: (Bool) -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(onAppear: onAppear) }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        let onAppear: (Bool) -> Void

        init(onAppear: @escaping (Bool) -> Void) {
            self.onAppear = onAppear
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            func holdsCover(_ view: UIView) -> Bool {
                view is ExploreCardCoverView || view.subviews.contains(where: holdsCover)
            }
            let gallery = navigationController?.viewControllers.first?.viewIfLoaded
            onAppear(gallery.map(holdsCover) ?? false)
        }
    }
}
