import XCTest

/// Checks the baseline's state declarations without a simulator capture, so
/// a broken `.after` or a lost state fails in UISmoke, not hours into a run.
final class BaselineDeclarationTests: XCTestCase {
    /// Every state id is unique and starts with its inventory number, and
    /// every `.after` names a declared state.
    func testStateDeclarationsAreConsistent() throws {
        let ids = BaselineCatalog.all.map(\.id)
        XCTAssertEqual(
            ids.count - BaselineMapSweepStates.all.count - BaselineSweepStates.all.count
                - BaselineProfileStates.all.count
                + BaselineMapStates.dropped.count, 80,
            "docs/uikit-baseline.md lists 80 states; a dropped state is listed in `dropped`"
        )
        for id in BaselineMapStates.dropped {
            XCTAssertNil(BaselineCatalog.state(id), "\(id) is both dropped and declared")
        }
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate state ids")
        for state in BaselineCatalog.all {
            XCTAssertNotNil(state.id.range(of: #"^[MCEPUA]\d\d-[a-z0-9-]+$"#, options: .regularExpression), state.id)
            if case .after(let parent) = state.start {
                XCTAssertNotNil(BaselineCatalog.state(parent), "\(state.id) continues after unknown \(parent)")
            }
        }
    }

    /// The canvas mask is the canvas minus the chrome over it.
    func testMaskSubtractionLeavesTheCanvasOutsideTheHoles() {
        let holes = BaselineEngine.subtract(
            [CGRect(x: 10, y: 10, width: 20, height: 20)],
            from: CGRect(x: 0, y: 0, width: 100, height: 100)
        )
        let area = holes.reduce(0) { $0 + $1.width * $1.height }
        XCTAssertEqual(area, 100 * 100 - 20 * 20)
    }
}
