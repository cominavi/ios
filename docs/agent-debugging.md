# Debugging the app as an agent

A Debug build can start in a *scenario*: the real app, signed in as Mika,
against in-process fakes of the ComiNavi service. Every screen, store, sync
session and Automerge document is the real one. Only the network is fake, so a
scenario runs offline and shows the same data on every launch. Use it to reach
a screen, check a change, take screenshots, or reproduce a bug without an
account, a server, or real user data.

Verified on 2026-12-05 with Xcode 27.2, AXe 2.1.1, and an iPhone 17 Pro
simulator on iOS 27.

The tools themselves (`Scripts/sim/cominavi-sim`, AXe, idb, and the XCUITest
driver) are described in [simulator-automation.md](simulator-automation.md).

## Start

```sh
S=Scripts/sim/cominavi-sim      # simulator: "iPhone 17 Pro" unless COMINAVI_SIM_UDID is set
$S build && $S install
$S scenario team                # relaunch in the team scenario on Shared Plans, wait until it is up
$S ui                           # what is on screen: type, label, value, id, frame, center
$S tap-id lens:all              # tap by accessibility identifier
$S shot day-1-west              # build/sim-shots/day-1-west.png
```

`scenario <name> [tab] [app args...]` terminates the app and launches it with
`-cominavi-scenario <name>`, English, a hidden debugger, and the tab (`map`,
`explore`, `plans` or `profile`; default `plans`). It returns when the tab
bar is up, and for `map` and `explore` when the catalog has opened. Set
`COMINAVI_SIM_LANGUAGE` to `ja`, `ko`, `zh-Hans` or `zh-Hant` to launch in
that language instead.

## Scenarios

| Name | What is there | Use it for |
| --- | --- | --- |
| `signed-out` | The demo catalog without an account. | The signed-out Profile and other signed-out screens, such as Plan with Friends on a circle page. |
| `signed-in` | Mika with a generated avatar, signed in with Google only, and no plans. | Empty states, creating a plan, Profile, Account, a Circle.ms account that is not linked. |
| `team` | Mika and five friends, three plans (one archived), ten notifications with a conflict, and a stored Find Circles from X result with 12 circles. Mika is linked to Circle.ms, Google and Apple (hidden email). Friends do not edit unless asked (`-cominavi-scenario-peers step`). | Plan editor, circle purchases, conflicts, notifications, members, Profile, Circle.ms. |
| `team-live` | `team`, with one friend edit every 8 s. | Live sync, notification arrival, layout under changing data. |
| `invite` | `team`, plus an invitation to a fourth plan that opens at launch. | The invitation sheet and joining. |
| `x-import` | `signed-in`, with a working Find Circles from X. | Find Circles from X: the form, progress, review and result. |
| `summer-run` | Mika and five friends in one plan, Summer Run, with Day 1 and Day 2 circles, every item status and every kind of decision. Friends edit only when asked. | Shared Plans board, item statuses, decisions, notes, people. |
| `summer-run-no-lease` | `summer-run` on a device that has never connected to the plan: the sync socket is refused and editing is disabled. | The disabled-editing state (design §8.1). |
| `summer-run-unsent` | `summer-run` where the server refuses the first sync frame as an invalid change (`SP-SC-001`); later sessions sync normally. | The "Some changes didn't reach your friends" notice and Changes Not Shared (design §5.19): Try Again clears it. |

These launch arguments change a scenario for Profile work:

- `-cominavi-scenario-profile offline` makes every name and photo change
  fail as if the iPhone were offline, so changes wait in the outbox and the
  account row says "Will update when you're online". Needs Your Attention
  does not list a change that only waits for a connection, and the Profile
  tab has no badge for it.
- `-cominavi-scenario-circlems refused` makes every copy to Circle.ms fail
  with `provider_credential_unavailable`, as the service answers when
  Circle.ms refuses the connection it keeps. The Circle.ms page then says
  "Couldn't connect to Circle.ms" and offers Sign In Again under Copy Now.
  `sign-in` makes every copy fail as when Circle.ms asks to sign in again
  (`circlems_reauthorization_required`, 401, a code the service does not
  send yet; profile-v2 §7): the page says "Sign in to
  Circle.ms again", Sign In Again is its one action, copying pauses, and
  Needs Your Attention lists it. `offline` makes every copy fail without a
  connection: "The last copy didn't finish". Turn on Copy Automatically or
  tap Copy Now to reach these states.
- `-cominavi-scenario-plans slow` makes every Shared Plans request take
  3 s instead of 120 ms, so loading states stay on screen long enough to
  see, for example "Checking your plans…" in Delete Account.
- `-cominavi-scenario-plans offline` makes every Shared Plans request fail
  as if the iPhone were offline, so screens show what they say when the plan
  list can't be fetched, for example Delete Account's "Your plans couldn't
  be checked just now."
- `-cominavi-scenario-plans left-day-2` (with `team`) leaves Day 2 Sweets
  out of the plan list, as after its owner removed Mika. The Inbox still
  has its two rows: a tap on one shows "You can no longer open this plan".
- `-cominavi-scenario-join full|removed|stopped|offline` (with the `invite`
  scenario) decides what Join does after the sheet has shown the plan: the
  plan is full, the owner removed Mika, the link was stopped, or the request
  never reaches the service ("You join the plan when you're back online").
- `-cominavi-notifications authorized|denied|not-determined` makes
  Notification Settings report that system permission instead of asking the
  simulator.

This launch argument holds the Map and Explore tabs on the catalog's
loading or failure surface instead of opening the demo catalog:

- `-cominavi-scenario-catalog opening|downloading|failed|failed-download|late`.
  The catalog lists C108, C107 and C106, so Choose another Comiket shows,
  and every Comiket holds the same state. `opening` stays on "Opening
  catalog…" with a spinner. `downloading` stays on "Downloading catalog…"
  at 37.5 % of the image database. `failed` shows "Catalog unavailable"
  with "The catalog download was incomplete. Please try again." and Try
  Again, as for demo data. `failed-download` is the busiest error layout:
  the same failure in the ComiNavi catalog mode, so Download Again, the
  longer "Start a fresh download…" advice and, because that mode has an
  account, Log Out & Reset. Try Again and Download Again fail again. Shared
  Plans and Profile work as usual. `late` holds nothing: the demo catalog
  opens after 4 seconds, so Shared Plans is on screen before any catalog
  exists, as on a cold launch on that tab.

```sh
$S scenario signed-in explore -cominavi-scenario-catalog opening
```

With this argument, `scenario … map` and `scenario … explore` return when
the surface (`catalog-status-surface` or `catalog-error-surface`) is up.

This launch argument replaces the demo catalog with invented circles, for
App Store screenshots:

- `-cominavi-scenario-fictional-catalog <absolute directory>`. The Map and
  Explore tabs open the C104 databases in that directory instead of the
  bundled ones. `Scripts/appstore/make-fictional-catalog.py` writes them:
  the same spaces, genres and days, but every circle name, pen name,
  description and link is invented, franchise genre labels are generic, and
  every cut is a generated card. The scenario plans also get Japanese names
  and notes (「1日目 西ホール」, 「夏コミ巡回」). The simulator reads the
  directory from the Mac. A missing directory or manifest stops the app. The
  output stays out of Git.

```sh
uv run --with pillow python3 Scripts/appstore/make-fictional-catalog.py \
  --source ComiNavi/Resources/DemoCatalogs/C104 --out "$PWD/build/fictional-catalog"
COMINAVI_SIM_LANGUAGE=ja $S scenario team explore \
  -cominavi-scenario-fictional-catalog "$PWD/build/fictional-catalog"
```

Sign out and Delete Account work in every signed-in scenario: the fake
service ends the session after a short wait, and Profile shows the
signed-out state until the app is relaunched.

The data:

- **People.** Mika is you. Aoi, Ren, Hina and Sora have generated gradient
  avatars with an initial. Yuki has no avatar, so the placeholder shows.
- **Day 1 West** (8 circles). Requested 12, assigned 9, bought 5, ¥16,400 in
  all. smycke has three requesters. Aoi and Sora recorded different purchase
  counts for Credens Credit, so the plan has one conflict.
- **Day 2 Sweets** (4 circles, Aoi, Mika and Yuki). **C104 trial** is
  archived. **Day 2 Kabe** (3 circles) exists only in `invite`, behind the
  invitation token `scnInvite01A`.
- **Find Circles from X.** 40 followed accounts, 12 of them C104 circles in the demo
  catalog. `x-import` streams three pages 900 ms apart.
- **Summer Run** (`summer-run`; `ComiNavi/Debug/Scenario/ScenarioSummerRunSeed.swift`).
  Eight Day 1 West circles and four Day 2 East circles. Each item shows one
  status of design §3.3: Ren and Sora both took Aoi's 色紙 at sakuraDream
  (over-claimed); Aoi and Sora both recorded Yuki's 新刊 at credensCredit
  (double-bought); noukouchi is sold out as a whole; 既刊セット at purinNoFuta
  sold out after 1 of 2; Mika bought both アクスタ at gloomySunday; smycke's
  新刊セット needs a buyer for Ren; Kai took Sora's グッズセット at
  gloomySunday and then left the plan; Hina and Yuki added yanadaCyberspace
  at the same time, so it is a circle added twice. Kai is a former member.

Each launch starts from the same state. Mika's stored data is wiped at
launch, plan changes live in memory, and profile edits (name, picture) last
until the app quits.

## What a scenario changes

- It implies `-cominavi-demo-data`: the C104 demo catalog is read from the app
  bundle, offline. The Demo chip is hidden so screenshots show the product.
- The service origin is `https://scenario.cominavi.test`, a reserved `.test`
  name that cannot resolve, and the scenario has its own storage namespace
  (`scenario-<name>`). Scenario data never mixes with real accounts.
- `CominaviServiceClient.shared` refuses every request and logs
  `Refused <method> <url>`. A feature that is not faked therefore fails
  visibly; it never reaches production.
- A name the app does not know stops the app at launch, on purpose, so a typo
  never silently opens a real account.

Scenarios are compiled only into Debug (`ComiNavi/Debug/Scenario/`). The
Release builds keep only `ScenarioLaunch`, whose flags are always false there.

## Friends' edits

Friends follow a script of ten edits to Day 1 West: Yuki asks for a set at
smycke, Aoi takes Ren's request and buys Mika's, Sora marks a circle sold out,
Ren adds a circle, and so on. Edit 9 is two friends changing the same quantity
at once, which makes a second conflict. In `summer-run` the script has nine
edits to Summer Run: Yuki adds アクキー at smycke (a new row at the top of
Day 1), Aoi takes and buys Ren's set, Sora buys Hina's, Hina says Me Too, Ren
finishes Hina's goods, Yuki marks 既刊セット sold out, and a note. Each friend
edits through their own Automerge replica, so edits reach the app through the
real sync session and the real notification feed.

```sh
$S scenario team plans -cominavi-scenario-peers step
$S shot before
$S step                       # play the next edit (Darwin notification net.cominavi.scenario.step)
$S shot after
```

`team-live` plays the same script by itself, one edit every 8 s.

An edit reaches the screen only while the plan's sync session is open. The
Shared Plans tab keeps its selected plan's session open while the tab is on
screen, whichever plan screen is pushed, and on the event's days the app keeps
it open on every tab. Check `logs` for `Sync session opened`.

## Event days

Some things happen only on the event's days: the plan keeps syncing on every
tab, the plan opens at "Today", and the next-circle accessory shows (design
§5.5, §9.5). The scenarios' catalog is C104, 11 and 12 August 2024. Add
`-cominavi-scenario-date` to move the app's idea of now to a moment in venue
time (Asia/Tokyo); the clock runs on from there. Times on events and marks
stay real.

```sh
$S scenario summer-run plans -cominavi-scenario-date 2024-08-11T10:30   # Day 1, mid-morning
```

To pass midnight or 05:00 without a wait, move the running app's clock one hour
ahead. The app must be in the foreground:

```sh
xcrun simctl spawn <udid> notifyutil -p net.cominavi.scenario.clock.hour
```

`EventClock` (`ComiNavi/Configuration/EventClock.swift`) reads it, in Debug
builds only.

## Venue map

The interactive map draws the venue from our vector base map
(`docs/design/map-vector.md`, cominavi/cominavi#79). The official raster
artwork is gone from the map; only the Printable Map still draws it. The map
places a Comiket's tables with its bundled registration
(`registration-c<N>.json`). A catalog whose Comiket has none shows "ComiNavi
has no map for Comic Market N".

MapLibre draws the venue under the SpriteKit scene, which draws the hall
badges, the circle overlays and the user's position. The hall badges hide at
zoom 15, where the vector hall names take over, and fade back in below zoom
14.9; their VoiceOver buttons stay.

### Event layer

The map also draws the Comiket's event layer
(cominavi/cominavi#83, `ComiNavi/Features/Map/EventLayer/`): entrances,
waiting areas, routes, event areas and hall purposes, with a fixed line that
dates the official information. The app reads the cached file or the bundled
snapshot (`MapData/EventLayers/comiket-<N>.json`), whichever is newer, and asks
the service again at launch and on each return to the foreground. Only C109
has a layer, so the C104 demo shows nothing unless it borrows C109's:

```sh
$S launch -cominavi-demo-data -cominavi-ui-testing-initial-tab map -cominavi.map.eventLayerComiket 109
```

To try a changed file, run the server locally (`docs/local-service.md`), edit
`src/lib/event-layer/data/comiket-109.json` there, add
`-cominavi-service-origin http://127.0.0.1:4380`, and send the app to the
background and back. An unreachable origin shows the offline first launch: the
bundled snapshot. The store logs under the category `EventLayer`.

## Map states at launch

Debug builds read these arguments to put the Map in one state without
gestures, for the screenshot baseline (`docs/uikit-baseline.md`) and for
looking at a state by hand. Each one is opt-in, and a malformed value stops
the app. They live in `ComiNavi/Debug/UITesting/MapUITestingHooks.swift`.

| Argument | Effect |
| --- | --- |
| `-cominavi-ui-testing-day <n>` | Opens on event day `n` instead of the remembered day, and does not save `n` as the remembered day. |
| `-cominavi-ui-testing-location <lat>,<lon>[,<accuracy m>]` | The location service reports this fix (accuracy 5 m by default), stamped fresh whenever GPS mode starts. An empty field, a latitude outside ±90, a longitude outside ±180 or a negative accuracy stops the app. |
| `-cominavi-ui-testing-heading <degrees>` | The location service reports this compass heading. |
| `-cominavi-ui-testing-location-authorization denied\|restricted\|not-determined\|when-in-use` | The location permission the service reports. Any of these three location arguments replaces Core Location with the simulated service (permission `when-in-use` unless given). |
| `-cominavi-ui-testing-location-mode manual\|gps` | The Map starts in that mode. GPS mode skips the "GPS works best outdoors" alert. |
| `-cominavi-ui-testing-map-open <catalog circle id>` | Opens that circle's sheet as its search result does. A circle on another day first switches the map to that day, and the sheet opens once that day's map is ready. A failed map load opens no sheet. |
| `-cominavi-ui-testing-map-sheet-detent medium\|large` | The detent of that sheet; medium is its usual height. |
| `-cominavi-ui-testing-map-phase loading\|loading-after-first\|failed` | `loading` holds every map load ("Loading campus…"); `loading-after-first` lets the first day's scenes load and holds any other day's ("Loading venue…" after a day change inside a hall); `failed` fails every load ("Map unavailable"). |
| `-cominavi-ui-testing-map-latency <ms>` | Delays the circle sheet's circle read and map search, so "Loading circles…" stays on screen. |
| `-cominavi-ui-testing-map-camera <lat>,<lon>,<zoom>[,<turn>]` | The camera starts there once the campus has loaded, at that zoom as a multiple of the campus limit (12 is table zoom). The hall chip follows it. The optional turn is in degrees from north-up, or `hall`, `hall+90`, `hall+180` or `hall+270` from the hall grid, so that the cuts on the tables can face the reader. A zoom under 1, a coordinate out of range or a turn that is not a number stops the app. |

```sh
$S scenario team map -cominavi-ui-testing-day 1 -cominavi-ui-testing-map-open 9719 -cominavi-ui-testing-map-sheet-detent large
$S scenario team map -cominavi-ui-testing-location 35.63085,139.79740,10 -cominavi-ui-testing-location-authorization when-in-use -cominavi-ui-testing-location-mode gps
```

## Power conditions

The simulator has no Low Power Mode and stays cool. Debug and Staging builds
read two arguments that `AppPowerPolicy` takes as the system's state
(`PowerConditionOverride` in `ComiNavi/Configuration/AppPowerPolicy.swift`):

| Argument | Effect |
| --- | --- |
| `-cominavi.power.lowPowerMode YES` | The app acts as in Low Power Mode: the map's 60 fps cap, no nonessential animation, paused backdrops. |
| `-cominavi.power.thermalState nominal\|fair\|serious\|critical` | The app acts at that thermal state: `serious` pauses the backdrops, `critical` also caps the map at 30 fps. |

Release builds ignore both.

## Logs

```sh
$S logs        # the last 5 minutes of the app's own log lines
$S logs 30
```

The scenario writes these lines (category `scenario`):

| Line | Meaning |
| --- | --- |
| `Scenario team (peers step) at https://scenario.cominavi.test` | The scenario launched. |
| `Sync session opened: plan <id>` / `Sync session closed by the app: plan <id>` | The app started or stopped live sync for a plan. |
| `Pushing to <n> open sync session(s) of plan <id>` | A friend edit is going out. With 0, the screen will not change. |
| `Peer step <i> of <n> applied` / `Peer script finished` | A scripted friend edit ran (10 in `team`, 9 in `summer-run`). |
| `Cancelled by the caller: <request>` | The app cancelled a request, for example the first plan list fetch when the Shared Plans screen restarts its refresh. Normal. |
| `Refused <method> <url>` | The app called a service API that the scenario does not fake. |
| `Sync refused: this scenario's device has never connected` | `summer-run-no-lease` refused the sync socket, as intended. |
| `Sync session refused with invalid_plan_operation` | `summer-run-unsent` refused its first frame, as intended. |
| `Sync session refused with <code>: <reason>` | The app sent a sync frame that the real backend refuses. The fake answers as the backend does, with an error that is never retryable and a closed socket, so the app quarantines the plan instead of reconnecting. A bug. |

## Pinch

```sh
$S scenario team explore
$S pinch 0.5 201 500          # AXe two-finger pinch: scale, then centre x y [radius [duration]]
$S driver cmd pinch explore-gallery-circle-9719 0.5 -1   # XCUITest pinch on an element
```

A scale below 1 zooms out (more gallery columns). `pinch` uses AXe and does
not work on the iPhone Duo; use the driver there. The driver's velocity is
scale per second and must be negative when the scale is below 1. The gallery
exposes its column count as the value of `explore-gallery` (`"2 columns"`).

## Screenshots

- Open and look at every screenshot. A screenshot that shows an error toast,
  a placeholder, a spinner, debug UI, the wrong screen, or real user data is a
  failed screenshot.
- `shot <name>` writes `build/sim-shots/<name>.png`, or into
  `COMINAVI_SIM_SHOTS`.
- On the iPhone 17 Pro a screenshot is 1206 × 2622 pixels for 402 × 874
  points. Divide pixel positions by 3 to get `tap` coordinates.

## Traps

- **Sheets the tree does not show.** AXe has missed sheets before: `ui` kept
  showing the screen under them. When the tree and the screenshot disagree,
  trust the screenshot and tap by coordinates.
- **Profile rows load in two steps.** The Find Circles from X status ("12
  found · Dec 4" / 「12件・12月4日」) and the Inbox count arrive just
  after the root. The rows keep their height, but wait for the value before
  a screenshot, then swipe slowly (`swipe 200 650 200 250 1.0`) and pause a
  second before `tap-id`; a tap during the fling only stops the scroll.
- **Rows under the tab bar.** `tap-id` reports success for a row hidden under
  the floating tab bar, and the tap lands on the bar. Scroll the row up first.
- **The photo picker.** Account's Change Photo → Choose Photo opens the system
  picker, which the tree does not describe. Add a photo with
  `xcrun simctl addmedia <udid> <file>` and tap its thumbnail by coordinates;
  the crop's Choose button is `profile-crop-choose`.
- **Scrolling.** `axe gesture scroll-down --until-id` did not scroll the plan
  editor. Use `swipe 200 650 200 350 0.4` and check `ui` between swipes.
- **An empty field reads as its placeholder.** The Account Name field's
  placeholder is the saved name, and `ui` reports an empty field's
  placeholder as its value: `value="Mika"` can mean the field is empty. Look
  at the screenshot. `driver cmd key delete` deletes as expected; `type`
  types at the cursor and does not replace the text.
- **The keyboard moves sheets.** The Create a plan sheet moves up when the
  keyboard opens. Read positions again after typing.
- **Driver zoom-out on a tall element.** XCUITest starts a zoom-out pinch with
  the fingers near the element's edges. `explore-gallery` runs under the
  floating tab bar, so a zoom-out on it can tap a tab. Pinch a cell instead.
- **The first Find Circles from X progress is late.** The search reads every
  catalog circle and indexes their X links before the first page, so the
  first progress appears after several seconds in a Debug build, and the
  review about 15 s after Find Circles. Wait for `x-search-add`.
- **The first launch after an install is slow.** The map index is built from
  the bundled catalog. `scenario … map` waits up to 180 s.
- **Circle cuts are blank.** The demo image database holds blank cut templates
  (space code only). That is the data, not a loading failure.

## Tests

`ComiNaviTests/ScenarioSharedPlanServerTests` runs a real `SharedPlanStore`
against the fake server: the seeded plans synchronize with no quarantine, a
stepped friend edit arrives through the sync session, an accepted invitation
opens and synchronizes, and a cancelled first refresh reports no error.
`ScenarioSummerRunTests` checks that Summer Run's board has every item status
and decision, and that `summer-run-no-lease` disables editing.

```sh
Scripts/test unit ScenarioSharedPlanServerTests ScenarioSummerRunTests
```

## Where things are

| File | Holds |
| --- | --- |
| `ComiNavi/Debug/Scenario/AppScenario.swift` | Launch arguments, install at launch, the fail-closed client |
| `ComiNavi/Debug/Scenario/ScenarioCast.swift`, `ScenarioSeed.swift` | People, plans, the friend script, X accounts |
| `ComiNavi/Debug/Scenario/ScenarioSharedPlanServer.swift` | The Shared Plan service: REST, sync protocol, notifications, invitations |
| `ComiNavi/Debug/Scenario/ScenarioPeerDirector.swift` | Live and stepped friend edits |
| `ComiNavi/Debug/Scenario/ScenarioProfileService.swift`, `ScenarioAvatars.swift`, `ScenarioAccountService.swift` | Profile, avatars, sign out, account deletion, Circle.ms copying, push device |
| `ComiNavi/Debug/Scenario/ScenarioFollowingImport.swift` | Find Circles from X |
| `ComiNavi/Debug/Scenario/ScenarioCatalogHold.swift` | The held catalog of `-cominavi-scenario-catalog` |
| `ComiNavi/Configuration/ScenarioLaunch.swift` | The flags the rest of the app reads |

To add a scenario, add a case to `AppScenario.Name`, give it data in
`ScenarioSeed.plans(for:)`, and add it to the `scenario` usage in
`Scripts/sim/cominavi-sim` and to the table above.
