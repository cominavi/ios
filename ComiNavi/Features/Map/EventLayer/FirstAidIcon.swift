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
        FacilityIcons.plate(
            glyph: UIImage(named: BigSightMapIcon.firstAidRoom.rawValue), color: accent, size: size.width)
    }

    @MainActor
    static func install(in style: MLNStyle) {
        guard style.image(forName: VectorVenueStyle.firstAidIconName) == nil else { return }
        style.setImage(make(), forName: VectorVenueStyle.firstAidIconName)
    }
}
