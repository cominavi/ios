# Screenshot baseline for the UIKit rewrite

The Map screen and the circle details page are being rewritten from SwiftUI to
UIKit (cominavi/cominavi#102). Before either is rewritten, this baseline
photographs every state of the SwiftUI versions. After the rewrite, the same
states are shot again with the UIKit versions on, and
`Scripts/uikit-baseline/compare` checks them pixel by pixel.

- The states are declared in Swift: `ComiNaviUITests/Baseline/BaselineMapStates.swift`
  (M01–M45) and `BaselineCircleStates.swift` (C01–C36).
- Profile, its pages and sheets (U01–U47), and the screens before the app
  (A01–A07: sign-in, the Explore onboarding, the catalog's loading and
  failure surfaces) are in `BaselineProfileStates.swift`. They are not part of
  the UIKit comparison; the visual sweep (cominavi/cominavi#110) shoots them
  with `--states U,A --languages en,ja,zh-Hans,zh-Hant,ko`.
- `BaselineCaptureUITests` shoots them, one test method per group.
  `BaselineEngine.swift` launches, drives, settles and writes.
- `Scripts/uikit-baseline/capture` runs it on a simulator;
  `Scripts/uikit-baseline/compare` compares two captures.

## Where the images live

In `build/uikit-rewrite/baseline/<git short sha>[-<label>]/` in the folder
that holds the main checkout (for a checkout at `~/repos/cominavi/ios`, that is
`~/repos/cominavi/build/uikit-rewrite/baseline/`), whichever worktree the
capture runs from. `COMINAVI_BASELINE_ROOT` or `--out` choose another place.
**Never in git:** this repository is public, and the shots contain catalog
data and artwork that are not ours. Inside a capture:

```
<device>/<lang>-<appearance>[-<content size>]/<state>.png    the shot
<device>/<lang>-<appearance>[-<content size>]/<state>.json   its sidecar
<device>/.../<state>.failed.txt, .failed.png                 a state that could not be reached
_runs/<time>/build.log, test-<appearance>.log, result-<appearance>.xcresult
```

The sidecar records the state id, device, language, appearance, content size,
time zone, commit, launch arguments, whether the screen settled, how long reaching the
state (`reachSeconds`: launch and steps) and settling (`settleSeconds`) took,
and the masked rectangles in pixels.

## Capture

Use a simulator of your own, not one another agent or person is using. The
reference device is an iPhone 17 Pro.

```sh
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture                 # all 81 states, en/ja/zh-Hans, light and dark
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --states M22,C1 --languages en --appearances light
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --test testMapSearch --no-build
# The visual sweep (cominavi/cominavi#110): all five app languages
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --states M --languages en,ja,zh-Hans,zh-Hant,ko
# The sweep's own Map states (BaselineMapSweepStates.swift, M46-M68): event layer, table zoom, each callout
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --states @sweep --languages en,ja,zh-Hans,zh-Hant,ko
# Layout extras: light only, layout-sensitive states only
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --states @layout --appearances light --content-size AccessibilityXL
COMINAVI_SIM_UDID=<duo-udid> Scripts/uikit-baseline/capture --states @layout --appearances light
# Extra launch arguments for the app
COMINAVI_SIM_UDID=<udid> Scripts/uikit-baseline/capture --label level2 --states M --extra-args "-cominavi.map.venueLevel 2"
```

`--extra-args` reaches the app through `BASELINE_EXTRA_ARGS`, after every
other argument, and each sidecar records it in `extraArguments`, so a
capture shows which page it shot.

On the iPhone Duo the capture runs in whichever posture the simulator is in;
the script does not change it. Folded (the boot state) the app is on the
cover display, 466 × 678 pt. To shoot the inner display, unfold it first with
`COMINAVI_SIM_UDID=<duo-udid> Scripts/sim/cominavi-sim hinge 180` and give the
capture its own `--out` or `--label` (both postures write to `iPhone-Duo/`).
Unfolded, the app lies landscape at 951 × 669 pt while `XCUIScreen.main` is
still the cover display and `XCUIApplication.screenshot()` is black, so the
engine shoots the inner display and drives the app from its window (see
`BaselineShot` and `coordinate` in `BaselineEngine.swift`).

The script builds the Debug app once into `build/BaselineDerivedData`, sets the
status bar to 9:41 with full battery and bars, runs the tests with timeouts
off once per appearance (setting the simulator to it with
`xcrun simctl ui <udid> appearance` first), clears the status bar, and prints each state's reach and settle times
and the shots and failures per folder. It
exits 1 when a state failed or a run wrote no shots. A watchdog stops the build,
or an appearance's test run, after `COMINAVI_BASELINE_WATCHDOG` seconds
(default 7200), and stops an xcodebuild that stays alive 60 s after its tests
ended, as `Scripts/test` does. `--help` lists every option.

Inside the test, these variables (passed as `TEST_RUNNER_<name>`) choose the
run: `BASELINE_DIR`, `BASELINE_STATES` (ids or prefixes; `@layout`),
`BASELINE_LANGUAGES`, `BASELINE_APPEARANCES`, `BASELINE_CONTENT_SIZE`,
`BASELINE_EXTRA_ARGS`, `BASELINE_COMMIT`, `BASELINE_DEVICE`. Without
`BASELINE_DIR` every method is skipped; UISmoke also lists the class in
`skippedTests`. Each test method prints the states its filter selects
(`BASELINE <group>: BASELINE_STATES <filter> selects <n> states: <ids>`) and
is skipped when that is none.

`BASELINE_APPEARANCES` names one appearance, `light` or `dark` (unset:
`light`); a list of two fails the run. The tests never switch the appearance:
apps launched in the first minute after an in-test switch can still come up
in the old appearance. The host sets the simulator's appearance before the
run, and each test method fails before it shoots anything when
`XCUIDevice.shared.appearance` is not the one named (a simulator whose
appearance was never set reports `unspecified`, which counts as light).

### How a state is shot

1. **Launch** through `XCUIApplication.cominavi` with the state's launch
   profile, the language, `-UIPreferredContentSizeCategoryName` (L unless
   `BASELINE_CONTENT_SIZE` says otherwise), the GPS-warning onboarding marked
   done (M38 passes it as NO), and `BASELINE_EXTRA_ARGS` last, with the
   environment `TZ=Asia/Tokyo`, so dates the app formats in the local time
   zone (the enrichment fixture's post dates) do not depend on the simulator.
   Portrait. Wait for the
   profile's ready elements (up to 180 s: the first launch builds the map index).
2. **Steps** by accessibility identifier, each resolved from one accessibility
   snapshot and tapped by coordinate (`SnapshotDriver`, shared with the agent
   driver), because XCUITest's idle waits take tens of seconds next to the live
   map. Drags are slow and held at the end, so they never fling.
3. **Settle**: a state with the keyboard mask first waits up to 30 s for the
   keyboard and fails when it does not come up. Then screenshots until two
   in a row match outside the masks (no channel differs by more than 2/255:
   Liquid Glass over an animating map shifts chrome by a level or two
   forever; with the keyboard mask, up to 1000 pixels may differ, for the
   focused field's blinking caret, about 432 pixels at 3x, and its refraction
   in the glass panel beside the field) and the screen has not changed
   for 0.5 s (2 s on the map, where the team
   scenario seeds favourites a moment late), capped at 10 s (20 s on the map).
   A state with a spinner (M28, M43) never holds still and is shot after a
   4 s cap. While the screen changes the masks are read again, because the
   frames under them can still be moving (the keyboard rising).
   A state that did not settle is still written, with `settled: false`.
   In landscape (M04) the whole screen is shot and turned upright, because
   `XCUIApplication.screenshot()` crops a landscape screen with the portrait
   frame.
4. **Write** the PNG and the sidecar.

Launches are kept few. A state that starts after another continues in the same
app when that state was shot just before it.

## Compare

```sh
Scripts/uikit-baseline/compare <baseline capture> <candidate capture>
Scripts/uikit-baseline/compare <baseline> <candidate> --states M2 --delta 8 --max-fraction 0.001
```

Per state, a pixel differs when any channel differs by more than **8/255**, and
the state fails when more than **0.1 %** of its unmasked pixels differ, when
the sizes differ, or when the candidate lacks the shot. Masks are the union of
both sidecars; a missing or unreadable sidecar adds none, and the table says so. The tool writes `<state>.diff.png` (candidate in grey,
differences red, masks blue) and `index.html` into
`<candidate>/_compare-<baseline name>/`, prints a table, and exits 1 on any
failure or when no baseline shot is selected, and 2 when a folder is missing. It is a Swift program using only ImageIO and CoreGraphics; the wrapper
builds it with optimizations into `build/uikit-baseline/`.

## Masks

| Mask | Excluded from the comparison |
|---|---|
| `none` | nothing (the status bar is fixed by the override) |
| `canvas` | the map canvas (`unified-map-canvas`, `campus-map-canvas`) minus the chrome over it: the top panel, search, level switcher, legend, callouts, location and destination controls, compass and attribution, the tab bar, navigation bars, alerts, menus and sheets. MapLibre tiles are remote and arrive at varying times. |
| `canvas+sheet` | `canvas`, limited to the strip above the top edge of the sheet (`map-circle-sheet`, `where-am-i-flow`, `current-location-sheet`) |
| `canvas` or `canvas+sheet` while a modal sheet is up | A modal sheet takes the map, its canvas and its chrome out of the accessibility tree, so their frames are unknown. The whole screen outside the sheet is masked, top panel included; the states without a sheet (M02, M06) compare that chrome. The sidecar gives the reason `… (map hidden by the sheet)`. |
| `overlay-keep` | `canvas`, but the manual compass overlay is compared |
| `+kbd` | also the system keyboard. The focused field (`map-search-field`, `circle-private-note`) stays compared: placeholder, typed text and focus styling. Its caret blinks, which the settle loop's 1000-pixel allowance and the comparison's 0.1 % absorb. |

The comparison masks the union of both sidecars' rectangles. Shots taken before the focused field stayed compared carry a `focused-field` rectangle in their sidecar, which would hide that field again; retake such a reference before comparing the `+kbd` states against it.

Glass and material chrome blurs the canvas behind it, so chrome pixels over
the map can vary with the tiles even when the chrome is right. Measure that
noise on M02 across a few captures of one commit before choosing a per-state
allowance.

## Launch profiles

Every profile passes `-cominavi-ui-testing-day 1` (hook F) and sets the
environment `TZ=Asia/Tokyo` (`BaselineLaunch.environment`).

| Profile | Arguments | Tab | Ready when |
|---|---|---|---|
| team | `-cominavi-scenario team -cominavi.map.venueLevel 1 -map.campusHallHint.seen YES -cominavi-ui-testing-blank-basemap` (the campus hint's seen flag survives launches, so it is fixed; the blank basemap removes the network street tiles from under the bundled venue, so the glass chrome over it is the same on every run) | map | `global-event-day-banner`, `map-level-switcher` |
| signed-out | as team with `-cominavi-scenario signed-out` | map | as team |
| any map profile + `-cominavi-ui-testing-map-open <id>` (hook C) | as that profile | map | `map-circle-sheet` or `circle-detail-screen`: the modal sheet hides the banner and the canvas from the accessibility tree |
| GPS located (M40) | team + hook B | map | `global-event-day-banner`, `current-location-button`: the fix opens its hall, so the campus canvas never shows |
| circle `<scenario>` `<id>` | `-cominavi-scenario <scenario> -cominavi-ui-testing-open-circle <id>` (hook E), plus `-cominavi-scenario-enrichment YES` for "+enrich" (hook A) | explore | `circle-detail-screen` |
| plans | `-cominavi-scenario summer-run` | plans | `circle:19016572` |

The debug hooks: A `-cominavi-scenario-enrichment`; B `-cominavi-ui-testing-location`,
`-heading`, `-location-authorization`, `-location-mode`; C `-cominavi-ui-testing-map-open`,
`-map-sheet-detent`; D `-cominavi-ui-testing-map-phase`, `-map-latency`;
E `-cominavi-ui-testing-open-circle`; F `-cominavi-ui-testing-day`;
G `-cominavi-ui-testing-circle-load`. All are Debug-only and opt-in.

## States

LS: layout-sensitive, also shot on the iPhone Duo and at AccessibilityXL
(light only). "after Mxx" continues from that state's end. Taps and waits name
accessibility identifiers.

### Map screen (45)

| Id | Arguments | Steps | Mask | LS |
|---|---|---|---|---|
| ~~M01-map-campus-raster~~ | not shot | The raster venue map is gone (2026-12); M02 is the campus. | | |
| M02-map-campus-vector | team | — | canvas | yes |
| M03-map-campus-signed-out | signed-out | — | canvas | |
| M04-map-campus-landscape | team | landscape left, wait `global-event-day-banner`; fails on the unfolded iPhone Duo, whose app is on a second display | canvas | |
| ~~M05-map-hall-raster~~ | not shot | The raster venue map is gone (2026-12); M06 is the hall. | | |
| M06-map-hall-vector | team | tap `map-venue-badge-4`, wait `map-genre-button` | canvas | yes |
| M07-map-venue-menu | team | tap `map-venue-selector` | canvas | yes |
| M08-map-genre-legend | after M06 | tap `map-genre-button`, wait `map-legend-items` | canvas | yes |
| M09-map-genre-legend-collapsed | after M08 | tap `map-legend-toggle` | canvas | |
| M10-map-level-2 | team | tap `map-level-2` | canvas | |
| ~~M11-map-raster-canvas-fallback~~ | not shot | The SwiftUI raster canvas is gone (2026-12). | | |
| ~~M12-map-facility-callout~~ | not shot | The SpriteKit facility markers are gone (2026-12); MapLibre draws the facilities, and M14 shows their callout. | | |
| M13-map-event-feature-callout | team, `-cominavi.map.eventLayerComiket 109`, map-open 9719 | close the sheet (`map-circle-sheet-close`; the map stays zoomed on 西あ01, where event features are read), tap `map-event-feature-area.first-aid-conference-1f-d12`, wait `map-event-feature-callout` | canvas | yes |
| M14-map-venue-facility-callout | team, map-open 9719 | close the sheet, tap the first `map-venue-facility-*`, wait `map-event-feature-callout` | canvas | |
| M15-map-search-empty-focused | team | tap `map-search-button` | canvas +kbd | yes |
| M16-map-search-searching | team, `-cominavi-ui-testing-map-latency 600000` | M15, type `smycke` | canvas +kbd | |
| M17-map-search-results | after M15 | type `あ01`, wait `map-search-results` | canvas +kbd | yes |
| M18-map-search-results-scrolled | after M15 | type `あ` (M17's four rows fit and do not scroll), wait `map-search-results`, drag up in it, wait for the keyboard to go (the list dismisses it when it scrolls) | canvas | |
| M19-map-search-other-day | after M15 | type `ESSENTIA`, wait `map-search-empty` | canvas +kbd | yes |
| M20-map-search-no-result | after M15 | type `zzqxzz`, wait `map-search-empty` | canvas +kbd | |
| M21-map-search-other-level | team, `-cominavi.map.venueLevel 4` | M15, type `smycke`, wait `map-search-result-level-*` | canvas +kbd | yes |
| M22-map-sheet-ab | team, `-cominavi-ui-testing-map-open 9719` | wait `map-circle-sheet` | canvas+sheet | yes |
| M23-map-sheet-ab-large | as M22, `-cominavi-ui-testing-map-sheet-detent large` | wait `map-circle-sheet` | canvas+sheet | yes |
| M24-map-sheet-ab-large-end | after M23 | drag up in the sheet to the end | canvas+sheet | |
| M25-map-sheet-address-copied | after M24 | tap `map-circle-address-copy` (below the fold at the 0.62 detent, where a tap on its frame closes the sheet) | canvas+sheet | |
| M26-map-sheet-signed-out | signed-out, map-open 9719 | wait `map-circle-sheet` | canvas+sheet | |
| M27-map-sheet-no-circle | team | M15, type `西く24`, tap `map-search-result-1-table-8-24-0` | canvas+sheet | yes |
| M28-map-sheet-loading | as M22, `-cominavi-ui-testing-map-latency 600000` | wait `map-circle-sheet` | canvas+sheet | |
| M29-map-sheet-combined-ab-autopush | team, map-open 1455 | wait `circle-detail-screen` | canvas+sheet | yes |
| M30-map-sheet-pushed-detail | after M22 | tap `map-circle-artwork-a`, wait `circle-detail-screen` | canvas+sheet | yes |
| M31-map-destination-pinned | as M23 | drag up in the sheet to the end, tap `map-circle-pin-destination`, wait `find-table-button` | canvas | yes |
| M32-map-destination-dialog | after M31 | tap `find-table-button`, wait `copy-destination-button` | canvas | yes |
| M33-map-destination-copied | after M32 | tap `copy-destination-button` | canvas | |
| M34-map-location-menu | team | long-press `where-am-i-button` | canvas | yes |
| M35-map-whereami-sheet | team | tap `where-am-i-button`, wait `where-am-i-flow` | canvas+sheet | |
| M36-map-current-location-sheet | after M35 | tap `where-am-i-venue-4`, `-character-あ`, `-digit-0`, `-digit-1`, `where-am-i-locate`; wait `current-location-sheet` | canvas+sheet | |
| M37-map-located-manual | after M36 | tap `current-location-close`, wait `current-location-button` | canvas | |
| M38-map-gps-warning-alert | team, `-cominavi.onboarding.completed.gps-location-mode-warning-v1 NO` | M34, tap `location-mode-gps` ("GPS Mode"), wait `gps-location-warning-confirm` | canvas | yes |
| M39-map-gps-permission-overlay | team, `-cominavi-ui-testing-location-authorization denied -cominavi-ui-testing-location-mode gps` | wait `gps-location-permission-recovery` | canvas | yes |
| M40-map-gps-located | team, `-cominavi-ui-testing-location 35.63085,139.79740,10`, authorization when-in-use, mode gps; ready on `current-location-button` | — | canvas | |
| M41-map-compass-overlay-waiting | team | M34, tap `manual-compass-overlay-toggle` ("Show Compass Overlay"), wait `manual-compass-overlay` | overlay-keep | |
| M42-map-compass-overlay-heading | team, `-cominavi-ui-testing-heading 30` | as M41 | overlay-keep | |
| M43-map-loading-campus | team, `-cominavi-ui-testing-map-phase loading` | wait the text "Loading campus…" | none | |
| ~~M44-map-loading-venue~~ | not shot | "Loading venue…" needs the venue scope with no scene and no campus, and the map never gets there: a hall opens from the campus, and a day change keeps the last scene and campus on screen until the new day's scene arrives, so holding that load (`-cominavi-ui-testing-map-phase loading-after-first`) shows the previous day's hall | | |
| M45-map-failed | team, `-cominavi-ui-testing-map-phase failed` | wait `map-retry-button` | none | yes |

### Circle details (32)

Mask `none` unless stated.

| Id | Arguments | Steps | Mask | LS |
|---|---|---|---|---|
| C01-circle-bare-signed-out | circle signed-out 9719 | — | | yes |
| C02-circle-bare-scrolled-title | circle signed-out 2832 (9719's page is too short to scroll its header away) | drag up twice, then on until `circle-detail-header` is under the navigation bar (the title shows only then; more drags at AccessibilityXL and on the unfolded Duo); settle 2 s | | yes |
| C03-circle-links-signed-in | circle signed-in 9732 | — | | yes |
| C04-circle-links-signed-in-end | after C03 | drag up to the end; settle 2 s | | yes |
| C05-circle-in-plan | circle summer-run 9719 | — | | yes |
| C06-circle-in-plan-section | after C05 | drag until `circle-plan-open`; settle 2 s | | yes |
| C07-circle-in-plan-menu | after C05 | wait `circle-in-plan-action`, drag until it, tap it (Remove is disabled: smycke has a bought item) | | yes |
| C08-circle-remove-from-plan-dialog | circle summer-run 9724 (nobody buying, so Remove is enabled) | tap `circle-in-plan-action`, tap "Remove from Plan…", wait "Remove from Plan" | | |
| C09-circle-favorite-settings | circle team 9720 | wait `circle-plan-open` (the plan section arrives late, above), drag until `circle-user-plan-section`; settle 2 s | | yes |
| C10-circle-favorite-note-focused | after C09 | scroll `circle-private-note` into view, tap it, type `memo` | +kbd | yes |
| C11-circle-favorite-custom-label | circle team 9720, `-cominavi.favorite-color-labels.v1 '{ 1 = "Must buy"; }'` | as C09 | | |
| C12-circle-plan-unavailable | circle team 9723 +enrich | — | | yes |
| C13-circle-combined-ab | circle team 57 | — | | yes |
| C14-circle-long-name | circle signed-in 3608 | — | | yes |
| C15-circle-long-pen-name | circle signed-in 14921, `-cominavi-ui-testing-day 2` | — | | yes |
| C16-circle-long-description | circle signed-in 2832 | drag until `circle-data-sources-button`; settle 2 s | | yes |
| C17-circle-no-links | circle signed-in 19 | — | | |
| C18-circle-shinagaki | circle signed-in 9721 +enrich | drag until `shinagaki-media-gallery` (the first post's photos); settle 2 s | | yes |
| C19-circle-shinagaki-expanded | after C18 | drag until the first `shinagaki-post-expand-*`, tap it, drag until it ("Show less") again; settle 2 s | | yes |
| C20-circle-shinagaki-gallery-page-2 | after C18 | flick left in `shinagaki-media-gallery` (a slow drag snaps back); settle 2 s | | |
| C21-circle-confidence-sheet | after C18 | drag until the first `shinagaki-confidence-indicator-*` (already in view except on the unfolded Duo), tap it, wait `shinagaki-confidence-sheet` | | yes |
| C22-circle-shinagaki-lightbox | after C18 | tap the first `shinagaki-image-preview-*`, wait `shinagaki-lightbox` | | yes |
| C23-circle-cover-lightbox | after C03 | tap `circle-cover-lightbox-button`, wait `shinagaki-lightbox` | | |
| C24-circle-tags | circle signed-in 9732 +enrich | drag until `circle-tags-section`; when it is taller than the screen (AccessibilityXL), drag its top up to the navigation bar; settle 2 s | | yes |
| C25-circle-withdrawn | circle signed-in 9728 +enrich | drag until `circle-withdrawal-notice`; settle 2 s | | yes |
| C26-circle-data-sources-medium | circle signed-in 9721 +enrich | drag until `circle-data-sources-button`, tap it, wait `circle-data-sources-sheet` | | yes |
| C27-circle-data-sources-large | after C26 | drag the sheet's top edge to the top | | |
| C28-circle-sign-in-sheet | after C01 | tap `circle-shared-plan-action`, wait `sign-in-logo` | | |
| C29-circle-from-plan | plans | tap `circle:19016572`, `shared-plan-circle-page`; wait `circle-detail-screen` | | |
| C30-circle-location-copied | after C03 | tap `circle-location-copy-button`; settle 0.3 s, cap 1.5 s (the checkmark fades in for 0.35 s and reverts after 2 s) | | |
| C31-circle-loading | circle signed-in 9732, `-cominavi-ui-testing-circle-load hold` | — ; the spinner never settles, so the shot is taken at a 3 s cap (`settled: false`) | | |
| C32-circle-cut-failed | circle signed-in 9732, `-cominavi-ui-testing-circle-load fail-image` | — | | |
| C33-circle-item-list | after C18 | drag until `shinagaki-items-note-182000000000000001` (the end of the first post's items); settle 2 s | | yes |
| C34-circle-item-list-folded | after C18 | drag until `shinagaki-items-note-182000000000000002` (thirty items, eight shown); settle 2 s | | yes |
| C35-circle-item-list-unfolded | after C34 | tap `shinagaki-items-expand-*`, drag until it ("Show less") again; settle 2 s | | yes |
| C36-circle-attendance-post | circle signed-in 9743 +enrich | drag until `circle-attendance-post-link`; settle 2 s | | yes |

## Adding or changing a state

Edit the state file of its screen. `BaselineDeclarationTests` (it runs in
UISmoke) checks that every id is unique and well formed and that every
`.after` names a declared state. Shoot the new state alone with
`--states <id>` and look at the PNG before comparing anything with it.
