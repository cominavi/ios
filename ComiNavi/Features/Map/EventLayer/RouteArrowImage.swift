import MapLibre
import UIKit

/// The arrowhead that the route arrows draw along each route, pointing in
/// the direction of travel (`VectorVenueStyle.withArrowheads`). A template
/// image, so MapLibre draws it as a signed-distance field and colours it
/// with the route's `icon-color` and halo.
enum RouteArrowImage {
    /// Points along the line at icon size 1: wider than the 2.5 to 6 point
    /// route line, so the head reads beyond it.
    static let size = CGSize(width: 18, height: 18)

    static func make() -> UIImage {
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            // Pointing right: MapLibre turns a line symbol's icon to the
            // line's direction.
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 3, y: 2))
            path.addLine(to: CGPoint(x: 16, y: 9))
            path.addLine(to: CGPoint(x: 3, y: 16))
            path.addLine(to: CGPoint(x: 7, y: 9))
            path.close()
            UIColor.black.setFill()
            path.fill()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    @MainActor
    static func install(in style: MLNStyle) {
        guard style.image(forName: VectorVenueStyle.routeArrowImageName) == nil else { return }
        style.setImage(make(), forName: VectorVenueStyle.routeArrowImageName)
    }
}
