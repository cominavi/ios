import UIKit
import XCTest
@testable import ComiNavi

final class ProfilePresentationTests: XCTestCase {
    func testCroppedPhotoIsA1024SquareJPEGOnWhite() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        // A transparent picture with one opaque square in its right half.
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 1_600, height: 800),
            format: format
        ).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 1_000, y: 200, width: 400, height: 400))
        }

        let data = try XCTUnwrap(AvatarImageProcessor.croppedJPEGData(
            from: source,
            cropRect: CGRect(x: 0, y: 0, width: 800, height: 800)
        ))
        let result = try XCTUnwrap(UIImage(data: data)?.cgImage)

        XCTAssertEqual(result.width, 1_024)
        XCTAssertEqual(result.height, 1_024)
        let corner = try XCTUnwrap(pixel(of: result, x: 4, y: 4))
        XCTAssertGreaterThan(corner.red, 245, "Transparent areas must be white, not black")
        XCTAssertGreaterThan(corner.blue, 245)
    }

    func testDownsampledPhotoKeepsItsLongestSideWithinTheLimit() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 300)).image {
            UIColor.systemPink.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 600, height: 300))
        }
        let data = try XCTUnwrap(source.pngData())

        let image = try XCTUnwrap(
            AvatarImageProcessor.downsampledImage(from: data, maximumPixelSize: 256)
        )

        XCTAssertEqual(max(image.size.width, image.size.height), 256, accuracy: 0.5)
        XCTAssertNil(AvatarImageProcessor.downsampledImage(from: Data("text".utf8)))
    }

    func testAvatarProcessorProducesNativeSizedCircularTabIcon() throws {
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 1_600, height: 800)
        ).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 800, y: 0, width: 800, height: 800))
        }
        let data = try XCTUnwrap(source.pngData())

        let result = try XCTUnwrap(
            AvatarImageProcessor.circularImage(
                from: data,
                pointSize: 24,
                displayScale: 3
            )
        )

        XCTAssertEqual(result.size.width, 24, accuracy: 0.01)
        XCTAssertEqual(result.size.height, 24, accuracy: 0.01)
        XCTAssertEqual(result.scale, 3, accuracy: 0.01)
        XCTAssertEqual(result.cgImage?.width, 72)
        XCTAssertEqual(result.cgImage?.height, 72)
        XCTAssertEqual(result.renderingMode, .alwaysOriginal)
        let alphaInfo = try XCTUnwrap(result.cgImage?.alphaInfo)
        XCTAssertFalse([.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo))
    }

    private func pixel(of image: CGImage, x: Int, y: Int) -> (red: UInt8, blue: UInt8)? {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(
            image,
            in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height)
        )
        return (bytes[0], bytes[2])
    }
}
