import XCTest

/// Map states of the visual sweep (cominavi/cominavi#110, S1) that the UIKit
/// baseline (M01-M45) does not reach: the C109 event layer on every level,
/// table zoom in each hall, and the callout of each kind of place. They are
/// not part of the 80 states of docs/uikit-baseline.md and are shot only
/// when named (`--states M46` and later, or `--test testMapSweep`).
///
/// Each state starts the camera with `-cominavi-ui-testing-map-camera`, so a
/// place is on screen at the zoom where the map draws it without a pinch,
/// which the iPhone Duo does not take from AXe.
enum BaselineMapSweepStates {
    /// The team scenario with the C109 event layer and the real street map.
    private static func eventMap(
        level: Int = 1,
        camera: (latitude: Double, longitude: Double, zoom: Double)? = nil
    ) -> BaselineLaunch {
        BaselineLaunch(
            arguments: [
                "-cominavi-scenario", "team",
                "-cominavi.map.venueLevel", String(level),
                "-cominavi-ui-testing-day", "1",
                "-map.campusHallHint.seen", "YES",
                "-cominavi.map.eventLayerComiket", "109",
            ] + (camera.map {
                ["-cominavi-ui-testing-map-camera", "\($0.latitude),\($0.longitude),\($0.zoom)"]
            } ?? []),
            tab: .map,
            ready: [.id("global-event-day-banner"), .id("map-level-switcher")]
        )
    }

    /// Zoom 6 times the campus limit draws every facility and event area
    /// (vector zoom 16.5 and up) with room around the place.
    private static let placeZoom = 6.0

    /// A tap on a place the map reads out as `map-venue-facility-<id>` or
    /// `map-event-feature-<id>`, and its callout.
    private static func callout(
        _ id: String, _ name: String, element: String, level: Int = 1,
        at coordinate: (Double, Double), zoom: Double = placeZoom, note: String
    ) -> BaselineState {
        BaselineState(
            id, .mapSweep,
            .launch(eventMap(level: level, camera: (coordinate.0, coordinate.1, zoom))),
            steps: [
                .tap(.id(element)),
                .wait(.id("map-event-feature-callout")),
            ],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "\(name): \(note)"
        )
    }

    static let all: [BaselineState] = [
        BaselineState(
            "M46-sweep-campus-event", .mapSweep, .launch(eventMap()),
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Campus, 1F, C109 event layer, real streets"
        ),
        BaselineState(
            "M47-sweep-campus-event-2f", .mapSweep, .launch(eventMap(level: 2)),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Campus 2F"
        ),
        BaselineState(
            "M48-sweep-campus-event-4f", .mapSweep, .launch(eventMap(level: 4)),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Campus 4F"
        ),
        BaselineState(
            "M49-sweep-east-tables", .mapSweep,
            .launch(eventMap(camera: (35.630849, 139.798132, 12))),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Table zoom in East 2"
        ),
        BaselineState(
            "M50-sweep-west-tables", .mapSweep,
            .launch(eventMap(camera: (35.628949, 139.795451, 12))),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Table zoom in West 1"
        ),
        BaselineState(
            "M51-sweep-south-tables", .mapSweep,
            .launch(eventMap(camera: (35.627250, 139.795455, 12))),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Table zoom in South 1"
        ),
        BaselineState(
            "M52-sweep-circle-names", .mapSweep,
            .launch(eventMap(camera: (35.630849, 139.798132, 30))),
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Circle names and artwork"
        ),
        BaselineState(
            "M53-sweep-floor-change", .mapSweep,
            .launch(eventMap(camera: (35.63010, 139.79362, 6))),
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Yagura bridge on 1F: the route that continues on 2F"
        ),
        BaselineState(
            "M54-sweep-floor-change-2f", .mapSweep,
            .launch(eventMap(level: 2, camera: (35.63010, 139.79362, 6))),
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Yagura bridge on 2F"
        ),
        BaselineState(
            "M55-sweep-day-picker", .mapSweep, .launch(eventMap()),
            steps: [.tap(.id("global-event-day-banner")), .wait(.id("catalog-event-day-sheet"))],
            mask: .canvas, settle: .map, layoutSensitive: true, note: "Day sheet over the map"
        ),
        callout(
            "M56-sweep-callout-toilet", "Toilet", element: "map-venue-facility-facility.toilet-east-1f-01",
            at: (35.631253, 139.799304), note: "base-map facility"
        ),
        callout(
            "M57-sweep-callout-accessible-toilet", "Accessible restroom",
            element: "map-venue-facility-facility.toilet-east-1f-07",
            at: (35.631231, 139.796562), note: "base-map facility"
        ),
        callout(
            "M58-sweep-callout-station", "Station",
            element: "map-venue-facility-facility.station-kokusai-tenjijo",
            at: (35.634443, 139.791752), note: "Kokusai-tenjijo, 1F"
        ),
        callout(
            "M59-sweep-callout-stairs", "Stairs", element: "map-venue-facility-vertical.east-galleria-stairs-01",
            at: (35.632284, 139.798824), note: "Galleria stairs, 1F to 2F"
        ),
        callout(
            "M60-sweep-callout-elevator", "Elevator", element: "map-venue-facility-vertical.atrium-elevator",
            at: (35.629430, 139.794849), note: "Atrium elevator, 1F 2F 4F"
        ),
        callout(
            "M61-sweep-callout-entrance", "Entrance", element: "map-event-feature-entrance.east",
            at: (35.634800, 139.800800), note: "East entrance"
        ),
        callout(
            "M62-sweep-callout-cosplay", "Cosplay area", element: "map-event-feature-area.cosplay-garden-d12",
            at: (35.631160, 139.794551), note: "Garden, Days 1 and 2"
        ),
        callout(
            "M63-sweep-callout-qr-exchange", "QR exchange", element: "map-event-feature-area.qr-exchange-station",
            at: (35.634031, 139.791149), note: "By the station, 8:00 to 12:30"
        ),
        callout(
            "M64-sweep-callout-queue", "Waiting area", element: "map-event-feature-queue.east-am",
            at: (35.633816, 139.800533), note: "East morning queue"
        ),
        callout(
            "M65-sweep-callout-route", "Route", element: "map-event-feature-route.station-r03-to-yagura",
            at: (35.632328, 139.792257), note: "Station to Yagura bridge"
        ),
        callout(
            "M66-sweep-callout-closed", "Closed area", element: "map-event-feature-area.closed-first-aid-east-4-1f",
            at: (35.631430, 139.796677), note: "Hatched, under construction"
        ),
        callout(
            "M67-sweep-callout-changing-2f", "Changing room", element: "map-event-feature-area.changing-tft-2f-d12",
            level: 2, at: (35.630399, 139.789431), note: "TFT 2F, long name"
        ),
        callout(
            "M68-sweep-callout-west-south-entrance", "Entrance 2F",
            element: "map-event-feature-entrance.west-south", level: 2,
            at: (35.629400, 139.793600), note: "Two entrances at one point"
        ),
    ]
}
