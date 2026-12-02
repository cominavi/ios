import SwiftUI
import XCTest
@testable import ComiNavi

@MainActor
final class FittedArtworkImageTests: XCTestCase {
    func testWideArtworkIsFittedOverDimmedEdgeToEdgeBackground() throws {
        // A memory-backed CGImage drawn into a CPU bitmap context keeps this
        // test synchronous. `ImageRenderer.uiImage` with a
        // `UIGraphicsImageRenderer` source goes through SwiftUI's
        // asynchronous image providers, which under heavy load timed out
        // after about 10 s and rendered without the artwork.
        let source = try solidImage(width: 200, height: 100, red: 255, green: 0, blue: 0)
        let renderer = ImageRenderer(
            content: FittedArtworkImage(image: Image(decorative: source, scale: 1))
                .frame(width: 100, height: 100)
        )
        renderer.proposedSize = ProposedViewSize(width: 100, height: 100)

        let canvas = try XCTUnwrap(Bitmap(width: 100, height: 100))
        renderer.render { _, draw in draw(canvas.context) }

        let foreground = canvas.rgba(x: 50, y: 50)
        let background = canvas.rgba(x: 50, y: 10)

        XCTAssertGreaterThan(foreground.red, 0.8)
        XCTAssertLessThan(foreground.green, 0.2)
        XCTAssertLessThan(foreground.blue, 0.2)

        XCTAssertEqual(background.red, background.green, accuracy: 0.08)
        XCTAssertEqual(background.green, background.blue, accuracy: 0.08)
        XCTAssertLessThan(background.red, 0.45)
        XCTAssertGreaterThan(background.alpha, 0.95)
    }

    private func solidImage(
        width: Int,
        height: Int,
        red: UInt8,
        green: UInt8,
        blue: UInt8
    ) throws -> CGImage {
        let bitmap = try XCTUnwrap(Bitmap(width: width, height: height))
        bitmap.context.setFillColor(
            red: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: 1
        )
        bitmap.context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(bitmap.context.makeImage())
    }
}

/// An 8-bit RGBA bitmap in ordinary memory, read back without a GPU.
private struct Bitmap {
    let context: CGContext
    let width: Int

    init?(width: Int, height: Int) {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        self.context = context
        self.width = width
    }

    func rgba(x: Int, y: Int) -> RGBA {
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = (y * width + x) * 4
        return RGBA(
            red: CGFloat(bytes[offset]) / 255,
            green: CGFloat(bytes[offset + 1]) / 255,
            blue: CGFloat(bytes[offset + 2]) / 255,
            alpha: CGFloat(bytes[offset + 3]) / 255
        )
    }
}

private struct RGBA {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat
}
