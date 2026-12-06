import MapLibre
import UIKit

/// The diagonal hatch that fills a closed area (`venue-event-closed-fill`):
/// grey lines on a clear ground, which read on the light and the dark map.
/// MapLibre repeats the tile across the polygon.
enum ClosedAreaHatch {
    static let size = CGSize(width: 10, height: 10)

    static func make() -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor(white: 0.5, alpha: 0.45).cgColor)
            cg.setLineWidth(1.2)
            cg.setLineCap(.square)
            // One diagonal and its two wrapped halves, so the tiles join.
            for offset in [-size.width, 0, size.width] {
                cg.move(to: CGPoint(x: offset, y: size.height))
                cg.addLine(to: CGPoint(x: offset + size.width, y: 0))
            }
            cg.strokePath()
        }
    }

    @MainActor
    static func install(in style: MLNStyle) {
        guard style.image(forName: VectorVenueStyle.closedHatchImageName) == nil else { return }
        style.setImage(make(), forName: VectorVenueStyle.closedHatchImageName)
    }
}
