import MapLibre
import UIKit

/// The first-aid room icon of the event layer (`venue-event-first-aid`): the
/// facility marker of the raster map, the green first-aid glyph on a white
/// plate, drawn once for MapLibre.
enum FirstAidIcon {
    static let size = CGSize(width: 26, height: 26)
    /// The accent of `BigSightMapIcon.firstAidRoom` on the raster map.
    static let accent = UIColor(red: 0, green: 0.60, blue: 0.24, alpha: 1)

    static func make() -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let plate = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5)
            UIColor.white.setFill()
            plate.fill()
            UIColor(white: 0, alpha: 0.18).setStroke()
            plate.lineWidth = 1
            plate.stroke()
            let glyph = UIImage(named: BigSightMapIcon.firstAidRoom.rawValue)?
                .withTintColor(accent, renderingMode: .alwaysOriginal)
            glyph?.draw(in: CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 8))
        }
    }

    @MainActor
    static func install(in style: MLNStyle) {
        guard style.image(forName: VectorVenueStyle.firstAidIconName) == nil else { return }
        style.setImage(make(), forName: VectorVenueStyle.firstAidIconName)
    }
}
