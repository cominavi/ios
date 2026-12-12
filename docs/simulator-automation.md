# Simulator automation with AXe and idb

Last verified on 2026-12-05 on `mbp-m5` with Xcode 27.2, AXe 2.1.1
(`/opt/homebrew/bin/axe`) and an iPhone 17 Pro simulator. The iPhone Duo
findings below date from 2026-11-09, with AXe 1.8.0 and idb built from
`facebook/idb` main at `291575b`.

To reach a screen with data, without an account or a server, start the app in
a Debug scenario: see [agent-debugging.md](agent-debugging.md).

`Scripts/sim/cominavi-sim` wraps `xcodebuild`, `simctl`, AXe and idb for the
Debug app. It uses the simulator named exactly `iPhone 17 Pro` on the newest
installed runtime. Set `COMINAVI_SIM_UDID` for another simulator, for example
the iOS 27.1 iPhone Duo `20F70A8B-0A22-4DC4-BA74-7004FF713400`. Screenshots go
to `build/sim-shots/` (ignored by Git), or to `COMINAVI_SIM_SHOTS`.

The two tools split the work:

| Job | iPhone Duo | Other iPhones and iPads |
|---|---|---|
| Accessibility tree (`ui`, `wait`) | AXe | AXe |
| Input (`tap*`, `type`, `swipe`, `home`) | idb | AXe |
| Hinge and posture (`hinge`) | idb | n/a |
| Screenshots (`shot`) | idb (follows the active display) | `simctl` |

Two more commands sit on top of this. `doctor` reports which input backend
actually reaches the app on a device. `driver` runs a long-lived XCUITest that
works as a third input path wherever XCUITest works. See the sections below.

The script picks idb automatically for an iPhone Duo device type. Set
`COMINAVI_SIM_INPUT=axe` or `COMINAVI_SIM_INPUT=idb` to override.
`cominavi-sim backend` prints the choice.

## Build the app

```sh
xcodebuild \
  -project ComiNavi.xcodeproj \
  -scheme ComiNavi \
  -configuration Debug \
  -destination 'platform=iOS Simulator,id=<udid>' \
  -derivedDataPath build/SimDerivedData \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGN_IDENTITY=- \
  build
```

`Scripts/sim/cominavi-sim build` runs the same command. Xcode 27.2 needs no
source changes. A clean build takes about two minutes on the M5. Without
`-skipPackagePluginValidation`, a non-interactive build fails at "Validate
plug-in OpenAPIGenerator", because nobody is there to approve the
swift-openapi-generator build plugin.

## Install idb (needed for the Duo)

The Homebrew idb release does not have the Duo display and hinge support yet,
so build idb from source. Its prerequisites are `brew install xcodegen protobuf`
and Python 3.10 or later.

```sh
git clone https://github.com/facebook/idb.git ~/src/idb
cd ~/src/idb && ./build.sh build            # writes Build/Distribution/idb_companion
python3 -m venv ~/src/idb-venv
FB_IDB_VERSION="0.0.0.dev0+$(git rev-parse --short HEAD)" ~/src/idb-venv/bin/pip install .
```

The script expects `~/src/idb-venv/bin/idb` and
`~/src/idb/Build/Distribution/idb_companion`. Override them with `IDB` and
`IDB_COMPANION`. It passes `--companion-path`, so the client starts and reuses a
local companion by itself. You do not need to run `idb connect`.

## Playbook

```sh
S=Scripts/sim/cominavi-sim
$S boot                                   # boot + wait until AXe can attach
$S install                                # install build/SimDerivedData/.../ComiNavi.app
$S launch -cominavi-demo-data             # relaunch on the C104 demo catalog (bundled, offline)
$S scenario team plans                    # relaunch signed in with plans and friends (agent-debugging.md)
$S step                                   # play the next scripted friend edit (-cominavi-scenario-peers step)
$S logs 5                                 # the app's log lines of the last 5 minutes
$S wait 'id=global-event-day-banner' 30   # poll the AX tree until the shell is up
$S ui                                     # flattened AX tree: type, label, value, id, frame, center
$S tap-label Explore                      # tap by accessibility label
$S wait 'RadioButton "Explore" value=1'   # confirm the tap landed
$S tap-id map-search-button               # tap by accessibility identifier
$S tap 201 104                            # tap at point coordinates (from `ui` centers)
$S type 'touhou'                          # type into the focused field (US keyboard)
$S swipe 190 550 190 200 0.4              # scroll content up
$S pinch 0.5 201 500                      # two-finger pinch at a point; below 1 zooms out (AXe)
$S hinge                                  # Duo: read the hinge angle
$S hinge 180                              # Duo: unfold (inner display, landscape)
$S hinge 0                                # Duo: fold (cover display)
$S shot explore-search                    # build/sim-shots/explore-search.png
$S appearance dark
```

`ui` prints one line per labelled or interactive element, with a
`center=(x,y)` you can pass to `tap`. Coordinates are points on the active
display. Prefer `tap-id` or `tap-label` over raw coordinates, and confirm every
step with `wait` instead of a fixed sleep.

Launch arguments reach screens without any input. See
`ComiNavi/EntryView.swift` and the `-cominavi-ui-testing-*` flags:

```sh
$S launch -cominavi-demo-data -cominavi-ui-testing-initial-tab explore   # map|explore|plans|profile
$S launch -cominavi-ui-testing-show-sign-in
```

The selected tab persists between launches, so pass `initial-tab` when a flow
depends on the starting tab.

## Signed-in runs without OAuth (`-cominavi-test-session`)

Debug builds can sign in through the service's test identity provider
(`POST /api/v2/auth/test/session`, server `docs/staging.md`). It exists only on
staging and local dev servers, so no Circle.ms, Google or Apple account is
needed and production is never touched.

```sh
ORIGIN=http://127.0.0.1:4380                       # local `pnpm dev`, or https://staging.cominavi.net
export SIMCTL_CHILD_COMINAVI_TEST_IDENTITY_SECRET=... # the server's COMINAVI_TEST_IDENTITY_SECRET
$S launch -cominavi-service-origin "$ORIGIN" -cominavi-test-session agent-1 \
  -cominavi-ui-testing-initial-tab profile
$S wait "Test agent-1" 60
```

- The label (`^[a-z0-9][a-z0-9-]{0,63}$`) names one stable test user on that
  service. Reuse it to come back to the same account and data. Use a new one
  for a clean account.
- The app signs in at launch, before the profile loads, and installs the
  session through the same protected Keychain path as every provider. The
  session lives in that origin's storage namespace, so it never mixes with
  production data. Each launch with the flag mints a fresh session for the
  label.
- Allowed only when the service origin is loopback, a `*.test` host or
  `staging.cominavi.net`. A missing secret, a bad label, or any other origin
  (production included) stops the app at launch. A service error, such as a
  wrong secret, is printed to the console and the app stays signed out.
- The secret comes only from the `COMINAVI_TEST_IDENTITY_SECRET` environment
  variable, never from a launch argument. With `simctl`, use the
  `SIMCTL_CHILD_` prefix. Never commit or print it. The code is compiled out
  of Staging, TestFlight and App Store builds (`#if DEBUG`).

UI tests use `XCUIApplication.configureTestSession(label:)` from
`ComiNaviUITests/XCUIApplication+TestSession.swift`. It reads the origin and
secret from the test runner's environment and skips the test when either one
is missing:

```sh
TEST_RUNNER_COMINAVI_TEST_SERVICE_ORIGIN=http://127.0.0.1:4380 \
TEST_RUNNER_COMINAVI_TEST_IDENTITY_SECRET=... \
xcodebuild test -project ComiNavi.xcodeproj -scheme ComiNavi \
  -destination 'platform=iOS Simulator,id=<udid>' \
  -skipPackagePluginValidation -skipMacroValidation \
  -only-testing:ComiNaviUITests/ComiNaviTestSessionUITests
```

## Check which input reaches the app

```sh
Scripts/sim/cominavi-sim doctor
```

`doctor` relaunches the app on the demo catalog's Map tab once per backend,
taps the Explore tab through that backend, and reads AXe's accessibility tree
to see whether the tab changed. It probes AXe (physical taps), idb when it is
installed, and the XCUITest driver when it is running. Expect this on the
iPhone Duo:

```text
Input backends on 5F344A77-930C-4EBE-B327-F7BD70F9959B:
  axe: reports success but the app never receives the tap
  idb: reaches the app
  driver: reaches the app
Selected by tap/type/swipe: idb
```

A backend marked `unknown` could not be judged. Either AXe read an empty tree
(it sometimes does on a freshly booted simulator), or the Map tab did not
appear within 60 s, for example while a fresh install opens the catalog. Run
`doctor` again after `ui` shows the app. `doctor` exits 1 when no backend
reaches the app.

## XCUITest driver

The driver is a long-lived XCUITest (`ComiNaviUITests/AgentDriverTests`) that
takes one command at a time. It works wherever XCUITest works, needs no idb,
and it reads the accessibility tree through XCUITest rather than AXe. Its
`tree` output has the same line format as `ui`. Use it when idb is not
installed, when AXe input does not land, or when a step needs XCUITest-only
abilities: opening URLs without the SpringBoard confirmation, tapping system
alerts, or typing with keyboard-focus checks.

```sh
S=Scripts/sim/cominavi-sim
$S driver build                                 # app + UI tests, once per source change
$S driver start                                 # starts the runner (30-60 s), returns when ready
D="$S driver cmd"
$D launch -cominavi-demo-data -cominavi-ui-testing-initial-tab map
$D wait --timeout 60 id global-event-day-banner # the first query after a fresh install can take ~60 s
$D tap label Explore
$D tap id explore-gallery-circle-9719
$D tap id circle-favorite-action
$D tree                                         # flattened tree, same format as `ui`
$D shot "$PWD/build/sim-shots/circle.png"       # absolute host path
$D url cominavi://auth/google                   # opens through the app, no "Open in" sheet
$D alert                                        # list app and SpringBoard alerts
$D alert-tap Cancel
$D tap id shared-plan-join-link-field
$D type 'https://cominavi.net/join/...'
$D key return
$S driver stop
```

Each `driver cmd` prints the result on stdout and `ok <ms>` or `error <ms>` on
stderr. It exits 0 on success, 1 on a command error, 2 on a timeout
(`COMINAVI_SIM_DRIVER_TIMEOUT`, default 90 s) and 3 when the driver is not
running. A failed command never ends the driver: XCTest failures raised while a
command runs become that command's error. Other XCTest issues, such as the
app's SwiftUI runtime warnings, are printed as `warning:` lines on stderr and
do not fail the command.

Commands:

| Command | Effect |
|---|---|
| `launch [args...]` | Relaunch with `simctl` (adds `-cominavi-ui-testing-hide-debugger` and English), then `attach` |
| `attach [args...]` | Point the driver at the running app. If XCUITest cannot see it (seen on the first launch after `driver start`), relaunch through XCUITest with `args` |
| `xcui-launch [args...]` | Relaunch through `XCUIApplication.launch()` (slower; waits for the app to idle) |
| `activate`, `terminate`, `state` | App lifecycle |
| `url <url>` | `XCUIApplication.open`: deep links without the SpringBoard sheet |
| `tap id\|prefix\|label\|text <value>` | Tap the first matching element (`prefix` matches the start of an identifier, `text` a label substring) |
| `tap-point <x> <y>`, `long-press <selector>` | Point tap; one-second press |
| `type <text>`, `key return\|delete\|escape\|tab` | Keyboard input; fails unless a field has keyboard focus |
| `swipe up\|down\|left\|right` | Drag across the middle of the app |
| `touches <host path>` | Several fingers from a JSON file, `{"fingers": [[[seconds, x, y], ...], ...]}`: each finger goes down at its first sample, moves through the others and lifts at its last, so one finger can lift while another moves on |
| `wait [--timeout s] <selector>`, `gone [--timeout s] <selector>` | Poll until an element appears or disappears (default 10 s) |
| `tree [--all]` | Flattened accessibility tree |
| `shot <host path>` | PNG screenshot of the app |
| `alert`, `alert-tap <label>` | List or answer app and SpringBoard alerts |
| `orientation portrait\|left\|right`, `home` | Device controls |
| `pinch <id> <scale> <velocity>` | XCUITest pinch on the element with that identifier; the velocity (scale per second) is negative when the scale is below 1. A zoom-out starts with the fingers near the element's edges, so pick an element clear of the tab bar |
| `ping`, `stop` | Health check; end the driver |

The driver resolves an element from one accessibility snapshot and taps its
center by coordinate. It never waits for the app to idle. Element queries that
do wait for idle took about 30 s each on circle detail and the join sheet,
because the map keeps rendering. Through the driver those steps take under a
second. Typical latencies on the M5 Duo: `ping` and `shot` 0.1-0.3 s, `tree` 0.2 s,
taps 0.5-1.3 s, `type` about 1.5 s for a long URL. `url` takes about 6 s and opening
the Circle.ms sheet about 5 s.

The driver keeps its files in `build/sim-driver/<udid>/`: the command queue,
`xcodebuild.log` and the PID files. One driver serves one simulator. Sessions
that use different simulators do not interfere.

## Findings

### Xcode 27 drops AXe's default tap style

AXe's default `--tap-style automatic` uses its `simulator` (`tapAt`) path for
most elements. On Xcode 27.2 that path reports success, but the app never
receives the tap. `--tap-style physical` and `axe touch --down --up` both work,
so the script always passes `--tap-style physical` to AXe. `type`, `swipe` and
`key` work as they are.

### iPhone Duo

The Duo simulator lists five screens in `simctl io <udid> enumerate`. Two of
them matter:

| Hinge | Active screen | Points | App layout |
|---|---|---|---|
| 0° (folded, the boot state) | 1, `LCD` | 466 × 678 | Portrait, with a vertical tab bar on the right edge |
| 90° and 180° | 3, `LCD-1` | 669 × 951 screen, 951 × 669 app | Landscape, with a vertical tab bar on the right edge |

- **Input:** idb taps, accessibility presses (`tap-label`, `tap-id`), text,
  swipes and buttons all reach the app in both postures. AXe input does not
  reach the Duo in either posture. That covers both tap styles, `touch`, and
  scaled coordinates. AXe 1.8.0 sends digitizer events without a display target,
  while idb routes them to the active display. The iOS 27.2 Duo runtime
  (`iOS-27-2-iPhone19-4`) behaves the same way as iOS 27.1.
- **Accessibility tree:** `axe describe-ui` works in both postures. Its frames
  are in the active display's points, so they match idb's coordinates. On the
  home screen, SpringBoard reports elements for both screens mixed together.
- **Screenshots:** `idb screenshot` captures the active display, so the script
  uses it on the Duo. `axe screenshot` always captures screen 3, which is black
  while folded. Once unfolded, `simctl io … screenshot --display=N` returned
  black frames for both screens. Set `COMINAVI_SIM_DISPLAY` only to force a
  particular `simctl` display.
- **Posture:** `idb hinge <0–180>` sends the hinge slider report. Do not use
  `simctl io … screenConfig power on|off` to switch displays. It does not change
  the active display, and it leaves SpringBoard spinning on a black screen until
  the simulator is shut down and booted again.
- **App accessibility:** on the Duo's cover display, the Explore search field
  has no accessibility label. It exposes only its placeholder as a value. The
  same field on the iPhone 18 Pro is labelled "Search circles, creators, tags".

XCUITest also drives the Duo. The 2026-09 audit ran its UI tests there; see
`docs/audits/iphone-duo/README.md`.

Unfolded, XCUITest sees two screens. `XCUIScreen.main` is still the black
cover display, and `XCUIApplication.screenshot()` returns a black frame;
`XCUIScreen.screens[1].screenshot()` shows the inner display. The app's
`frame` reads 669 × 951 (portrait) while its window and every element frame
are 951 × 669 (landscape), and a coordinate offset from the app never reaches
it: offset from `app.windows.firstMatch` instead, or tap the element itself.
The screenshot baseline shoots that screen and offsets from the window
(`docs/uikit-baseline.md`).
