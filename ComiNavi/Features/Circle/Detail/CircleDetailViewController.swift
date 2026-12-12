import SwiftUI
import UIKit

/// The SwiftUI entry to `CircleDetailViewController`, for `CircleDetailView`
/// with `CircleDetailUIKitSwitch` on. SwiftUI keeps the chrome (the bar
/// title, the principal item, the tag push, the sheets); this representable
/// is only the content, as in `SharedPlanList`. Give it `.ignoresSafeArea()`:
/// UIKit then owns every inset, the keyboard included.
struct CircleDetailHostedPage<Content: View>: UIViewControllerRepresentable {
    let model: CircleDetailScreenModel
    let dataSource: CirclemsDataSource
    let header: CircleDetailHeaderContent
    let headerIslands: CircleDetailHeaderIslands
    let onOpenMap: () -> Void
    /// The sections under the header.
    let content: Content

    @Environment(AppPowerPolicy.self) private var powerPolicy: AppPowerPolicy?

    func makeUIViewController(context: Context) -> CircleDetailViewController {
        CircleDetailViewController(model: model, dataSource: dataSource)
    }

    func updateUIViewController(_ controller: CircleDetailViewController, context: Context) {
        // A hosted SwiftUI tree starts from a fresh environment: the values
        // the app root injects (ComiNaviApp) do not reach it. The haptics
        // instance must be the root's own, because the root plays its cues.
        let haptics = context.environment.appHapticFeedback
        let powerPolicy = powerPolicy
        let environment: (AnyView) -> AnyView = { view in
            AnyView(view.environment(\.appHapticFeedback, haptics).environment(powerPolicy))
        }
        controller.wrapEnvironment = environment
        controller.onOpenMap = onOpenMap
        controller.onCopyLocation = { haptics?.play(.copyConfirmation) }
        controller.update(header: header, islands: headerIslands)
        controller.setContent(environment(AnyView(content)))
    }
}

/// The header's links and actions.
struct CircleDetailHeaderIslands {
    var xProfile: (profile: CircleXProfile, prefersHandle: Bool)?
    var links: [CircleExternalLink]
    var actions: CircleDetailActionsView.Content
    var onToggleFavorite: () -> Void
    var onSignIn: () -> Void
}

/// Circle details in UIKit (cominavi/cominavi#102). For now the content is
/// the SwiftUI sections in one child `UIHostingController`, so the page's
/// pixels match the SwiftUI page by construction and only the hosting is
/// new: a `UIScrollView` with automatic insets under the SwiftUI bar,
/// header scroll-away reporting, and keyboard handling for the private note.
final class CircleDetailViewController: UIViewController, UIScrollViewDelegate {
    let model: CircleDetailScreenModel
    var wrapEnvironment: (AnyView) -> AnyView = { $0 }
    var onOpenMap: () -> Void = {}
    var onCopyLocation: () -> Void = {}

    let scrollView = UIScrollView()
    /// The header and the sections, in the readable column.
    private let column = UIStackView()
    private let header: CircleDetailHeaderView
    private let xProfile = CircleXProfileCardView()
    private let links = CircleLinkChipsView()
    private let actions = CircleDetailActionsView()
    private let content = UIHostingController(rootView: AnyView(EmptyView()))
    private var contentHeight: NSLayoutConstraint!
    private var contentLeading: NSLayoutConstraint!
    private var contentTrailing: NSLayoutConstraint!

    init(model: CircleDetailScreenModel, dataSource: CirclemsDataSource) {
        self.model = model
        header = CircleDetailHeaderView(
            dataSource: dataSource,
            xProfile: xProfile,
            links: links,
            actions: actions
        )
        super.init(nibName: nil, bundle: nil)
    }

    func update(header content: CircleDetailHeaderContent, islands: CircleDetailHeaderIslands) {
        loadViewIfNeeded()
        header.update(content)
        if let profile = islands.xProfile {
            xProfile.update(profile: profile.profile, prefersHandle: profile.prefersHandle)
        }
        links.update(links: islands.links)
        header.setIslandVisibility(xProfile: islands.xProfile != nil, links: !islands.links.isEmpty)
        actions.onToggleFavorite = islands.onToggleFavorite
        actions.onSignIn = islands.onSignIn
        actions.update(islands.actions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = .clear
        // The bar and the tab bar (and its bottom accessory) become content
        // insets, as for SwiftUI's ScrollView, and the bar sees this scroll
        // view for its scroll edge appearance.
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.alwaysBounceVertical = true
        // A vertical page, as SwiftUI's ScrollView: no horizontal bar for
        // VoiceOver to find.
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        // The SwiftUI page puts the identifier on its scroll view; UI tests
        // and the baseline wait for it.
        scrollView.accessibilityIdentifier = "circle-detail-screen"
        view.addSubview(scrollView)

        xProfile.onOpen = { UIApplication.shared.open($0) }
        links.onOpen = { UIApplication.shared.open($0) }
        header.onOpenMap = { [weak self] in self?.onOpenMap() }
        header.onCopy = { [weak self] in self?.onCopyLocation() }
        header.onOpenLightbox = { [weak self] image, label in
            self?.presentLightbox(image: image, label: label)
        }

        addChild(content)
        // The scroll view's insets already hold the bars, and the scroll
        // view moves above the keyboard, so the hosted sections take no
        // safe area of their own. Otherwise SwiftUI would pad them for the
        // keyboard and they would jump.
        content.safeAreaRegions = []
        content.view.backgroundColor = .clear
        content.view.translatesAutoresizingMaskIntoConstraints = false
        contentHeight = content.view.heightAnchor.constraint(equalToConstant: 0)
        contentHeight.isActive = true

        // The SwiftUI page's column: a gutter on each side, at most the
        // readable width, 20 pt above the header and 24 pt between sections.
        // The sections draw their own side padding and bottom padding.
        let headerRow = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(header)
        let readable = header.widthAnchor.constraint(
            equalTo: headerRow.widthAnchor,
            constant: -2 * Spacing.screenGutter
        )
        readable.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: Spacing.xLarge),
            header.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),
            header.centerXAnchor.constraint(equalTo: headerRow.centerXAnchor),
            header.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.content),
            header.leadingAnchor.constraint(greaterThanOrEqualTo: headerRow.leadingAnchor, constant: Spacing.screenGutter),
            readable,
        ])

        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.sectionGap
        column.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(headerRow)
        column.addArrangedSubview(content.view)
        scrollView.addSubview(column)
        content.didMove(toParent: self)

        let guide = scrollView.contentLayoutGuide
        contentLeading = column.leadingAnchor.constraint(equalTo: guide.leadingAnchor)
        contentTrailing = guide.trailingAnchor.constraint(equalTo: column.trailingAnchor)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // The scroll view reaches the bottom edge, under the tab bar.
            // The keyboard layout guide is not used: inside the hosting
            // controller it sometimes had no frame, and the scroll view
            // then collapsed to zero height and the page showed nothing.
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            guide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            column.topAnchor.constraint(equalTo: guide.topAnchor),
            column.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            contentLeading,
            contentTrailing,
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChangeFrame),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardDidShow),
            name: UIResponder.keyboardDidShowNotification,
            object: nil
        )
    }

    /// Replaces the hosted sections. SwiftUI calls it on every update of
    /// the page, and the hosted tree keeps its state because the view type
    /// does not change.
    func setContent(_ sections: some View) {
        content.rootView = AnyView(
            sections
                // Proposes no height, as a vertical ScrollView does, and
                // reports the height that results so the scroll view's
                // content size follows it.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { [weak self] height in
                    self?.contentHeightDidChange(height)
                }
                .frame(maxHeight: .infinity, alignment: .top)
        )
    }

    private func contentHeightDidChange(_ height: CGFloat) {
        guard abs(contentHeight.constant - height) > 0.5 else { return }
        contentHeight.constant = height
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // SwiftUI's ScrollView keeps its content inside the side safe areas
        // (an iPhone in landscape); the automatic insets cover only the top
        // and bottom.
        contentLeading.constant = view.safeAreaInsets.left
        contentTrailing.constant = view.safeAreaInsets.right
    }

    // MARK: Header scroll-away

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateHeaderScrolledAway()
    }

    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        updateHeaderScrolledAway()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeaderScrolledAway()
    }

    /// The bar repeats the name and address once the header is under it:
    /// the same test as the SwiftUI page's `onScrollGeometryChange`.
    private func updateHeaderScrolledAway() {
        guard isViewLoaded else { return }
        // The header's height without the padding above it, as the SwiftUI
        // page measures it.
        let headerHeight = header.bounds.height
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        model.setHeaderScrolledAway(headerHeight > 0 && scrolled > headerHeight)
    }

    // MARK: Lightbox

    private func presentLightbox(image: UIImage, label: String) {
        let lightbox = UIHostingController(
            rootView: wrapEnvironment(AnyView(
                ShinagakiLightbox(image: image, accessibilityLabel: label)
                    .dismissesOnDownwardDrag()
            ))
        )
        lightbox.modalPresentationStyle = .overFullScreen
        lightbox.view.backgroundColor = .clear
        present(lightbox, animated: true)
    }

    // MARK: Keyboard

    /// Insets the content by the part of the keyboard that covers the
    /// scroll view beyond its safe area.
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let screenFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = view.window else { return }
        let keyboard = view.convert(window.convert(screenFrame, from: nil), from: window)
        let overlap = max(0, view.bounds.maxY - keyboard.minY - view.safeAreaInsets.bottom)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
    }

    /// Scrolls the focused field (the private note) above the keyboard.
    @objc private func keyboardDidShow(_ notification: Notification) {
        guard let responder = Self.firstResponder(in: content.view) else { return }
        let frame = responder.convert(responder.bounds, to: scrollView)
        scrollView.scrollRectToVisible(frame.insetBy(dx: 0, dy: -Spacing.medium), animated: true)
    }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let responder = firstResponder(in: subview) { return responder }
        }
        return nil
    }
}
