import XCTest

@testable import ComiNavi

@MainActor
final class MapFrameLogTests: XCTestCase {
    func testASeriesLeavesOutIdleGapsAndCountsHitches() {
        var series = MapFrameLog.Series()
        var time = 100.0
        series.frame(at: time)
        // 60 frames at 120 Hz, one of 50 ms, then a pause of 2 s.
        for _ in 0..<60 {
            time += 1.0 / 120
            series.frame(at: time)
        }
        time += 0.05
        series.frame(at: time)
        time += 2
        series.frame(at: time)
        time += 1.0 / 120
        series.frame(at: time)

        XCTAssertEqual(series.intervals.count, 62)
        let summary = series.summary("basemap")
        XCTAssertTrue(summary.hasPrefix("basemap frames=62 "), summary)
        XCTAssertTrue(summary.contains(" p50=8.3ms "), summary)
        XCTAssertTrue(summary.contains(" max=50.0ms "), summary)
        XCTAssertTrue(summary.contains(" hitches=1 "), summary)
        // (50 - 16.7) ms over 0.558 s of drawing (62 intervals).
        XCTAssertTrue(summary.hasSuffix(" hitchMsPerS=59.7"), summary)
    }

    func testTheLogWaitsForATouch() {
        let log = MapFrameLog()
        log.basemapFrameFinished()
        log.basemapFrameFinished()
        XCTAssertEqual(log.summary, "waiting for a touch")
        XCTAssertEqual(MapFrameLog.View(log: log).accessibilityLabel, "waiting for a touch")
        log.touchBegan()
        log.stop()
        XCTAssertEqual(log.summary, "basemap frames=0 | main frames=0")
    }
}
