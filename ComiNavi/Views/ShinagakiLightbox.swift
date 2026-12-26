import SwiftUI
import UIKit

enum ShinagakiArtworkLayout {
    static let a4PortraitAspectRatio = CGFloat(210) / CGFloat(297)
    static let maximumZoomMultiplier = CGFloat(6)
    static let doubleTapZoomMultiplier = CGFloat(2.5)

    static func previewAspectRatio(for imageSize: CGSize) -> CGFloat {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return a4PortraitAspectRatio
        }
        return imageSize.width / imageSize.height
    }

    static func minimumZoomScale(
        imageSize: CGSize,
        viewportSize: CGSize
    ) -> CGFloat {
        guard imageSize.width > 0,
              imageSize.height > 0,
              viewportSize.width > 0,
              viewportSize.height > 0
        else { return 1 }

        return min(
            viewportSize.width / imageSize.width,
            viewportSize.height / imageSize.height
        )
    }

    static func doubleTapTargetScale(
        currentScale: CGFloat,
        minimumScale: CGFloat,
        maximumScale: CGFloat
    ) -> CGFloat {
        guard minimumScale > 0, maximumScale >= minimumScale else {
            return currentScale
        }
        if currentScale > minimumScale + 0.01 {
            return minimumScale
        }
        return min(
            minimumScale * doubleTapZoomMultiplier,
            maximumScale
        )
    }

}

struct ShinagakiLightboxPage: Identifiable {
    let id: String
    let accessibilityLabel: String
    let image: UIImage?
    let originalURL: URL?
    let previewURL: URL?

    var displayURL: URL? {
        previewURL ?? originalURL
    }

    var imageLoadURLs: [URL] {
        var seen = Set<URL>()
        return [previewURL, originalURL]
            .compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    init(
        id: String,
        image: UIImage,
        accessibilityLabel: String
    ) {
        self.init(
            id: id,
            accessibilityLabel: accessibilityLabel,
            image: image,
            originalURL: nil,
            previewURL: nil
        )
    }

    init(
        id: String,
        media: CatalogShinagakiMedia,
        accessibilityLabel: String,
        image: UIImage? = nil
    ) {
        let originalURL: URL?
        let previewURL: URL?
        switch media.kind {
        case .photo, .animatedGIF, .unknown:
            originalURL = media.url
            previewURL = media.previewURL
        case .video:
            // The lightbox displays a video's still preview. Never treat the
            // MP4 as an exportable image or download it through the image path.
            originalURL = media.previewURL
            previewURL = nil
        }
        self.init(
            id: id,
            accessibilityLabel: accessibilityLabel,
            image: image,
            originalURL: originalURL,
            previewURL: previewURL
        )
    }

    private init(
        id: String,
        accessibilityLabel: String,
        image: UIImage?,
        originalURL: URL?,
        previewURL: URL?
    ) {
        self.id = id
        self.accessibilityLabel = accessibilityLabel
        self.image = image
        self.originalURL = originalURL
        self.previewURL = previewURL
    }

    func withInitialImage(_ image: UIImage) -> Self {
        return Self(
            id: id,
            accessibilityLabel: accessibilityLabel,
            image: image,
            originalURL: originalURL,
            previewURL: previewURL
        )
    }

    @MainActor
    func loadImage(
        using loader: (URL) async -> UIImage?
    ) async -> UIImage? {
        for url in imageLoadURLs {
            guard !Task.isCancelled else { return nil }
            if let image = await loader(url) {
                return image
            }
        }
        return nil
    }

    static func pages(
        postID: String,
        media: [CatalogShinagakiMedia],
        accessibilityLabel: String
    ) -> [Self] {
        let visibleMedia = media.enumerated().filter { _, item in
            item.kind != .video || item.previewURL != nil
        }
        return visibleMedia.enumerated().map { pageIndex, source in
            let (mediaIndex, item) = source
            let pageAccessibilityLabel = String(
                localized: "Image \(pageIndex + 1) of \(visibleMedia.count): \(accessibilityLabel)",
                comment: "Accessibility label for one image in a multi-image Shinagaki post."
            )
            return Self(
                id: "\(postID)-media-\(mediaIndex)",
                media: item,
                accessibilityLabel: pageAccessibilityLabel
            )
        }
    }
}

struct ShinagakiLightboxPresentation: Identifiable {
    let id = UUID()
    let pages: [ShinagakiLightboxPage]
    let selectedPageID: ShinagakiLightboxPage.ID

    init?(
        pages: [ShinagakiLightboxPage],
        selectedPageID: ShinagakiLightboxPage.ID
    ) {
        guard !pages.isEmpty,
              pages.contains(where: { $0.id == selectedPageID })
        else { return nil }
        self.pages = pages
        self.selectedPageID = selectedPageID
    }
}

struct ShinagakiLightboxCircleContext {
    let circle: ExploreCircle
    let dataSource: CirclemsDataSource
    let onOpenCircle: () -> Void
}

struct ShinagakiLightbox: View {
    let pages: [ShinagakiLightboxPage]
    private let photoSaver: ShinagakiPhotoSaver
    private let circleContext: ShinagakiLightboxCircleContext?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPageID: ShinagakiLightboxPage.ID
    @State private var activeImageAction: ShinagakiLightboxImageAction?
    @State private var imageActionTask: Task<Void, Never>?
    @State private var sharePresentation: ShinagakiSharePresentation?
    @State private var imageActionAlert: ShinagakiLightboxAlert?
    @State private var zoomedPageIDs: Set<ShinagakiLightboxPage.ID> = []
    @State private var dismissDragOffset: CGFloat = 0
    private var isDragToDismissEnabled = false

    init(
        image: UIImage,
        accessibilityLabel: String,
        photoSaver: ShinagakiPhotoSaver = ShinagakiPhotoSaver(),
        circleContext: ShinagakiLightboxCircleContext? = nil
    ) {
        let page = ShinagakiLightboxPage(
            id: "single-image",
            image: image,
            accessibilityLabel: accessibilityLabel
        )
        pages = [page]
        self.photoSaver = photoSaver
        self.circleContext = circleContext
        _selectedPageID = State(initialValue: page.id)
    }

    init(
        presentation: ShinagakiLightboxPresentation,
        photoSaver: ShinagakiPhotoSaver = ShinagakiPhotoSaver(),
        circleContext: ShinagakiLightboxCircleContext? = nil
    ) {
        pages = presentation.pages
        self.photoSaver = photoSaver
        self.circleContext = circleContext
        _selectedPageID = State(initialValue: presentation.selectedPageID)
    }

    init(
        pages: [ShinagakiLightboxPage],
        selectedPageID: ShinagakiLightboxPage.ID,
        photoSaver: ShinagakiPhotoSaver = ShinagakiPhotoSaver(),
        circleContext: ShinagakiLightboxCircleContext? = nil
    ) {
        precondition(!pages.isEmpty)
        self.pages = pages
        self.photoSaver = photoSaver
        self.circleContext = circleContext
        _selectedPageID = State(
            initialValue: pages.contains(where: { $0.id == selectedPageID })
                ? selectedPageID
                : pages[0].id
        )
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(backdropOpacity)
                .ignoresSafeArea()

            pager
                .offset(y: dismissDragOffset)
                .simultaneousGesture(
                    dismissDragGesture,
                    including: canDragToDismiss ? .all : .subviews
                )

            imageActionControls
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: .topLeading
                )
                .padding(.top, Spacing.small)
                .padding(.leading, Spacing.large)

            Button {
                dismiss()
            } label: {
                LucideIcon("xmark", size: IconSize.inline)
                    .foregroundStyle(.white)
                    .frame(width: HitArea.minimum, height: HitArea.minimum)
                    .surface(.floating, padding: 0)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("shinagaki-lightbox-close")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, Spacing.small)
            .padding(.trailing, Spacing.large)

            if pages.count > 1 || circleContext != nil {
                VStack(spacing: Spacing.small) {
                    if pages.count > 1 {
                        // The floating surface's 24 pt radius makes a capsule at
                        // this 44 pt height.
                        Text("Page \(selectedPageIndex + 1) of \(pages.count)")
                            .font(.control)
                            .foregroundStyle(.white)
                            .singleLineToken()
                            .padding(.horizontal, Spacing.medium)
                            .frame(minHeight: HitArea.minimum)
                            .surface(.floating, padding: 0)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(
                                "Page \(selectedPageIndex + 1) of \(pages.count)"
                            )
                            .accessibilityValue(
                                "\(selectedPageIndex + 1)/\(pages.count)"
                            )
                            .accessibilityAdjustableAction { direction in
                                movePage(direction)
                            }
                            .accessibilityIdentifier(
                                "shinagaki-lightbox-page-indicator"
                            )
                    }

                    if let circleContext {
                        ShinagakiLightboxCircleBar(context: circleContext) {
                            dismiss()
                            circleContext.onOpenCircle()
                        }
                        .id(circleContext.circle.id)
                    }
                }
                .padding(.horizontal, Spacing.large)
                .padding(.bottom, Spacing.large)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: .bottom
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A drag-to-dismiss presentation uses a clear presentation background,
        // so the backdrop above fades to reveal the screen underneath.
        .background(isDragToDismissEnabled ? Color.clear : Color.black)
        // Keep the dark controls local to the lightbox. `preferredColorScheme`
        // is a presentation-level preference and can change the presenting
        // app's appearance while this sheet is shown.
        .environment(\.colorScheme, .dark)
        .sheet(item: $sharePresentation) { presentation in
            ShinagakiShareSheet(payload: presentation.payload) {
                sharePresentation = nil
            }
        }
        .alert(
            imageActionAlert?.title ?? "",
            isPresented: Binding(
                get: { imageActionAlert != nil },
                set: { isPresented in
                    if !isPresented { imageActionAlert = nil }
                }
            ),
            presenting: imageActionAlert
        ) { _ in
            Button("OK", role: .cancel) {
                imageActionAlert = nil
            }
        } message: { alert in
            if let message = alert.message {
                Text(message)
            }
        }
        .onDisappear {
            cancelImageAction()
        }
        .accessibilityAction(.escape) {
            dismiss()
        }
    }

    /// Lets a full-screen presentation close with a downward drag, as a
    /// sheet would. Pass `.presentationBackground(.clear)` with it so the
    /// presenting screen shows through while the image follows the finger.
    func dismissesOnDownwardDrag() -> Self {
        var copy = self
        copy.isDragToDismissEnabled = true
        return copy
    }

    private var canDragToDismiss: Bool {
        isDragToDismissEnabled && !zoomedPageIDs.contains(selectedPageID)
    }

    private var backdropOpacity: Double {
        1 - min(Double(dismissDragOffset) / 600, 0.5)
    }

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let translation = value.translation
                // Horizontal drags page through the pager; only a
                // mostly-downward drag moves the image.
                guard translation.height > 0,
                      abs(translation.height) > abs(translation.width)
                else {
                    if dismissDragOffset != 0 { dismissDragOffset = 0 }
                    return
                }
                dismissDragOffset = translation.height
            }
            .onEnded { value in
                guard dismissDragOffset > 0 else { return }
                if dismissDragOffset > 120 || value.predictedEndTranslation.height > 320 {
                    dismiss()
                } else {
                    withAnimation(.spring(duration: 0.25)) {
                        dismissDragOffset = 0
                    }
                }
            }
    }

    /// Full-bleed horizontal pager. A paged `TabView` is backed by a UIKit
    /// collection view that still applies the window's safe-area insets to
    /// its content offset, so on a device with an asymmetric side inset
    /// (iPhone Duo, landscape iPhone) each page sat shifted by that inset and
    /// the next page showed at the edge. A SwiftUI scroll view that ignores
    /// the safe area pages by its own full width instead. Each page takes the
    /// full container size, including the top and bottom insets; the
    /// controls stay in the safe container.
    private var pager: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(pages) { page in
                            ShinagakiLightboxPageView(page: page) { isZoomed in
                                if isZoomed {
                                    zoomedPageIDs.insert(page.id)
                                } else {
                                    zoomedPageIDs.remove(page.id)
                                }
                            }
                            .frame(
                                width: proxy.size.width,
                                height: proxy.size.height
                            )
                            .accessibilityIdentifier(
                                "shinagaki-lightbox-page-\(page.id)"
                            )
                            .id(page.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: scrolledPageID)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .accessibilityIdentifier("shinagaki-lightbox")
                .onAppear {
                    reader.scrollTo(selectedPageID)
                }
                // Keep the selected page in place when the window resizes
                // (rotation, iPad multitasking, iPhone Duo pose changes).
                .onChange(of: proxy.size) {
                    reader.scrollTo(selectedPageID)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var scrolledPageID: Binding<ShinagakiLightboxPage.ID?> {
        Binding(
            get: { selectedPageID },
            set: { newValue in
                if let newValue, newValue != selectedPageID {
                    selectedPageID = newValue
                }
            }
        )
    }

    private var imageActionControls: some View {
        HStack(spacing: Spacing.small) {
            Button {
                startImageAction(.share)
            } label: {
                imageActionLabel(for: .share)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share image")
            .accessibilityIdentifier("shinagaki-lightbox-share")

            Button {
                startImageAction(.save)
            } label: {
                imageActionLabel(for: .save)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save image")
            .accessibilityIdentifier("shinagaki-lightbox-save")
        }
        .disabled(activeImageAction != nil)
    }

    @ViewBuilder
    private func imageActionLabel(
        for kind: ShinagakiLightboxImageAction.Kind
    ) -> some View {
        Group {
            if activeImageAction?.kind == kind {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            } else {
                switch kind {
                case .share:
                    LucideIcon("square.and.arrow.up", size: IconSize.inline)
                case .save:
                    LucideIcon("download", size: IconSize.inline)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: HitArea.minimum, height: HitArea.minimum)
        // The floating surface's 24 pt radius rounds this 44 pt square into
        // a circle.
        .surface(.floating, padding: 0)
        .contentShape(.circle)
    }

    private var selectedPageIndex: Int {
        pages.firstIndex(where: { $0.id == selectedPageID }) ?? 0
    }

    private func movePage(_ direction: AccessibilityAdjustmentDirection) {
        let targetIndex: Int
        switch direction {
        case .increment:
            targetIndex = min(selectedPageIndex + 1, pages.count - 1)
        case .decrement:
            targetIndex = max(selectedPageIndex - 1, 0)
        @unknown default:
            return
        }
        selectedPageID = pages[targetIndex].id
    }

    private func startImageAction(
        _ kind: ShinagakiLightboxImageAction.Kind
    ) {
        guard activeImageAction == nil,
              let action = ShinagakiLightboxImageAction(
                  kind: kind,
                  pages: pages,
                  selectedPageID: selectedPageID
              )
        else { return }
        let page = action.page
        activeImageAction = action
        imageActionTask = Task { @MainActor in
            switch kind {
            case .share:
                guard let payload = await page.imageExportPayload() else {
                    guard isCurrentImageAction(action), !Task.isCancelled else { return }
                    imageActionAlert = .imageUnavailable
                    completeImageAction(action)
                    return
                }
                guard isCurrentImageAction(action),
                      !Task.isCancelled
                else {
                    payload.removeTemporaryFile()
                    completeImageAction(action)
                    return
                }
                sharePresentation = ShinagakiSharePresentation(
                    payload: payload
                )
            case .save:
                guard let exportData = await page.imageExportData() else {
                    guard isCurrentImageAction(action), !Task.isCancelled else { return }
                    imageActionAlert = .saveFailed
                    completeImageAction(action)
                    return
                }
                guard isCurrentImageAction(action),
                      !Task.isCancelled
                else { return }
                let status = await photoSaver.save(exportData.data)
                guard isCurrentImageAction(action), !Task.isCancelled else { return }
                imageActionAlert = ShinagakiLightboxAlert(saveStatus: status)
            }
            completeImageAction(action)
        }
    }

    private func isCurrentImageAction(
        _ action: ShinagakiLightboxImageAction
    ) -> Bool {
        activeImageAction?.id == action.id
    }

    private func completeImageAction(
        _ action: ShinagakiLightboxImageAction
    ) {
        guard isCurrentImageAction(action) else { return }
        activeImageAction = nil
        imageActionTask = nil
    }

    private func cancelImageAction() {
        imageActionTask?.cancel()
        imageActionTask = nil
        activeImageAction = nil
    }
}

struct ShinagakiLightboxImageAction: Identifiable {
    enum Kind: Equatable {
        case share
        case save
    }

    let id = UUID()
    let kind: Kind
    let page: ShinagakiLightboxPage

    init?(
        kind: Kind,
        pages: [ShinagakiLightboxPage],
        selectedPageID: ShinagakiLightboxPage.ID
    ) {
        guard let page = pages.first(where: { $0.id == selectedPageID }) else {
            return nil
        }
        self.kind = kind
        self.page = page
    }
}

private struct ShinagakiSharePresentation: Identifiable {
    let id = UUID()
    let payload: ShinagakiImageExportPayload
}

enum ShinagakiLightboxAlert: Int, Identifiable, Equatable {
    case saved
    case photoAccessRequired
    case saveFailed
    case imageUnavailable

    var id: Int { rawValue }

    init(saveStatus: ShinagakiPhotoSaveStatus) {
        self = switch saveStatus {
        case .saved: .saved
        case .permissionDenied, .restricted: .photoAccessRequired
        case .failed, .cancelled: .saveFailed
        }
    }

    var title: String {
        switch self {
        case .saved:
            String(localized: "Image saved")
        case .photoAccessRequired, .saveFailed:
            String(localized: "Couldn’t save image")
        case .imageUnavailable:
            String(localized: "Image unavailable")
        }
    }

    var message: String? {
        switch self {
        case .photoAccessRequired:
            String(localized: "Photo access is required to save images")
        case .saved, .saveFailed, .imageUnavailable:
            nil
        }
    }
}

struct ShinagakiShareSheet: UIViewControllerRepresentable {
    let payload: ShinagakiImageExportPayload
    let onCompletion: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(payload: payload, onCompletion: onCompletion)
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [payload.fileURL],
            applicationActivities: nil
        )
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in
                context.coordinator.finish(notify: true)
            }
        }
        return controller
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}

    static func dismantleUIViewController(
        _ uiViewController: UIActivityViewController,
        coordinator: Coordinator
    ) {
        coordinator.finish(notify: false)
    }

    @MainActor
    final class Coordinator {
        private let payload: ShinagakiImageExportPayload
        private let onCompletion: @MainActor () -> Void
        private var didFinish = false

        init(
            payload: ShinagakiImageExportPayload,
            onCompletion: @escaping @MainActor () -> Void
        ) {
            self.payload = payload
            self.onCompletion = onCompletion
        }

        func finish(notify: Bool) {
            guard !didFinish else { return }
            didFinish = true
            payload.removeTemporaryFile()
            if notify {
                onCompletion()
            }
        }
    }
}

private struct ShinagakiLightboxCircleBar: View {
    let context: ShinagakiLightboxCircleContext
    let onOpenCircle: () -> Void
    @State private var planModel: CircleUserPlanModel
    @State private var hasLoadedDetails = false

    init(context: ShinagakiLightboxCircleContext, onOpenCircle: @escaping () -> Void) {
        self.context = context
        self.onOpenCircle = onOpenCircle
        _planModel = State(
            initialValue: CircleUserPlanModel(
                circles: context.circle.circles,
                dataSource: context.dataSource
            )
        )
    }

    var body: some View {
        HStack(spacing: Spacing.small) {
            Button {
                planModel.toggleFavorite()
            } label: {
                HStack(spacing: Spacing.xSmall) {
                    LucideIcon(
                        planModel.isFavorite ? "star.fill" : "star",
                        size: IconSize.inline
                    )
                    .foregroundStyle(planModel.isFavorite ? Color.yellow : Color.white)

                    Text(planModel.isFavorite ? "Favorited" : "Favorite")
                        .font(.control)
                        .foregroundStyle(.white)
                        .singleLineToken()
                }
                .padding(.horizontal, Spacing.medium)
                .frame(minHeight: HitArea.minimum)
                .surface(.floating, padding: 0)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .disabled(!hasLoadedDetails || planModel.isFavoriteUnavailable)
            .opacity(hasLoadedDetails ? 1 : 0.65)
            .accessibilityLabel(
                planModel.isFavorite ? "Remove from favorites" : "Add to favorites"
            )
            .accessibilityIdentifier("shinagaki-lightbox-favorite")

            Button(action: onOpenCircle) {
                HStack(spacing: Spacing.xSmall) {
                    let spaceLabel = context.circle.spaceLabel
                    if !spaceLabel.isEmpty {
                        Text(verbatim: spaceLabel)
                            .font(.control.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                            .singleLineToken()
                    }

                    Text("Circle details")
                        .font(.control)
                        .foregroundStyle(.white)
                        .singleLineToken()

                    LucideIcon("chevron.forward", size: IconSize.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, Spacing.medium)
                .frame(minHeight: HitArea.minimum)
                .surface(.floating, padding: 0)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shinagaki-lightbox-open-circle")
        }
        .onChange(of: planModel.saveState) { _, state in
            guard case .failed(let message) = state else { return }
            AppToast.showError(
                String(localized: "Could not save circle"),
                subtitle: message
            )
            planModel.dismissSaveError()
        }
        .task(id: context.circle.id) {
            hasLoadedDetails = false
            var publicIDs: [Int: Int] = [:]
            for member in context.circle.circles {
                guard !Task.isCancelled else { return }
                let details = await context.dataSource.getCircleDetails(circleID: member.id)
                guard !Task.isCancelled else { return }
                if let wcID = details.extensionRecord?.WCId {
                    publicIDs[member.id] = wcID
                }
            }
            guard !Task.isCancelled else { return }
            await planModel.load(publicCircleIDsByCatalogID: publicIDs)
            guard !Task.isCancelled else { return }
            hasLoadedDetails = true
        }
    }
}

private struct ShinagakiLightboxPageView: View {
    let page: ShinagakiLightboxPage
    let onZoomStateChange: (Bool) -> Void

    @State private var image: UIImage?
    @State private var didFail = false

    init(
        page: ShinagakiLightboxPage,
        onZoomStateChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.page = page
        self.onZoomStateChange = onZoomStateChange
        _image = State(initialValue: page.image)
    }

    var body: some View {
        Group {
            if let image {
                ZoomableShinagakiImage(
                    image: image,
                    accessibilityLabel: page.accessibilityLabel,
                    onZoomStateChange: onZoomStateChange
                )
            } else if didFail {
                LucideContentUnavailableView(
                    "Image unavailable",
                    icon: "photo.badge.exclamationmark"
                )
                .foregroundStyle(.white)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: page.displayURL) {
            await loadImageIfNeeded()
        }
    }

    private func loadImageIfNeeded() async {
        guard image == nil, !page.imageLoadURLs.isEmpty else { return }
        didFail = false
        guard let decodedImage = await page.loadImage(using: { url in
            await RemoteImagePipeline.image(
                for: url,
                category: .shinagaki
            )
        }),
              !Task.isCancelled
        else {
            if !Task.isCancelled {
                didFail = true
            }
            return
        }
        image = decodedImage
    }
}

private struct ZoomableShinagakiImage: UIViewRepresentable {
    let image: UIImage
    let accessibilityLabel: String
    let onZoomStateChange: (Bool) -> Void

    func makeUIView(context: Context) -> ShinagakiZoomScrollView {
        let scrollView = ShinagakiZoomScrollView()
        scrollView.onZoomStateChange = onZoomStateChange
        scrollView.configure(
            image: image,
            accessibilityLabel: accessibilityLabel
        )
        return scrollView
    }

    func updateUIView(
        _ scrollView: ShinagakiZoomScrollView,
        context: Context
    ) {
        scrollView.onZoomStateChange = onZoomStateChange
        scrollView.configure(
            image: image,
            accessibilityLabel: accessibilityLabel
        )
    }
}

@MainActor
final class ShinagakiZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private struct ProgrammaticZoom {
        let imagePoint: CGPoint
        let targetScale: CGFloat
    }

    /// Called when the image moves between its fitted and zoomed states, so
    /// the lightbox can turn drag-to-dismiss off while the image pans.
    var onZoomStateChange: ((Bool) -> Void)?

    private let zoomImageView = UIImageView()
    private var isZoomed = false
    private var displayedImage: UIImage?
    private var imageDisplaySize = CGSize.zero
    private var lastViewportSize = CGSize.zero
    private var lastViewportImagePoint: CGPoint?
    private var hasAppliedInitialScale = false
    private var programmaticZoom: ProgrammaticZoom?
    private let zoomPercentFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)

        delegate = self
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = false
        alwaysBounceVertical = false
        bouncesZoom = true
        delaysContentTouches = false

        zoomImageView.backgroundColor = .black
        zoomImageView.contentMode = .scaleAspectFit
        zoomImageView.isAccessibilityElement = true
        zoomImageView.accessibilityIdentifier = "shinagaki-zoom-image"
        addSubview(zoomImageView)

        let doubleTapRecognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(handleDoubleTap(_:))
        )
        doubleTapRecognizer.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTapRecognizer)

        zoomImageView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(
                name: String(localized: "Zoom in"),
                actionHandler: { [weak self] _ in
                    self?.zoomInForAccessibility() ?? false
                }
            ),
            UIAccessibilityCustomAction(
                name: String(localized: "Zoom out"),
                actionHandler: { [weak self] _ in
                    self?.zoomOutForAccessibility() ?? false
                }
            ),
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        image: UIImage,
        accessibilityLabel: String
    ) {
        zoomImageView.accessibilityLabel = accessibilityLabel
        guard displayedImage !== image else { return }

        displayedImage = image
        zoomImageView.image = image
        imageDisplaySize = Self.displaySize(for: image)
        zoomImageView.frame = CGRect(origin: .zero, size: imageDisplaySize)
        contentSize = imageDisplaySize
        lastViewportSize = .zero
        lastViewportImagePoint = nil
        hasAppliedInitialScale = false
        setNeedsLayout()
    }

    override func layoutSubviews() {
        // UIScrollView can clamp its offset before layout receives new bounds.
        // Retain the last stable focus instead of deriving it after that clamp.
        let resizeFocus: CGPoint? = hasAppliedInitialScale
            && bounds.size != lastViewportSize
            && zoomScale > minimumZoomScale + 0.01
            ? lastViewportImagePoint : nil
        super.layoutSubviews()

        let viewportSize = bounds.size
        guard viewportSize.width > 0,
              viewportSize.height > 0,
              imageDisplaySize.width > 0,
              imageDisplaySize.height > 0
        else { return }

        if viewportSize != lastViewportSize {
            let previousMinimum = minimumZoomScale
            let wasAtMinimum = !hasAppliedInitialScale
                || abs(zoomScale - previousMinimum) < 0.01
            let fittedScale = ShinagakiArtworkLayout.minimumZoomScale(
                imageSize: imageDisplaySize,
                viewportSize: viewportSize
            )

            minimumZoomScale = fittedScale
            maximumZoomScale = fittedScale
                * ShinagakiArtworkLayout.maximumZoomMultiplier
            lastViewportSize = viewportSize
            hasAppliedInitialScale = true

            if wasAtMinimum {
                setZoomScale(fittedScale, animated: false)
            } else {
                zoomScale = min(max(zoomScale, fittedScale), maximumZoomScale)
            }
        }

        centerImageIfNeeded()
        if let resizeFocus {
            programmaticZoom = nil
            centerImagePointInViewport(resizeFocus)
        }
        lastViewportImagePoint = imagePointAtViewportCenter()
        updateAccessibilityZoomValue()
        updatePanGestureAvailability()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        zoomImageView
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard hasAppliedInitialScale, bounds.size == lastViewportSize else { return }
        lastViewportImagePoint = imagePointAtViewportCenter()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImageIfNeeded()
        if let programmaticZoom {
            centerImagePointInViewport(programmaticZoom.imagePoint)
            if abs(zoomScale - programmaticZoom.targetScale) < 0.001 {
                self.programmaticZoom = nil
            }
        }
        updateAccessibilityZoomValue()
        updatePanGestureAvailability()
    }

    func scrollViewWillBeginZooming(
        _ scrollView: UIScrollView,
        with view: UIView?
    ) {
        // This delegate callback also fires for animated setZoomScale calls.
        // Only a real pinch should take ownership from a double-tap animation.
        if pinchGestureRecognizer?.state == .began {
            programmaticZoom = nil
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // Do not keep pulling toward an old double-tap anchor once the user drags.
        programmaticZoom = nil
    }

    func toggleZoom(
        at imagePoint: CGPoint,
        animated: Bool
    ) {
        layoutIfNeeded()
        let targetScale = ShinagakiArtworkLayout.doubleTapTargetScale(
            currentScale: zoomScale,
            minimumScale: minimumZoomScale,
            maximumScale: maximumZoomScale
        )

        if targetScale <= minimumZoomScale + 0.01 {
            zoom(
                toScale: minimumZoomScale,
                centeredAt: CGPoint(
                    x: zoomImageView.bounds.midX,
                    y: zoomImageView.bounds.midY
                ),
                animated: animated
            )
            return
        }

        let clampedPoint = CGPoint(
            x: min(max(imagePoint.x, zoomImageView.bounds.minX), zoomImageView.bounds.maxX),
            y: min(max(imagePoint.y, zoomImageView.bounds.minY), zoomImageView.bounds.maxY)
        )
        zoom(
            toScale: targetScale,
            centeredAt: clampedPoint,
            animated: animated
        )
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        toggleZoom(
            at: recognizer.location(in: zoomImageView),
            animated: true
        )
    }

    private func zoomInForAccessibility() -> Bool {
        layoutIfNeeded()
        guard maximumZoomScale > minimumZoomScale + 0.01 else { return false }
        let targetScale = min(
            max(
                zoomScale * 2,
                minimumZoomScale * ShinagakiArtworkLayout.doubleTapZoomMultiplier
            ),
            maximumZoomScale
        )
        guard targetScale > zoomScale + 0.01 else { return false }
        zoom(
            toScale: targetScale,
            centeredAt: imagePointAtViewportCenter(),
            animated: true
        )
        return true
    }

    private func zoomOutForAccessibility() -> Bool {
        layoutIfNeeded()
        guard zoomScale > minimumZoomScale + 0.01 else { return false }
        zoom(
            toScale: minimumZoomScale,
            centeredAt: CGPoint(
                x: zoomImageView.bounds.midX,
                y: zoomImageView.bounds.midY
            ),
            animated: true
        )
        return true
    }

    private func zoom(
        toScale targetScale: CGFloat,
        centeredAt imagePoint: CGPoint,
        animated: Bool
    ) {
        programmaticZoom = ProgrammaticZoom(
            imagePoint: imagePoint,
            targetScale: targetScale
        )
        setZoomScale(targetScale, animated: animated)
        if !animated {
            centerImageIfNeeded()
            centerImagePointInViewport(imagePoint)
            programmaticZoom = nil
            updateAccessibilityZoomValue()
        }
    }

    private func centerImagePointInViewport(_ imagePoint: CGPoint) {
        let imageBounds = zoomImageView.bounds
        let imageFrame = zoomImageView.frame
        guard imageBounds.width > 0,
              imageBounds.height > 0,
              imageFrame.width > 0,
              imageFrame.height > 0
        else { return }

        let contentPoint = CGPoint(
            x: imageFrame.minX
                + (imagePoint.x - imageBounds.minX)
                    / imageBounds.width * imageFrame.width,
            y: imageFrame.minY
                + (imagePoint.y - imageBounds.minY)
                    / imageBounds.height * imageFrame.height
        )
        let minimumOffset = CGPoint(
            x: -adjustedContentInset.left,
            y: -adjustedContentInset.top
        )
        let maximumOffset = CGPoint(
            x: max(
                minimumOffset.x,
                contentSize.width - bounds.width + adjustedContentInset.right
            ),
            y: max(
                minimumOffset.y,
                contentSize.height - bounds.height + adjustedContentInset.bottom
            )
        )
        contentOffset = CGPoint(
            x: min(
                max(contentPoint.x - bounds.width / 2, minimumOffset.x),
                maximumOffset.x
            ),
            y: min(
                max(contentPoint.y - bounds.height / 2, minimumOffset.y),
                maximumOffset.y
            )
        )
    }

    private func imagePointAtViewportCenter() -> CGPoint {
        let imageBounds = zoomImageView.bounds
        let imageFrame = zoomImageView.frame
        guard imageFrame.width > 0, imageFrame.height > 0 else {
            return CGPoint(x: imageBounds.midX, y: imageBounds.midY)
        }
        return CGPoint(
            x: imageBounds.minX
                + (bounds.midX - imageFrame.minX)
                    / imageFrame.width * imageBounds.width,
            y: imageBounds.minY
                + (bounds.midY - imageFrame.minY)
                    / imageFrame.height * imageBounds.height
        )
    }

    private func centerImageIfNeeded() {
        var frame = zoomImageView.frame
        frame.origin.x = frame.width < bounds.width
            ? (bounds.width - frame.width) / 2
            : 0
        frame.origin.y = frame.height < bounds.height
            ? (bounds.height - frame.height) / 2
            : 0
        zoomImageView.frame = frame
    }

    private func updateAccessibilityZoomValue() {
        guard minimumZoomScale > 0 else { return }
        zoomImageView.accessibilityValue = zoomPercentFormatter.string(
            from: NSNumber(value: zoomScale / minimumZoomScale)
        )
    }

    private func updatePanGestureAvailability() {
        let zoomed = zoomScale > minimumZoomScale + 0.01
        panGestureRecognizer.isEnabled = zoomed
        guard zoomed != isZoomed else { return }
        isZoomed = zoomed
        // Defer so SwiftUI state never changes inside a layout pass.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isZoomed == zoomed else { return }
            self.onZoomStateChange?(zoomed)
        }
    }

    private static func displaySize(for image: UIImage) -> CGSize {
        // UIImage.size is already the logical, orientation-aware display size.
        image.size
    }
}
