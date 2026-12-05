import SwiftUI
import UIKit

/// Move and Scale: the full-screen crop after a photo is chosen. The photo
/// sits in a zooming scroll view, so it zooms about the pinch, bounces and
/// decelerates like Photos; the circle shows what other people will see.
struct AvatarCropScreen: View {
    let image: UIImage
    let onCancel: () -> Void
    let onChoose: (Data) -> Void
    @State private var cropRect: CGRect = .zero
    @State private var isChoosing = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let geometry = AvatarCropGeometry(imageSize: image.pixelSize, viewportSize: proxy.size)
                ZStack {
                    Color.black
                    AvatarCropScrollView(image: image, cropRect: $cropRect)
                    AvatarCropMask(circle: geometry.circleFrame)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea()
            .safeAreaInset(edge: .bottom) {
                Text("Move and Scale", tableName: "Profile")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.bottom, Spacing.medium)
                    .accessibilityHidden(true)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        onCancel()
                    } label: {
                        Text("Cancel", tableName: "Profile")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        choose()
                    } label: {
                        Text("Choose", tableName: "Profile")
                    }
                    .disabled(cropRect.isEmpty || isChoosing)
                    .accessibilityHint(Text("Uses the photo as shown.", tableName: "Profile"))
                    .accessibilityIdentifier("profile-crop-choose")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        // Dark only inside the cover. `preferredColorScheme` would darken the
        // Account page behind it until the cover finished dismissing.
        .environment(\.colorScheme, .dark)
    }

    private func choose() {
        isChoosing = true
        guard let data = AvatarImageProcessor.croppedJPEGData(from: image, cropRect: cropRect)
        else {
            isChoosing = false
            return
        }
        onChoose(data)
    }
}

/// Everything outside the circle dimmed to 55% black, and a hairline on it.
private struct AvatarCropMask: View {
    let circle: CGRect

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.55))
                .reverseMask {
                    Circle()
                        .frame(width: circle.width, height: circle.height)
                        .position(x: circle.midX, y: circle.midY)
                }
            Circle()
                .strokeBorder(.white.opacity(0.4), lineWidth: 1)
                .frame(width: circle.width, height: circle.height)
                .position(x: circle.midX, y: circle.midY)
        }
    }
}

private extension View {
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle()
                .overlay(alignment: .topLeading) {
                    mask().blendMode(.destinationOut)
                }
                .compositingGroup()
        }
    }
}

private extension UIImage {
    /// The size in pixels. Downsampled photos have a scale of 1.
    var pixelSize: CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }
}

/// The zooming scroll view. Its geometry comes from `AvatarCropGeometry`;
/// it reports the part of the photo under the circle as it moves.
private struct AvatarCropScrollView: UIViewRepresentable {
    let image: UIImage
    @Binding var cropRect: CGRect

    func makeUIView(context: Context) -> AvatarCropUIScrollView {
        let view = AvatarCropUIScrollView(image: image)
        view.onCropChange = { rect in
            if cropRect != rect { cropRect = rect }
        }
        return view
    }

    func updateUIView(_ uiView: AvatarCropUIScrollView, context: Context) {
        uiView.onCropChange = { rect in
            if cropRect != rect { cropRect = rect }
        }
    }
}

final class AvatarCropUIScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView
    private let pixelSize: CGSize
    private var laidOutSize: CGSize = .zero
    private var shownCropRect: CGRect?
    var onCropChange: ((CGRect) -> Void)?

    init(image: UIImage) {
        imageView = UIImageView(image: image)
        pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        super.init(frame: .zero)
        imageView.frame = CGRect(origin: .zero, size: pixelSize)
        addSubview(imageView)
        contentSize = pixelSize
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = true
        alwaysBounceHorizontal = true
        bouncesZoom = true
        decelerationRate = .normal
        backgroundColor = .clear

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Photo position", table: "Profile")
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var geometry: AvatarCropGeometry {
        AvatarCropGeometry(imageSize: pixelSize, viewportSize: bounds.size)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize, bounds.width > 0, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        let geometry = geometry
        minimumZoomScale = geometry.minimumZoomScale
        maximumZoomScale = geometry.maximumZoomScale
        contentInset = geometry.contentInset
        if let shownCropRect {
            // A rotation or a window resize keeps the same part of the photo.
            let placement = geometry.placement(showing: shownCropRect)
            zoomScale = placement.zoomScale
            contentOffset = placement.contentOffset
        } else {
            zoomScale = geometry.minimumZoomScale
            contentOffset = geometry.centeredContentOffset(zoomScale: zoomScale)
        }
        reportCrop()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { reportCrop() }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { reportCrop() }

    private func reportCrop() {
        guard laidOutSize != .zero else { return }
        let rect = geometry.cropRect(contentOffset: contentOffset, zoomScale: zoomScale)
        shownCropRect = rect
        onCropChange?(rect)
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.01 {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let target = min(minimumZoomScale * 2.5, maximumZoomScale)
        let point = recognizer.location(in: imageView)
        let size = CGSize(width: bounds.width / target, height: bounds.height / target)
        zoom(
            to: CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            ),
            animated: true
        )
    }

    override func accessibilityIncrement() {
        zoomForAccessibility(by: 1.5)
    }

    override func accessibilityDecrement() {
        zoomForAccessibility(by: 1 / 1.5)
    }

    private func zoomForAccessibility(by factor: CGFloat) {
        let geometry = geometry
        let newZoom = geometry.clampedZoomScale(zoomScale * factor)
        let offset = geometry.contentOffset(zoomingFrom: zoomScale, offset: contentOffset, to: newZoom)
        zoomScale = newZoom
        contentOffset = offset
        reportCrop()
    }
}
