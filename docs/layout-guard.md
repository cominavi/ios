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

After a change to a rule or to the allowlist, run the rules again on the
trees of an earlier run, without a simulator:

```sh
Scripts/guard-replay ~/repos/cominavi/build/guard/<sha>
```

It prints every finding that remains, in seconds. XCUITest's clipped-text
audit needs the app and is not replayed.

## The rules

`ComiNaviUITests/Guard/LayoutAudit.swift`. Each rule has tests in
`LayoutAuditTests`, with a tree it must flag and a tree it must leave alone.

| Rule | Fails on | Leaves alone |
| --- | --- | --- |
| `overlap` | Two text or control elements whose frames overlap by 3 pt or more on each side, where neither is the ancestor of the other: a card over a row, a toast over a button of a bar, a control under another. At a state scrolled to its end (`-end`), content that stays under fixed chrome at the bottom. Two marks on the map whose drawn icons collide (a mark's element is its 44 pt tap area; the icon is the 20 pt at its center). Content of a list cell counts only inside its cell (XCUITest keeps a stale frame for the content of a row scrolled out of view). Two marks at one point are one drawn mark (g5: two features of one entrance), not a collision. The keyboard (with its suggestion bar) over a field. | One element that contains the other in the same scrolling context (a row button over the row's texts). Content that scrolls, under anything that does not scroll with it: a bar, a toast, a floating button, a pinned header with its own scroll view. A list's section header pinned to its top, over the rows that scroll under it (a cell of its own, or a header view of the table). The map's marks and areas under the map chrome, and its areas over each other. Two buttons that share a strip of tap area under 10 pt. Glyphs of 28 pt or less (a stack of avatars, a badge). Map chrome under the keyboard. |
| `off-window` | Text, a control or a labeled icon that does not scroll and reaches past the window. | Scrolling content and the map, which run off the edge on purpose. |
| `off-container` | Text that reaches 4 pt or more past the left or right side of the card, row or sheet that holds it ("High confidence" past the sheet's edge at AX5). | A holder as wide as the window, and a text as wide as the window (a section header row). |
| `unsafe-area` | Text, a control or a labeled icon that does not scroll and lies above or below the safe area: under the status bar, the Dynamic Island or the home indicator. Text or a control that scrolls and shows only beside the safe area (a chip pushed under the folded Duo's status column). | Bars, which the system places. The left and right edges: the folded iPhone Duo's status bar is a column on the right, and the app's tab bar stands in it below the clock. |
| `truncated` | A visible `UILabel` whose text needs more room than it has (the app's layout probe), or text that XCUITest's clipped-text audit reports. | A label that shrinks its font to fit. A SwiftUI `Text` that ends in "…" ("Favorites o…" at AX5): the audit does not report it and the accessibility label holds the whole text, so it still needs a look at the shot. |
| `broken-word` | A `UILabel` whose line ends inside a Latin or katakana word or after a hyphen, or whose last line holds one or two characters ("か？"). | Breaks between kanji and between Korean syllables. SwiftUI `Text`: neither the probe nor XCUITest sees its lines, so a break such as "Sav / ed" or "Publi-cation" at AX5 still needs a look at the shot. |
| `raw-key` | A format placeholder such as `%@` or `%lld` on screen. | `100% done`. |
| `untranslated` | In ja, ko, zh-Hans or zh-Hant, a text (or a `, `-separated part of an accessibility label) that is an English catalog string with another value in that language's catalog. Text from data made of the app's English words ("Toilets (women)"). Outside Japanese, the catalog's hall name ("東123"). | Strings whose translation keeps the English (`Circle.ms`), English words a language's catalog keeps ("Comic Market" in Chinese), Latin circle names, and the allowlisted scenario plan names. |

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
