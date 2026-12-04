# ComiNavi for iOS

ComiNavi is an iPhone and iPad client for browsing Circle.ms catalog data.

## Requirements

- Xcode 26.6 or later
- iOS 18 or later
- Git LFS
- An Apple development team for device builds
- Active Circle.ms authentication and Comiket production access for signed-in features

Swift Package Manager dependencies are resolved automatically from
`ComiNavi.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.

For a new machine, start with the complete [first-time iOS development setup](docs/development-setup.md).

## Operations preflight

Before publishing or operating the C108 crawler, run the workspace doctor:

```sh
Scripts/cominavi-ops doctor
```

It checks repository state, Git metadata access, runtimes and dependencies,
Xcode/Simulator availability, GitHub, App Store Connect, Cloudflare, and the
latest crawler state without mutating remote services. Use `--local` to skip
remote account checks. `status` and `wait` expose a shared machine-readable
contract for crawler and TestFlight operations; see
[`docs/operations.md`](docs/operations.md).

The full doctor intentionally checks release and sibling-repository
capabilities. It is not a prerequisite for the credential-free Simulator build
in the first-time setup guide.

## Run locally

1. Open `ComiNavi.xcodeproj` in Xcode.
2. Select the shared `ComiNavi` scheme.
3. Select an iOS 18-or-later simulator.
4. Build and run the app.

The sign-in screen can be built and launched without production access. Completing
authentication and loading catalog data requires the upstream services listed above.

### Signed-in runs

To run the app signed in without OAuth, point a Debug build at a staging or
local service with the test identity provider. See "Signed-in runs without
OAuth" in [`docs/simulator-automation.md`](docs/simulator-automation.md).

For a command-line simulator build:

```sh
xcodebuild \
  -project ComiNavi.xcodeproj \
  -scheme ComiNavi \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Configuration notes

- The app and UI-test targets use automatic signing.
- Debug builds disable Sentry and PostHog event delivery.
- Install the current Sentry CLI with `brew install getsentry/tools/sentry`,
  then authenticate once with `sentry auth login`. The CLI stores its local
  authentication outside the repository; never commit Sentry credentials.
- The Staging and TestFlight Sentry symbol-upload phase intentionally disables Xcode user-script sandboxing.
  `sentry debug-files upload --include-sources` reads the generated dSYM directory and source context,
  which are not completely modeled as build-phase inputs.
- TestFlight archives fail if symbol upload fails instead of silently shipping
  unsymbolicated builds. Xcode Cloud installs the pinned CLI version from
  `ci_scripts/install_sentry_cli.sh` and requires `SENTRY_AUTH_TOKEN` to be set
  as a secret environment variable. Staging builds report upload failures as
  warnings so local development is not blocked.
- Use the shared `ComiNavi-TestFlight` scheme for App Store Connect archives.
  It is release-optimized, uses the production bundle identifier and Circle.ms
  production service, and excludes non-production SQLite fixtures. The OAuth
  client secret remains server-side in the `cominavi.net` Worker and is never
  bundled into the app. See `docs/testflight.md`.
- Developer-specific debugger and breakpoint settings belong under ignored `xcuserdata`.
  The shared scheme keeps a non-debugger launch configuration for reproducible builds.
