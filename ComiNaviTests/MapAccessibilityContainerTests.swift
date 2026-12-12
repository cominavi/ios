import UIKit
import XCTest
@testable import ComiNavi

/// The map's VoiceOver buttons are built when read, once per change
/// (cominavi/cominavi#100).
@MainActor
final class MapAccessibilityContainerTests: XCTestCase {
    func testBuildsOnlyWhenReadAfterAChange() {
        let container = MapAccessibilityContainerView(frame: .zero)
        var builds = 0
        container.rebuild = { [unowned container] in
            builds += 1
            container.markFresh()
            container.storedElements = [UIAccessibilityElement(accessibilityContainer: container)]
        }

        // Camera frames only mark the buttons stale.
        for _ in 0..<120 { container.markStale() }
        XCTAssertEqual(builds, 0)

        XCTAssertEqual(container.accessibilityElements?.count, 1)
        XCTAssertEqual(builds, 1)
        _ = container.accessibilityElements
        XCTAssertEqual(builds, 1, "A second read without a change builds nothing")

        container.markStale()
        _ = container.accessibilityElements
        XCTAssertEqual(builds, 2)
    }

    func testTheCanvasMakesItsValueWhenRead() {
        let canvas = MapCanvasView(frame: .zero)
        var reads = 0
        canvas.accessibilityValueProvider = {
            reads += 1
            return "Zoom 2.0 times"
        }
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(canvas.accessibilityValue, "Zoom 2.0 times")
        XCTAssertEqual(reads, 1)
    }
}
