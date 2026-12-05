@testable import ComiNavi
import UIKit
import XCTest

final class AvatarCropGeometryTests: XCTestCase {
    private let phone = CGSize(width: 402, height: 874)

    func testCircleIsTheShorterSideLessTheMarginsAndAtMost520() {
        XCTAssertEqual(AvatarCropGeometry(imageSize: CGSize(width: 10, height: 10), viewportSize: phone).diameter, 362)
        let iPad = AvatarCropGeometry(
            imageSize: CGSize(width: 10, height: 10),
            viewportSize: CGSize(width: 1_032, height: 1_376)
        )
        XCTAssertEqual(iPad.diameter, 520)
        XCTAssertEqual(iPad.circleFrame.midX, 516)
        XCTAssertEqual(iPad.circleFrame.midY, 688)
    }

    func testSmallestZoomFitsTheShorterSideOfThePhotoToTheCircle() {
        let landscape = AvatarCropGeometry(imageSize: CGSize(width: 4_000, height: 3_000), viewportSize: phone)
        XCTAssertEqual(landscape.minimumZoomScale, 362.0 / 3_000, accuracy: 0.000_001)
        let portrait = AvatarCropGeometry(imageSize: CGSize(width: 1_000, height: 2_000), viewportSize: phone)
        XCTAssertEqual(portrait.minimumZoomScale, 0.362, accuracy: 0.000_001)
    }

    func testLargestZoomIsEightTimesTheSmallestOrOnePixelPerPoint() {
        let large = AvatarCropGeometry(imageSize: CGSize(width: 4_000, height: 4_000), viewportSize: phone)
        XCTAssertEqual(large.maximumZoomScale, 1)
        let small = AvatarCropGeometry(imageSize: CGSize(width: 200, height: 300), viewportSize: phone)
        XCTAssertEqual(small.maximumZoomScale, 362.0 / 200 * 8, accuracy: 0.000_001)
    }

    func testCentredPhotoAtTheSmallestZoomCropsTheCentreSquare() {
        let geometry = AvatarCropGeometry(imageSize: CGSize(width: 3_000, height: 2_000), viewportSize: phone)
        let zoom = geometry.minimumZoomScale
        let crop = geometry.cropRect(
            contentOffset: geometry.centeredContentOffset(zoomScale: zoom),
            zoomScale: zoom
        )
        XCTAssertEqual(crop.minX, 500, accuracy: 0.001)
        XCTAssertEqual(crop.minY, 0, accuracy: 0.001)
        XCTAssertEqual(crop.width, 2_000, accuracy: 0.001)
    }

    func testInsetAllowsEveryEdgeOfThePhotoUnderTheCircleAndNoFurther() {
        let geometry = AvatarCropGeometry(imageSize: CGSize(width: 1_000, height: 1_000), viewportSize: phone)
        let zoom: CGFloat = 1
        let inset = geometry.contentInset
        XCTAssertEqual(inset.left, 20)
        XCTAssertEqual(inset.top, (874 - 362) / 2)

        let farLeft = geometry.clampedContentOffset(CGPoint(x: -500, y: -900), zoomScale: zoom)
        XCTAssertEqual(farLeft, CGPoint(x: -inset.left, y: -inset.top))
        XCTAssertEqual(geometry.cropRect(contentOffset: farLeft, zoomScale: zoom).origin, .zero)

        let farRight = geometry.clampedContentOffset(CGPoint(x: 5_000, y: 5_000), zoomScale: zoom)
        let crop = geometry.cropRect(contentOffset: farRight, zoomScale: zoom)
        XCTAssertEqual(crop.maxX, 1_000, accuracy: 0.001)
        XCTAssertEqual(crop.maxY, 1_000, accuracy: 0.001)
    }

    func testResizingKeepsTheSamePartOfThePhoto() {
        let image = CGSize(width: 3_000, height: 2_000)
        let before = AvatarCropGeometry(imageSize: image, viewportSize: phone)
        let chosen = CGRect(x: 1_200, y: 400, width: 900, height: 900)
        let placed = before.placement(showing: chosen)
        XCTAssertEqual(
            before.cropRect(contentOffset: placed.contentOffset, zoomScale: placed.zoomScale).minX,
            1_200,
            accuracy: 0.01
        )

        let rotated = AvatarCropGeometry(imageSize: image, viewportSize: CGSize(width: 874, height: 402))
        let replaced = rotated.placement(showing: chosen)
        let after = rotated.cropRect(contentOffset: replaced.contentOffset, zoomScale: replaced.zoomScale)
        XCTAssertEqual(after.minX, chosen.minX, accuracy: 0.01)
        XCTAssertEqual(after.minY, chosen.minY, accuracy: 0.01)
        XCTAssertEqual(after.width, chosen.width, accuracy: 0.01)
    }

    func testZoomingAroundTheCircleCentreKeepsTheCentre() {
        let geometry = AvatarCropGeometry(imageSize: CGSize(width: 2_000, height: 2_000), viewportSize: phone)
        let zoom = geometry.minimumZoomScale
        let offset = geometry.centeredContentOffset(zoomScale: zoom)
        let zoomed = geometry.contentOffset(zoomingFrom: zoom, offset: offset, to: zoom * 2)
        let crop = geometry.cropRect(contentOffset: zoomed, zoomScale: zoom * 2)
        XCTAssertEqual(crop.midX, 1_000, accuracy: 0.01)
        XCTAssertEqual(crop.width, 1_000, accuracy: 0.01)
    }
}
