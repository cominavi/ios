import XCTest

/// The 45 Map screen states of docs/uikit-baseline.md (M01-M45), in the
/// order they are shot. A state that starts `.after` another continues in
/// the same app when that state was shot just before it.
enum BaselineMapStates {
    // MARK: Launch profiles

    /// The day is forced (`-cominavi-ui-testing-day`), because the remembered
    /// day survives scenario launches; so does the campus hint's seen flag. The base map is always passed
    /// explicitly: the last argument wins, so a stored YES cannot leak in.
    private static func map(scenario: String, vector: Bool) -> BaselineLaunch {
        BaselineLaunch(
            arguments: [
                "-cominavi-scenario", scenario,
                "-cominavi.map.vectorBaseMap", vector ? "YES" : "NO",
                "-cominavi.map.venueLevel", "1",
                "-cominavi-ui-testing-day", "1",
                // "Tap a hall to open its floor map" shows until a hall is
                // first opened, which an earlier state may have done: the
                // stored flag would make the campus differ between runs.
                "-map.campusHallHint.seen", "YES",
            ]
            // The raster map's street tiles come from the network; a flat
            // basemap keeps the glass chrome over it the same on every run.
            // The New Map's venue is part of its style, so it keeps it.
            + (vector ? [] : ["-cominavi-ui-testing-blank-basemap"]),
            tab: .map,
            ready: [.id("global-event-day-banner"), vector ? .id("map-level-switcher") : .id("campus-map-canvas")]
        )
    }

    static let teamRaster = map(scenario: "team", vector: false)
    static let teamVector = map(scenario: "team", vector: true)
    static let signedOutRaster = map(scenario: "signed-out", vector: false)

    /// Hook C: opens the map circle sheet for this catalog circle at launch.
    /// The sheet is modal: once it is up, the map's own elements (the day
    /// banner, the canvas) leave the accessibility tree, so the launch waits
    /// for the sheet, or for the circle page a combined space pushes in it.
    static func openingSheet(_ launch: BaselineLaunch, circle: Int, detent: String? = nil) -> BaselineLaunch {
        launch.adding(["-cominavi-ui-testing-map-open", String(circle)]
            + (detent.map { ["-cominavi-ui-testing-map-sheet-detent", $0] } ?? []))
            .waiting(for: [.anyOf([.id("map-circle-sheet"), .id("circle-detail-screen")])])
    }

    // MARK: Shared steps

    static let openSearch: [BaselineStep] = [
        .tap(.id("map-search-button")),
        .wait(.id("map-search-field")),
    ]

    static func search(_ text: String) -> [BaselineStep] {
        openSearch + [.type(text)]
    }

    /// Banner, then the day row: choosing a day closes the sheet itself.
    static func selectDay(_ day: Int) -> [BaselineStep] {
        [
            .tap(.id("global-event-day-banner")),
            .tap(.id("global-day-\(day)")),
            .waitGone(.id("catalog-event-day-sheet")),
        ]
    }

    static let openWestHall: [BaselineStep] = [
        .tap(.id("map-venue-badge-4")),
        .wait(.id("map-genre-button")),
    ]

    static let longPressLocation: [BaselineStep] = [
        .longPress(.id("where-am-i-button")),
    ]

    static let gpsModeRow = BaselineSelector.anyOf([
        .id("location-mode-gps"),
        .localized(en: "GPS Mode", ja: "GPSモード", zhHans: "GPS 模式"),
    ])

    static let compassOverlayRow = BaselineSelector.anyOf([
        .id("manual-compass-overlay-toggle"),
        .localized(en: "Show Compass Overlay", ja: "コンパスオーバーレイを表示", zhHans: "显示指南针浮层"),
    ])

    static let circleSheet = BaselineSelector.id("map-circle-sheet")

    /// A state with a spinning activity indicator never holds still: it is
    /// shot after a short cap, and the spinner's few pixels stay within the
    /// comparison's allowance.
    static let spinner = BaselineSettle(stableFor: 2, cap: 4)

    /// Closes the circle sheet of hook C; the map stays where the sheet
    /// took it.
    static let closeSheet: [BaselineStep] = [
        .wait(circleSheet, timeout: 60),
        .tap(.id("map-circle-sheet-close")),
        .waitGone(circleSheet),
        .wait(.id("global-event-day-banner")),
    ]

    // MARK: States

    static let all: [BaselineState] = scope + callouts + searchStates + circleSheetStates
        + destination + location + loading

    /// Inventory states that cannot be shot; each has a comment where it
    /// would be declared.
    static let dropped = ["M44-map-loading-venue"]

    // 2.1 Scope, base map, level
    static let scope: [BaselineState] = [
        BaselineState(
            "M01-map-campus-raster", .mapScope, .launch(teamRaster),
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Top panel, bottom row (attribution, compass, where-am-i); team: tab accessory present"
        ),
        BaselineState(
            "M02-map-campus-vector", .mapScope, .launch(teamVector),
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "New Map, level switcher 4F/2F/1F with 1F selected"
        ),
        BaselineState(
            "M03-map-campus-signed-out", .mapScope, .launch(signedOutRaster),
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "No tab bottom accessory"
        ),
        BaselineState(
            "M04-map-campus-landscape", .mapScope, .launch(teamRaster),
            steps: [.orientation(.landscapeLeft), .wait(.id("global-event-day-banner"))],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "Compact x compact single-row selectors"
        ),
        BaselineState(
            "M05-map-hall-raster", .mapScope, .launch(teamRaster),
            steps: openWestHall,
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Venue scope: hall name in the selector, genre button"
        ),
        BaselineState(
            "M06-map-hall-vector", .mapScope, .launch(teamVector),
            steps: openWestHall,
            mask: .canvas, settle: .map, layoutSensitive: false
        ),
        BaselineState(
            "M07-map-venue-menu", .mapScope, .launch(teamRaster),
            steps: [.tap(.id("map-venue-selector"))],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Hall menu of toggles with subtitles; rows have no ids"
        ),
        BaselineState(
            "M08-map-genre-legend", .mapScope, .after("M05-map-hall-raster"),
            steps: [.tap(.id("map-genre-button")), .wait(.id("map-legend-items"))],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Genre overlay on, legend expanded"
        ),
        BaselineState(
            "M09-map-genre-legend-collapsed", .mapScope, .after("M08-map-genre-legend"),
            steps: [.tap(.id("map-legend-toggle")), .waitGone(.id("map-legend-items"))],
            mask: .canvas, settle: .map, layoutSensitive: false
        ),
        BaselineState(
            "M10-map-level-2", .mapScope, .launch(teamVector),
            steps: [.tap(.id("map-level-2"))],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "2F selected"
        ),
        BaselineState(
            "M11-map-raster-canvas-fallback", .mapScope, .after("M05-map-hall-raster"),
            steps: selectDay(2) + [
                .wait(.id("interactive-map-canvas")),
                .waitGone(.id("unified-map-canvas")),
            ],
            mask: .none, settle: .map, layoutSensitive: false,
            note: "SwiftUI InteractiveMapCanvas: the raster venue scope on a day without a campus"
        ),
    ]

    // 2.2 Callouts
    static let callouts: [BaselineState] = [
        BaselineState(
            "M12-map-facility-callout", .mapCallouts, .launch(teamRaster),
            steps: [.tap(.id("map-facility-conference-tower")), .wait(.id("map-facility-callout"))],
            mask: .canvas, settle: .map, layoutSensitive: true
        ),
        BaselineState(
            "M13-map-event-feature-callout", .mapCallouts,
            .launch(openingSheet(teamVector.adding(["-cominavi.map.eventLayerComiket", "109"]), circle: 9719)),
            // Event features are read only when they are drawn, which is
            // closer than the campus: the sheet zooms the map to 西あ01.
            steps: closeSheet + [
                // A point feature off the tables: an area's centre can be a
                // table, which opens the circle sheet instead.
                .tap(.id("map-event-feature-area.first-aid-conference-1f-d12")),
                .wait(.id("map-event-feature-callout")),
            ],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "C109 event layer borrowed on the C104 demo"
        ),
        BaselineState(
            "M14-map-venue-facility-callout", .mapCallouts, .launch(openingSheet(teamVector, circle: 9719)),
            steps: closeSheet + [
                .tap(.prefix("map-venue-facility-")),
                .wait(.id("map-event-feature-callout")),
            ],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "Base-map facility group callout (same view as M13)"
        ),
    ]

    // 2.3 Search
    static let searchStates: [BaselineState] = [
        BaselineState(
            "M15-map-search-empty-focused", .mapSearch, .launch(teamRaster),
            steps: openSearch,
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: true,
            note: "Field focused, placeholder, Go to Space"
        ),
        BaselineState(
            "M16-map-search-searching", .mapSearch,
            .launch(teamRaster.adding(["-cominavi-ui-testing-map-latency", "600000"])),
            steps: search("smycke"),
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: false,
            note: "Spinner in place of the count, held by -cominavi-ui-testing-map-latency"
        ),
        BaselineState(
            "M17-map-search-results", .mapSearch, .after("M15-map-search-empty-focused"),
            steps: [.type("あ01"), .wait(.id("map-search-results"))],
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: true,
            note: "Day N headers, rows, count"
        ),
        BaselineState(
            "M18-map-search-results-scrolled", .mapSearch, .after("M15-map-search-empty-focused"),
            // The four rows of M17 fit, so nothing scrolls: the whole あ
            // block does not. The results list dismisses the keyboard when
            // it scrolls (`.scrollDismissesKeyboard(.immediately)`).
            steps: [
                .type("あ"), .wait(.id("map-search-results")), .swipe(.up, in: .id("map-search-results")),
                .waitKeyboardGone(),
            ],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "Pinned day header over the scrolled rows; the drag dismissed the keyboard"
        ),
        BaselineState(
            "M19-map-search-other-day", .mapSearch, .after("M15-map-search-empty-focused"),
            steps: [.type("ESSENTIA"), .wait(.id("map-search-empty"))],
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: true,
            note: "No circles on Day 1 · 1 on Day 2"
        ),
        BaselineState(
            "M20-map-search-no-result", .mapSearch, .after("M15-map-search-empty-focused"),
            steps: [.type("zzqxzz"), .wait(.id("map-search-empty"))],
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: false
        ),
        BaselineState(
            "M21-map-search-other-level", .mapSearch,
            .launch(teamVector.adding(["-cominavi.map.venueLevel", "4"])),
            steps: search("smycke") + [.wait(.prefix("map-search-result-level-"))],
            mask: BaselineMask.canvas.withKeyboard, settle: .map, layoutSensitive: true,
            note: "Row badge 1F while 4F is shown"
        ),
    ]

    // 2.4 Circle sheet
    static let circleSheetStates: [BaselineState] = [
        BaselineState(
            "M22-map-sheet-ab", .mapCircleSheet, .launch(openingSheet(teamRaster, circle: 9719)),
            steps: [.wait(circleSheet, timeout: 60)],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: true,
            note: "Table 西あ01: smycke (a) + GLOOMY SUNDAY (b, favourite), plan card, 0.62 detent"
        ),
        BaselineState(
            "M30-map-sheet-pushed-detail", .mapCircleSheet, .after("M22-map-sheet-ab"),
            steps: [.tap(.id("map-circle-artwork-a")), .wait(.id("circle-detail-screen"))],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: true,
            note: "Circle page pushed inside the sheet at large"
        ),
        BaselineState(
            "M23-map-sheet-ab-large", .mapCircleSheet,
            .launch(openingSheet(teamRaster, circle: 9719, detent: "large")),
            steps: [.wait(circleSheet, timeout: 60)],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: true
        ),
        BaselineState(
            "M24-map-sheet-ab-large-end", .mapCircleSheet, .after("M23-map-sheet-ab-large"),
            steps: [.scrollToEnd(in: circleSheet)],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: false,
            note: "Pin button and bottom inset"
        ),
        BaselineState(
            "M25-map-sheet-address-copied", .mapCircleSheet, .after("M24-map-sheet-ab-large-end"),
            // At the 0.62 detent the address row is below the fold; a tap on
            // its frame lands outside the sheet and closes it.
            steps: [.tap(.id("map-circle-address-copy"))],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: false,
            note: "Copied stays until the selection changes"
        ),
        BaselineState(
            "M26-map-sheet-signed-out", .mapCircleSheet, .launch(openingSheet(signedOutRaster, circle: 9719)),
            steps: [.wait(circleSheet, timeout: 60)],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: false,
            note: "No favourite mark; signed-out plan card"
        ),
        BaselineState(
            "M27-map-sheet-no-circle", .mapCircleSheet, .launch(teamRaster),
            steps: search("西く24") + [
                .tap(.id("map-search-result-1-table-8-24-0")),
                .wait(circleSheet, timeout: 60),
            ],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: true,
            note: "No circle assigned"
        ),
        BaselineState(
            "M28-map-sheet-loading", .mapCircleSheet,
            .launch(openingSheet(teamRaster, circle: 9719).adding(["-cominavi-ui-testing-map-latency", "600000"])),
            steps: [.wait(circleSheet, timeout: 60)],
            mask: .canvasAboveSheet, settle: spinner, layoutSensitive: false,
            note: "Loading circles…, held by -cominavi-ui-testing-map-latency"
        ),
        BaselineState(
            "M29-map-sheet-combined-ab-autopush", .mapCircleSheet, .launch(openingSheet(teamRaster, circle: 1455)),
            steps: [.wait(.id("circle-detail-screen"), timeout: 60)],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: true,
            note: "Combined 東Ｎ01ab pushes the circle page by itself"
        ),
    ]

    // 2.5 Destination
    static let destination: [BaselineState] = [
        BaselineState(
            "M31-map-destination-pinned", .mapDestination,
            .launch(openingSheet(teamRaster, circle: 9719, detent: "large")),
            // The pin button is below the fold of the sheet: scroll to it
            // first, or the tap lands outside the sheet and closes it.
            steps: [
                .wait(circleSheet, timeout: 60),
                .scrollToEnd(in: circleSheet),
                .tap(.id("map-circle-pin-destination")),
                .wait(.id("find-table-button")),
            ],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Bottom row with two controls"
        ),
        BaselineState(
            "M32-map-destination-dialog", .mapDestination, .after("M31-map-destination-pinned"),
            steps: [.tap(.id("find-table-button")), .wait(.id("copy-destination-button"))],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Confirmation dialog titled with the address"
        ),
        BaselineState(
            "M33-map-destination-copied", .mapDestination, .after("M32-map-destination-dialog"),
            steps: [.tap(.id("copy-destination-button")), .waitGone(.id("copy-destination-button"))],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "Pin glyph becomes a checkmark"
        ),
    ]

    // 2.6 Location modes, permission, compass
    static let location: [BaselineState] = [
        BaselineState(
            "M34-map-location-menu", .mapLocation, .launch(teamRaster),
            steps: longPressLocation,
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "Manual/GPS picker, compass overlay, Set My Location…"
        ),
        BaselineState(
            "M35-map-whereami-sheet", .mapLocation, .launch(teamRaster),
            steps: [.tap(.id("where-am-i-button")), .wait(.id("where-am-i-flow"))],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: false
        ),
        BaselineState(
            "M36-map-current-location-sheet", .mapLocation, .after("M35-map-whereami-sheet"),
            steps: [
                .tap(.id("where-am-i-venue-4")),
                .tap(.id("where-am-i-character-あ")),
                .tap(.id("where-am-i-digit-0")),
                .tap(.id("where-am-i-digit-1")),
                .tap(.id("where-am-i-locate")),
                .wait(.id("current-location-sheet")),
            ],
            mask: .canvasAboveSheet, settle: .map, layoutSensitive: false
        ),
        BaselineState(
            "M37-map-located-manual", .mapLocation, .after("M36-map-current-location-sheet"),
            steps: [.tap(.id("current-location-close")), .wait(.id("current-location-button"))],
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "The puck is on the canvas and is masked with it"
        ),
        BaselineState(
            "M38-map-gps-warning-alert", .mapLocation, .launch(teamRaster.showingGPSWarning()),
            steps: longPressLocation + [.tap(gpsModeRow), .wait(.id("gps-location-warning-confirm"))],
            mask: .canvas, settle: .map, layoutSensitive: true,
            note: "GPS works best outdoors"
        ),
        BaselineState(
            "M39-map-gps-permission-overlay", .mapLocation,
            .launch(teamRaster.adding([
                "-cominavi-ui-testing-location-authorization", "denied",
                "-cominavi-ui-testing-location-mode", "gps",
            ])),
            steps: [.wait(.id("gps-location-permission-recovery"))],
            mask: .canvas, settle: .map, layoutSensitive: true
        ),
        BaselineState(
            "M40-map-gps-located", .mapLocation,
            .launch(teamRaster.adding([
                "-cominavi-ui-testing-location", "35.63085,139.79740,10",
                "-cominavi-ui-testing-location-authorization", "when-in-use",
                "-cominavi-ui-testing-location-mode", "gps",
            // A GPS fix opens its hall, so the campus canvas never shows.
            ]).waiting(for: [.id("global-event-day-banner"), .id("current-location-button")])),
            mask: .canvas, settle: .map, layoutSensitive: false,
            note: "GPS mode, located inside East 1-2"
        ),
        BaselineState(
            "M41-map-compass-overlay-waiting", .mapLocation, .launch(teamRaster),
            steps: longPressLocation + [.tap(compassOverlayRow), .wait(.id("manual-compass-overlay"))],
            mask: .overlayKeep, settle: .map, layoutSensitive: false,
            note: "Faint ring, no heading"
        ),
        BaselineState(
            "M42-map-compass-overlay-heading", .mapLocation,
            .launch(teamRaster.adding(["-cominavi-ui-testing-heading", "30"])),
            steps: longPressLocation + [.tap(compassOverlayRow), .wait(.id("manual-compass-overlay"))],
            mask: .overlayKeep, settle: .map, layoutSensitive: false,
            note: "Needle at 30°"
        ),
    ]

    // 2.7 Loading and failure
    static let loading: [BaselineState] = [
        BaselineState(
            "M43-map-loading-campus", .mapLoading,
            .launch(teamRaster.adding(["-cominavi-ui-testing-map-phase", "loading"]).waiting(for: [
                .localized(en: "Loading campus…", ja: "会場全体を読み込み中…", zhHans: "正在加载整个会场…"),
            ])),
            mask: .none, settle: spinner, layoutSensitive: false
        ),
        // M44-map-loading-venue is not shot. "Loading venue…" needs the
        // venue scope with no scene and no campus, and the map never gets
        // there: a hall opens from the campus, and a day change keeps the
        // last scene and campus on screen until the new day's scene arrives
        // (MapScreenModel.load()). Holding that load
        // (-cominavi-ui-testing-map-phase loading-after-first) leaves the
        // previous day's hall on screen.
        BaselineState(
            "M45-map-failed", .mapLoading,
            .launch(teamRaster.adding(["-cominavi-ui-testing-map-phase", "failed"])
                .waiting(for: [.id("map-retry-button")])),
            mask: .none, settle: .map, layoutSensitive: true,
            note: "Map unavailable + Try Again"
        ),
    ]
}
