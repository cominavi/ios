import SwiftUI
import UIKit
import XCTest

@testable import ComiNavi

/// A gallery card that SwiftUI builds again (a day switch, a filter change,
/// scrolling back) must draw the cover it already decoded in its first
/// frame. Before, every new card drew the grey loading fill for a few frames
/// and then the same cover, so the whole grid flashed.
final class ExploreCircleArtworkTests: XCTestCase {
    @MainActor
    func testCardBuiltAgainDrawsItsDecodedCoverInTheFirstFrame() throws {
        let circle = ExploreCircle(
            circle: CirclemsDataSchema.ComiketCircleWC(
                comiketNo: 104, id: 1, pageNo: 1, cutIndex: 1, day: 1,
                blockId: 1, spaceNo: 1, spaceNoSub: 0, genreId: 1,
                circleName: "Alpha", circleKana: nil, penName: "A",
                bookName: nil, url: nil, mailAddr: nil, description: nil,
                memo: nil, updateId: 101, updateData: nil, circlems: nil,
                rss: nil, updateFlag: nil
            ),
            genreName: nil,
            blockName: "A",
            tags: []
        )
        let model = ExploreModel(circles: [circle], selectedDay: 1)
        let pixelSize = ExploreArtworkPixelSize(width: 40, height: 56)
        let red = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 56)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 56))
        }
        model.storeDecodedCover(
            ExploreDecodedCover(image: red, source: .circle),
            forKey: ExploreCircleArtwork.artworkKey(circle: circle, targetPixelSize: pixelSize)
        )

        let renderer = ImageRenderer(
            content: ExploreCircleArtwork(circle: circle, model: model, targetPixelSize: pixelSize)
                .frame(width: 40, height: 56)
        )
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)

        let center = try XCTUnwrap(pixel(of: image, x: 20, y: 28))
        XCTAssertGreaterThan(center.red, 0.8, "The first frame drew the loading fill")
        XCTAssertLessThan(center.green, 0.2)
        XCTAssertLessThan(center.blue, 0.2)
    }

    private func pixel(of image: UIImage, x: Int, y: Int) -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        guard let cgImage = image.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(
            cgImage,
            in: CGRect(x: -x, y: y - cgImage.height + 1, width: cgImage.width, height: cgImage.height)
        )
        return (CGFloat(bytes[0]) / 255, CGFloat(bytes[1]) / 255, CGFloat(bytes[2]) / 255)
    }
}
