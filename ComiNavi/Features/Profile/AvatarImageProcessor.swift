import ImageIO
import UIKit

/// Every image operation on profile photos, in one place: reading a picked
/// photo, producing the uploaded JPEG from the crop, and drawing the small
/// circular icon that a tab bar needs.
enum AvatarImageProcessor {
    /// The longest side of a photo opened in the crop. A larger photo is
    /// decoded at this size, so a 48 MP picture never sits in memory whole.
    static let maximumEditingPixelSize: CGFloat = 4_096
    /// The side of the uploaded square.
    static let outputPixelSize: CGFloat = 1_024
    static let outputCompressionQuality: CGFloat = 0.85

    /// Decodes `data` with its orientation applied, its longest side at most
    /// `maximumPixelSize`. Returns nil for data that is not an image.
    static func downsampledImage(
        from data: Data,
        maximumPixelSize: CGFloat = maximumEditingPixelSize
    ) -> UIImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              )
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image, scale: 1, orientation: .up)
    }

    /// The uploaded photo: `cropRect` of `image` (in its pixels) drawn into
    /// a square JPEG on white, so a transparent picture never turns black.
    static func croppedJPEGData(
        from image: UIImage,
        cropRect: CGRect,
        outputPixelSize: CGFloat = outputPixelSize,
        compressionQuality: CGFloat = outputCompressionQuality
    ) -> Data? {
        guard cropRect.width > 0, cropRect.height > 0, outputPixelSize > 0 else { return nil }
        let scale = outputPixelSize / cropRect.width
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        let bounds = CGRect(x: 0, y: 0, width: outputPixelSize, height: outputPixelSize)
        let rendered = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            image.draw(in: CGRect(
                x: -cropRect.minX * scale,
                y: -cropRect.minY * scale,
                width: image.size.width * image.scale * scale,
                height: image.size.height * image.scale * scale
            ))
        }
        return rendered.jpegData(compressionQuality: compressionQuality)
    }

    /// Tab bars use the underlying image dimensions and can discard SwiftUI
    /// sizing and clipping modifiers. Produce a correctly sized circular image
    /// so an avatar remains bounded even when used as a tab label icon.
    static func circularImage(
        from data: Data,
        pointSize: CGFloat,
        displayScale: CGFloat
    ) -> UIImage? {
        guard pointSize > 0, displayScale > 0,
              let sourceImage = downsampledImage(
                  from: data,
                  maximumPixelSize: ceil(pointSize * displayScale)
              )
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: pointSize, height: pointSize)
        let sourceSize = sourceImage.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let fillScale = max(bounds.width / sourceSize.width, bounds.height / sourceSize.height)
        let drawSize = CGSize(
            width: sourceSize.width * fillScale,
            height: sourceSize.height * fillScale
        )
        let drawRect = CGRect(
            x: bounds.midX - drawSize.width / 2,
            y: bounds.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )

        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = displayScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            UIBezierPath(ovalIn: bounds).addClip()
            sourceImage.draw(in: drawRect)
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}
