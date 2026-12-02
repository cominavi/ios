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
  `UISmoke` holds the UI tests that pass without an account or a network.
  `UIFull` holds every UI test, including opt-in real-environment flows.
  `Perf` holds the wall-clock budgets (`Scripts/test perf`). Run it on an idle
  Mac. Put a new elapsed-time budget in `Perf`, not in `Unit`.
  `All` is the scheme default and keeps `xcodebuild test -only-testing:…`
  scripts working.
- The full log and the `.xcresult` bundle of each run are in
  `build/test-runs/<time>-<plan>/`.
- Do not use fixed sleeps to wait for asynchronous work in a test. Wait for the
  condition itself, or inject a clock.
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
