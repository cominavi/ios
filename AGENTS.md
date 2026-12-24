# Verification

Use `Scripts/test` for every test run. It builds only what is stale, runs a
test plan on a dedicated simulator, and prints each failure plus one summary
line. Run the narrowest selection first, then the whole plan.

```sh
Scripts/test unit SharedPlanFoundationTests          # one class
Scripts/test unit ExploreModelTests/testSomething    # one method
Scripts/test unit                                    # all unit tests
Scripts/test ui-smoke                                # deterministic UI flows
Scripts/test --repeat 5 unit SomeTests               # check a test for flakiness
```

- The test plans live in `TestPlans/`. `Unit` holds `ComiNaviTests`.
  `UISmoke` runs every UI test except its `skippedTests`: the ones that need
  an account, a network, or more than 60 s. A new UI test runs there by
  default. `UIFull` holds every UI test, including the opt-in ones. `All` is
  the scheme default and keeps `xcodebuild test -only-testing:…` scripts
  working.
- `Scripts/check` runs the repository checks that need no Xcode. CI runs the
  same command on every pull request. Run it before you push.
- The full log and the `.xcresult` bundle of each run are in
  `build/test-runs/<time>-<plan>/`.
- Do not use fixed sleeps to wait for asynchronous work in a test. Wait for the
  condition itself, or inject a clock.
- To see a screen with data, offline and signed in, start the Debug app in a
  scenario (`Scripts/sim/cominavi-sim scenario team`). See
  `docs/agent-debugging.md`: scenarios, friends' edits, logs, pinch, and the
  traps of driving the simulator.
- For visual changes, see `docs/simulator-automation.md`. Use
  `Scripts/sim/flicker-scan.py <recording.mp4>` to check a screen recording for
  flicker.

# Development Workflow

- Commit completed work incrementally without waiting for the user to request a
  commit explicitly. Keep each commit focused and leave coherent checkpoints as
  work progresses.
- After completing a feature, complete and verify its localization automatically
  before handing it off, using nearby translations and existing project
  terminology as the reference.
- When integrating branches, prefer rebasing over squash merging so the
  individual commit history is preserved. Only squash when the user explicitly
  requests it or the target repository requires it.
- Always use `gh attach` to upload screenshots of the relevant changed screens
  so reviewers can see the actual visual result. Place the attached images at
  the very top of the pull request description, before any summary or other
  content.

# Rules and what enforces them

Each rule records a mistake that agents made more than once. Prefer a rule
that a check enforces. When a reviewer corrects you, fix the mistake and add
the rule here; if the rule is already here and nothing enforces it, make a
check for it in the same change. Remove a rule once its mistake can no longer
be made.

| Rule | Enforced by |
| --- | --- |
| A UI test builds its app with `XCUIApplication.cominavi(_:language:initialTab:)`. It never calls `XCUIApplication()`, assigns `launchArguments`, or writes `-AppleLanguages`, `-AppleLocale`, or `-cominavi-ui-testing-initial-tab` itself. | `Scripts/check` (`ui-test-launch`), CI |
| A test never asserts elapsed time: a wall-clock budget fails on a busy Mac. Assert the result, and measure performance with Instruments. | `Scripts/check` (`test-plans`), CI |
| A test plan names only tests that exist. Rename the plan entry with the test. | `Scripts/check` (`test-plans`), CI |
| `UISmoke` lists the UI tests it skips, never the ones it runs. | `Scripts/check` (`test-plans`), CI |
| Every catalog string has reviewed `ja`, `ko`, `zh-Hans`, and `zh-Hant` values with the source's placeholders. App code has no CJK string literals. | `Scripts/check-xcstrings.sh` in `Scripts/check`, CI |
| Every catalog value writes an ellipsis as `…`, never as three full stops (`...`). | `Scripts/check-xcstrings.sh` in `Scripts/check`, CI |
| A catalog value never has two `~`: `Text` reads them as Markdown and strikes through what is between. A range takes `–` (`4–6`). | `Scripts/check-xcstrings.sh` in `Scripts/check`, CI |
| Japanese hall names and space codes are parsed only in their owners: `BigSightVenue` for hall directions and venues, `WhereAmI.swift` for typed space codes. A view does not match `東`, `西`, or `南` itself. | The CJK allowlist in `Scripts/xcstrings-allowlist.txt`, which `Scripts/check` applies |
| Chinese copy follows the style rules: no trailing full stop, no banned terms, protected names kept as written, fixed terms. Every language has an `InfoPlist.strings` with every key of the English one. | `Scripts/check-xcstrings.sh` in `Scripts/check`, CI |
| A test run in which no test ran fails. | `Scripts/test` |
| A block letter stands close beyond an end of its own run and is nearest to a table of its block; every block of a hall has a letter at its hall's size, and all letters of a hall have one size, never under 1.4 m; a smaller letter only labels a run whose block already has one. Two letters of one block in one hall never stand in one aisle. Look at the letters of every hall before a handoff. | `VenueTablePlacementTests` (`checkLabels`) on each catalog the Mac has (the C104 demo, the C108 and C109 catalog seeds). CI has no catalog: run it locally after a change to `VenueTableFeatures`. |
| A screen shows no element over the text or control of another, no text outside the window or the safe area, no cut text, no `%@`, and no English string in another language. A defect that a person pointed out on a screenshot gets a guard case in the PR that fixes it. See `docs/layout-guard.md`. | `Scripts/guard` (`LayoutGuardUITests`; rules in `LayoutAudit`, checked by `LayoutAuditTests` in UISmoke). CI has no simulator: run it on the changed states in every language before a visual PR. |
| A test waits for a condition or an injected clock, not a fixed sleep. | Nothing yet: review |

An exception goes on the offending line, with a reason, an expiry date, and
the person who approved it:

```swift
let app = XCUIApplication() // check-allow ui-test-launch: <reason>; until 2027-03-31; approved-by <name>
```
