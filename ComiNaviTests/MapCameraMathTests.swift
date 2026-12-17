import CoreGraphics
import XCTest
@testable import ComiNavi

final class MapCameraMathTests: XCTestCase {
    func testVisibleViewportCenterExcludesThePresentedBottomSheet() {
        XCTAssertEqual(
            MapCameraMath.visibleViewportCenter(
                viewportSize: CGSize(width: 390, height: 844),
                bottomInset: 430
            ),
            CGPoint(x: 195, y: 207)
        )
    }

    func testSpriteKitFocusPositionAccountsForRotationAndBottomInset() {
        let viewportSize = CGSize(width: 390, height: 844)
        let target = MapCameraMath.visibleViewportCenter(
            viewportSize: viewportSize,
            bottomInset: 430
        )
        let scenePoint = CGPoint(x: 1_240, y: -830)
        let scale: CGFloat = 0.38
        let rotation = CGFloat.pi / 5
        let cameraPosition = MapCameraMath.spriteKitCameraPosition(
            focusing: scenePoint,
            at: target,
            viewportSize: viewportSize,
            cameraScale: scale,
            cameraRotation: rotation
        )

        let sceneOffset = CGPoint(
            x: scenePoint.x - cameraPosition.x,
            y: scenePoint.y - cameraPosition.y
        )
        let cosine = cos(-rotation)
        let sine = sin(-rotation)
        let cameraLocalOffset = CGPoint(
            x: sceneOffset.x * cosine - sceneOffset.y * sine,
            y: sceneOffset.x * sine + sceneOffset.y * cosine
        )
        let projected = CGPoint(
            x: viewportSize.width / 2 + cameraLocalOffset.x / scale,
            y: viewportSize.height / 2 - cameraLocalOffset.y / scale
        )

        XCTAssertEqual(projected.x, target.x, accuracy: 0.000_001)
        XCTAssertEqual(projected.y, target.y, accuracy: 0.000_001)
    }

    func testSpriteKitViewTransformAccountsForCameraScaleAndRotation() {
        let viewportSize = CGSize(width: 390, height: 844)
        let cameraPosition = CGPoint(x: 1_240, y: -830)
        let cameraScale: CGFloat = 0.38
        let cameraRotation = CGFloat.pi / 5
        let scenePoint = CGPoint(x: 1_360, y: -710)
        let projected = scenePoint.applying(
            MapCameraMath.spriteKitViewTransform(
                viewportSize: viewportSize,
                cameraPosition: cameraPosition,
                cameraScale: cameraScale,
                cameraRotation: cameraRotation
            )
        )
        let recoveredCameraPosition = MapCameraMath.spriteKitCameraPosition(
            focusing: scenePoint,
            at: projected,
            viewportSize: viewportSize,
            cameraScale: cameraScale,
            cameraRotation: cameraRotation
        )

        XCTAssertEqual(recoveredCameraPosition.x, cameraPosition.x, accuracy: 0.000_001)
        XCTAssertEqual(recoveredCameraPosition.y, cameraPosition.y, accuracy: 0.000_001)
    }

    func testZoomOutFactorLeavesAnAlreadyVisibleLocationUnchanged() {
        XCTAssertEqual(
            MapCameraMath.zoomOutFactorToReveal(
                location: CGPoint(x: 120, y: 180),
                renderedBy: .identity,
                viewportSize: CGSize(width: 390, height: 844),
                bottomInset: 430,
                padding: 28
            ),
            1
        )
    }

    func testZoomOutFactorRevealsARotatedLocationAboveTheSheet() {
        let viewportSize = CGSize(width: 390, height: 844)
        let bottomInset: CGFloat = 430
        let padding: CGFloat = 28
        let anchor = MapCameraMath.visibleViewportCenter(
            viewportSize: viewportSize,
            bottomInset: bottomInset
        )
        // A quarter-turn sends this location below the visible viewport.
        let transform = CGAffineTransform(
            a: 0,
            b: 3,
            c: -3,
            d: 0,
            tx: anchor.x,
            ty: anchor.y
        )
        let location = CGPoint(x: 100, y: 0)
        let rendered = location.applying(transform)
        let factor = MapCameraMath.zoomOutFactorToReveal(
            location: location,
            renderedBy: transform,
            viewportSize: viewportSize,
            bottomInset: bottomInset,
            padding: padding
        )
        let revealed = CGPoint(
            x: anchor.x + (rendered.x - anchor.x) * factor,
            y: anchor.y + (rendered.y - anchor.y) * factor
        )

        XCTAssertLessThan(factor, 1)
        XCTAssertEqual(
            revealed.y,
            viewportSize.height - bottomInset - padding,
            accuracy: 0.000_001
        )
        XCTAssertEqual(revealed.x, anchor.x, accuracy: 0.000_001)
    }

    func testNorthIndicatorUsesTheRenderedMapDirection() {
        for rotation in [CGFloat.pi / 3, -CGFloat.pi / 4] {
            let mapNorth = CGPoint(x: 0, y: -1).applying(
                CGAffineTransform(rotationAngle: rotation)
            )
            let indicatorNorth = CGPoint(x: 0, y: -1).applying(
                CGAffineTransform(
                    rotationAngle: MapCameraMath.northIndicatorRotation(
                        mapRotation: rotation
                    )
                )
            )

            XCTAssertEqual(indicatorNorth.x, mapNorth.x, accuracy: 0.000_001)
            XCTAssertEqual(indicatorNorth.y, mapNorth.y, accuracy: 0.000_001)
        }
    }

    func testCompassAdvancesFromNorthToGridAndOtherwiseReturnsNorth() {
        let gridAlignedRotation = CGFloat(33.02 * .pi / 180)

        XCTAssertEqual(
            MapCameraMath.compassTargetRotation(
                currentRotation: 0,
                gridAlignedRotation: gridAlignedRotation
            ),
            gridAlignedRotation,
            accuracy: 0.000_001
        )
        for rotation in [gridAlignedRotation, -CGFloat.pi / 3, CGFloat.pi * 0.9] {
            XCTAssertEqual(
                MapCameraMath.compassTargetRotation(
                    currentRotation: rotation,
                    gridAlignedRotation: gridAlignedRotation
                ),
                0,
                accuracy: 0.000_001
            )
        }
    }

    func testCompassTreatsNearNorthAsNorth() {
        let gridAlignedRotation = CGFloat.pi / 6

        XCTAssertEqual(
            MapCameraMath.compassTargetRotation(
                currentRotation: MapCameraMath.compassAlignmentTolerance * 0.9,
                gridAlignedRotation: gridAlignedRotation
            ),
            gridAlignedRotation,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            MapCameraMath.compassTargetRotation(
                currentRotation: MapCameraMath.compassAlignmentTolerance * 1.1,
                gridAlignedRotation: gridAlignedRotation
            ),
            0,
            accuracy: 0.000_001
        )
    }

    func testNearestQuarterTurnEquivalentKeepsVenueGridNearNorth() {
        let westHallCameraRotation = CGFloat(-146.97977914964463 * .pi / 180)

        XCTAssertEqual(
            MapCameraMath.nearestQuarterTurnEquivalent(westHallCameraRotation) * 180 / .pi,
            33.02022085035537,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            MapCameraMath.nearestQuarterTurnEquivalent(westHallCameraRotation + .pi),
            MapCameraMath.nearestQuarterTurnEquivalent(westHallCameraRotation),
            accuracy: 0.000_001
        )
    }

    func testHeadingIndicatorStaysAlignedWithTheRotatedMap() {
        let mapRotations: [CGFloat] = [0, .pi / 3, -.pi / 4]
        let headings = [0.0, 72.0, 180.0, 315.0]

        for mapRotation in mapRotations {
            for headingDegrees in headings {
                let headingRotation = CGFloat(headingDegrees * .pi / 180)
                let expectedDirection = CGPoint(x: 0, y: -1)
                    .applying(CGAffineTransform(rotationAngle: headingRotation))
                    .applying(CGAffineTransform(rotationAngle: mapRotation))
                let indicatorDirection = CGPoint(x: 0, y: -1).applying(
                    CGAffineTransform(
                        rotationAngle: MapCameraMath.headingIndicatorRotation(
                            headingDegrees: headingDegrees,
                            mapRotation: mapRotation
                        )
                    )
                )

                XCTAssertEqual(
                    indicatorDirection.x,
                    expectedDirection.x,
                    accuracy: 0.000_001
                )
                XCTAssertEqual(
                    indicatorDirection.y,
                    expectedDirection.y,
                    accuracy: 0.000_001
                )
            }
        }
    }

    func testSlowReleaseDoesNotCoast() {
        XCTAssertNil(MapPanInertia.initialVelocity(release: CGVector(dx: 40, dy: -50)))
        let coast = MapPanInertia.coast(release: CGVector(dx: 40, dy: -50))
        XCTAssertEqual(coast.offset, .zero)
        XCTAssertEqual(coast.duration, 0)
    }

    func testInertiaContinuesFromTheReleaseVelocityAndDecaysExponentially() throws {
        let start = try XCTUnwrap(MapPanInertia.initialVelocity(release: CGVector(dx: 0, dy: 1_200)))
        XCTAssertEqual(start.dy, 1_200)

        // One 60 Hz frame moves about one frame of the release velocity: no
        // jump or stall when the finger lifts.
        let frame = MapPanInertia.advance(start, by: 1.0 / 60)
        XCTAssertEqual(frame.offset.dy, 1_200 / 60, accuracy: 1)

        // Advancing in frames or in one step gives the same coast.
        var velocity = start
        var travelled: CGFloat = 0
        for _ in 0..<60 {
            let step = MapPanInertia.advance(velocity, by: 1.0 / 60)
            travelled += step.offset.dy
            velocity = step.velocity
        }
        let whole = MapPanInertia.advance(start, by: 1)
        XCTAssertEqual(travelled, whole.offset.dy, accuracy: 0.01)
        XCTAssertEqual(velocity.dy, whole.velocity.dy, accuracy: 0.01)
        XCTAssertEqual(
            whole.velocity.dy, 1_200 * CGFloat(exp(-1 / MapPanInertia.timeConstant)), accuracy: 0.01)
    }

    func testReleaseSpikesAreLimited() throws {
        let start = try XCTUnwrap(
            MapPanInertia.initialVelocity(release: CGVector(dx: 30_000, dy: 40_000)))
        XCTAssertEqual(hypot(start.dx, start.dy), MapPanInertia.maximumReleaseSpeed, accuracy: 0.001)
        XCTAssertEqual(start.dx / start.dy, 0.75, accuracy: 0.000_1)
    }

    private func anchors(in viewport: CGSize) -> [CGPoint] {
        [
            CGPoint(x: viewport.width / 2, y: viewport.height / 2),
            CGPoint(x: 40, y: 70),
            CGPoint(x: viewport.width - 35, y: 95),
            CGPoint(x: 58, y: viewport.height - 80),
            CGPoint(x: viewport.width - 45, y: viewport.height - 60),
        ]
    }
}
