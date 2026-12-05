import CoreGraphics
import UIKit

/// The arithmetic of the Move and Scale crop. The photo sits in a scroll
/// view at its pixel size; zoom scale 1 shows one photo pixel per point.
///
/// - The circle's diameter is the shorter side of the view less 20 pt on
///   each side, at most 520 pt.
/// - At the smallest zoom the photo's shorter side equals the diameter, so
///   the circle is always covered.
/// - The largest zoom is 8 times the smallest, or one photo pixel per
///   point when that is larger.
/// - The content inset lets any part of the photo move under the circle,
///   and no further.
struct AvatarCropGeometry: Equatable {
    static let edgeMargin: CGFloat = 20
    static let maximumDiameter: CGFloat = 520
    static let maximumZoomMultiple: CGFloat = 8

    var imageSize: CGSize
    var viewportSize: CGSize

    var diameter: CGFloat {
        let available = min(viewportSize.width, viewportSize.height) - 2 * Self.edgeMargin
        return max(0, min(available, Self.maximumDiameter))
    }

    /// The circle, in the view's coordinates.
    var circleFrame: CGRect {
        CGRect(
            x: (viewportSize.width - diameter) / 2,
            y: (viewportSize.height - diameter) / 2,
            width: diameter,
            height: diameter
        )
    }

    var minimumZoomScale: CGFloat {
        let shorterSide = min(imageSize.width, imageSize.height)
        guard shorterSide > 0 else { return 1 }
        return diameter / shorterSide
    }

    var maximumZoomScale: CGFloat {
        max(minimumZoomScale * Self.maximumZoomMultiple, 1)
    }

    var contentInset: UIEdgeInsets {
        let circle = circleFrame
        return UIEdgeInsets(
            top: circle.minY,
            left: circle.minX,
            bottom: viewportSize.height - circle.maxY,
            right: viewportSize.width - circle.maxX
        )
    }

    func clampedZoomScale(_ zoomScale: CGFloat) -> CGFloat {
        min(max(zoomScale, minimumZoomScale), maximumZoomScale)
    }

    /// The offset that centres the photo under the circle.
    func centeredContentOffset(zoomScale: CGFloat) -> CGPoint {
        CGPoint(
            x: (imageSize.width * zoomScale - viewportSize.width) / 2,
            y: (imageSize.height * zoomScale - viewportSize.height) / 2
        )
    }

    /// The nearest offset at which the photo covers the circle.
    func clampedContentOffset(_ offset: CGPoint, zoomScale: CGFloat) -> CGPoint {
        let circle = circleFrame
        let contentWidth = imageSize.width * zoomScale
        let contentHeight = imageSize.height * zoomScale
        return CGPoint(
            x: min(max(offset.x, -circle.minX), contentWidth - circle.maxX),
            y: min(max(offset.y, -circle.minY), contentHeight - circle.maxY)
        )
    }

    /// The part of the photo under the circle, in photo pixels.
    func cropRect(contentOffset: CGPoint, zoomScale: CGFloat) -> CGRect {
        guard zoomScale > 0 else { return .zero }
        let circle = circleFrame
        let side = min(diameter / zoomScale, imageSize.width, imageSize.height)
        let x = (contentOffset.x + circle.minX) / zoomScale
        let y = (contentOffset.y + circle.minY) / zoomScale
        return CGRect(
            x: min(max(x, 0), imageSize.width - side),
            y: min(max(y, 0), imageSize.height - side),
            width: side,
            height: side
        )
    }

    /// The zoom and offset that put `cropRect` under the circle, for
    /// keeping the same part of the photo when the view changes size.
    func placement(showing cropRect: CGRect) -> (zoomScale: CGFloat, contentOffset: CGPoint) {
        guard cropRect.width > 0 else {
            return (minimumZoomScale, centeredContentOffset(zoomScale: minimumZoomScale))
        }
        let zoom = clampedZoomScale(diameter / cropRect.width)
        let circle = circleFrame
        let offset = CGPoint(
            x: cropRect.minX * zoom - circle.minX,
            y: cropRect.minY * zoom - circle.minY
        )
        return (zoom, clampedContentOffset(offset, zoomScale: zoom))
    }

    /// The offset after zooming to `newZoom` around the circle's centre,
    /// for the VoiceOver adjustable action.
    func contentOffset(
        zoomingFrom oldZoom: CGFloat,
        offset: CGPoint,
        to newZoom: CGFloat
    ) -> CGPoint {
        guard oldZoom > 0 else { return offset }
        let circle = circleFrame
        let centre = CGPoint(
            x: (offset.x + circle.midX) / oldZoom,
            y: (offset.y + circle.midY) / oldZoom
        )
        let moved = CGPoint(x: centre.x * newZoom - circle.midX, y: centre.y * newZoom - circle.midY)
        return clampedContentOffset(moved, zoomScale: newZoom)
    }
}
