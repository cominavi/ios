# The layout guard

The layout guard finds, without a person, the defects that the owner pointed
out by hand on screenshots (cominavi/cominavi#110): a floating thing that
covers text, text cut off or outside the screen, a raw placeholder, an
English string in another language. It visits every state of the screenshot
baseline (`ComiNaviUITests/Baseline`, docs/uikit-baseline.md) and its own
cases (`ComiNaviUITests/Guard/LayoutGuardStates.swift`), in every language,
and checks one accessibility snapshot of each.

## Run it

```sh
COMINAVI_SIM_UDID=<your simulator> Scripts/guard                 # every state, five languages
COMINAVI_SIM_UDID=<udid> Scripts/guard --states C14,M22 --languages ja
COMINAVI_SIM_UDID=<udid> Scripts/guard --appearance dark --content-size AccessibilityXXXL
```

The script builds once into `build/GuardDerivedData`, boots the simulator,
runs `LayoutGuardUITests` with test timeouts off, prints each finding, and
shuts the simulator down. Each state leaves three files in
`<out>/<device>/<lang>-<appearance>[-<size>]/`:

- `<state>.png`: what the screen looked like.
- `<state>.guard.json`: the findings, the excused findings, the safe area.
- `<state>.tree.json`: the accessibility tree the rules read, as `AuditNode`.

The default `<out>` is `build/guard/<sha>` next to the main checkout, never
inside the repository: the screenshots show catalog artwork.

CI has no simulator. Run the guard locally before a pull request that changes
how a screen looks. `LayoutAuditTests` (in UISmoke) checks the rules on small
trees without the app.

## The rules

`ComiNaviUITests/Guard/LayoutAudit.swift`. Each rule has tests in
`LayoutAuditTests`, with a tree it must flag and a tree it must leave alone.

| Rule | Fails on | Leaves alone |
| --- | --- | --- |
| `overlap` | Two text or control elements whose frames overlap by 3 pt or more on each side, where neither is the ancestor of the other. The keyboard over a control that does not scroll. | One element that contains the other in the same scrolling context (a row button over the row's texts). Scrolling content under a navigation bar, tab bar or toolbar. |
| `off-window` | Text or a control that does not scroll and reaches past the window. | Scrolling content, which runs off the edge on purpose. |
| `unsafe-area` | Text or a control that does not scroll and lies above or below the safe area: under the status bar, the Dynamic Island or the home indicator. | Bars, which the system places. |
| `truncated` | A visible `UILabel` whose text needs more room than it has (the app's layout probe), or text that XCUITest's clipped-text audit reports (SwiftUI `Text`). | A label that shrinks its font to fit. |
| `raw-key` | A format placeholder such as `%@` or `%lld` on screen. | `100% done`. |
| `untranslated` | In ja, ko, zh-Hans or zh-Hant, a text (or a `, `-separated part of an accessibility label) that is an English catalog string with another value in that language's catalog. | Strings whose translation keeps the English, such as `Circle.ms`. |

The app's layout probe (`-cominavi-ui-testing-layout-probe`, Debug only,
`ComiNavi/Debug/UITesting/LayoutProbeForUITesting.swift`) is one
accessibility element in its own 1 pt window: its frame is the safe area, and
its value lists the visible `UILabel`s that do not fit. The guard passes the
flag on every launch.

## When the guard flags something

1. Look at `<state>.png`. When the screen is wrong, fix the screen.
2. When the screen is meant to look that way, add an entry to
   `LayoutGuardAllowlist.swift`: the rule, the states, the element (and the
   other element of an overlap) as narrowly as they can be named, and why.
3. When a rule is wrong for a whole kind of element, change the rule and add
   a `LayoutAuditTests` case for that kind.

## When a person finds a defect the guard missed

Every defect that a person had to point out becomes a case the guard catches,
in the same pull request as its fix:

1. Make sure a state reaches the screen: a baseline state, or a `G` state in
   `LayoutGuardStates.swift` for a screen the baseline does not reach.
2. Run the guard on that state before the fix. When it does not flag the
   defect, extend a rule until it does, and add a `LayoutAuditTests` case
   that builds the defect's tree by hand.
3. After the fix, run the guard on the state in every language.
