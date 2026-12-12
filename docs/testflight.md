# TestFlight build

Use the shared `ComiNavi-TestFlight` scheme for internal distribution.

This configuration is release-optimized and uses the MikuNet-owned production
bundle identifier, `llc.mikunet.cominavi`. The legacy identifier
`net.cominavi.ComiNavi` is registered to another Apple Developer team and
cannot be used for this deployment. It connects to the Circle.ms production
OAuth and API services. The app contains only the public OAuth client ID; the
client secret is stored in the `cominavi.net` Worker and used there for code and
refresh-token exchange. The App Review demo catalog can be unlocked by tapping
the ComiNavi logo ten times on the initial sign-in screen. Its SQLite fixtures
are excluded from the app; the compressed sample catalog downloads on demand
from the public ComiNavi service. The optional C108 crawl enrichment remains
available to the live Circle.ms catalog; there is no standalone crawl catalog
mode.

## Test build tools

The Profile **Test Build** section (the event layer preview) is for
internal testers only. App Review installs a build in
the StoreKit sandbox, which the app cannot tell from TestFlight, so a build
for App Review must not contain the section at all (App Review Guideline 2.2).

The Swift condition `COMINAVI_TEST_BUILD_TOOLS` compiles the tools in. The
TestFlight configuration adds the build setting `COMINAVI_EXTRA_SWIFT_CONDITIONS`
to its Swift conditions, and the Fastlane lanes set that setting:

| Lane | Test build tools |
|---|---|
| `fastlane ios beta` (internal TestFlight only) | Yes |
| `fastlane ios build_testflight` | Only with `test_build_tools:true` |
| `fastlane ios external_beta`, `Scripts/publish-external-testflight.sh` | Only with `test_build_tools:true` |
| `fastlane ios replace_app_review` | Never; the lane stops if you pass `test_build_tools:true` |
| Xcode **Product > Archive**, the `xcodebuild` commands below, Xcode Cloud | No |

Without the condition, the event layer preview is always off in a TestFlight
build, whatever StoreKit reports. Debug and Staging builds always have the
tools.

The vector map is not a test tool. It is a user setting in every build, App
Store included: Profile > **Map** > **New Map (Beta)**, on by default
(cominavi/cominavi#87). A user who turns it off keeps the raster map. It takes
effect the next time ComiNavi opens. One binary serves internal and external
TestFlight and App Review, and App Review sees the setting, so its name and
text never say test, preview or debug (App Review Guideline 2.2). A catalog
whose Comiket has no bundled registration keeps the raster map.

`beta` exports with `Configuration/FastlaneInternalExportOptions.plist`
(`testFlightInternalTestingOnly`), so App Store Connect never offers that
build for App Review or external testing. `build_testflight internal_only:true`
does the same. An external build made with `test_build_tools:true` cannot be
internal only: do not select it for App Review.

The app's `Info.plist` key `ComiNaviTestBuildTools` records the setting.
`build_testflight` reads it from the archive and stops when it differs from
`test_build_tools`, so a re-export with `skip_build_archive:true` cannot label
an archive with the tools as one without them.

Every build that goes to App Review must come from a lane without the tools.
To check a build, install it from TestFlight and open Profile: a build without
the tools has no **Test Build** section.

## Fastlane

Fastlane is configured for App Store Connect API-key authentication, automatic
signing, local IPA builds, and internal or external TestFlight distribution.
Fastlane and its transitive dependencies are pinned by `Gemfile.lock`. The
checked-in configuration contains only the key ID and issuer ID. The private
`.p8` key is ignored by Git and must remain local.

Install a maintained Ruby and the locked dependencies before running a lane.
Do not use macOS's system Ruby 2.6; follow the
[first-time development setup](development-setup.md#app-store-connect-and-testflight),
then run:

```sh
bundle _2.7.2_ install
```

The checked-in lockfile uses Fastlane 2.232.2 and Bundler 2.7.2.

The default key location is `fastlane/AuthKey_672X4QRBR9.p8`. Keep it readable
only by your account:

```sh
install -m 600 /path/to/AuthKey_672X4QRBR9.p8 fastlane/AuthKey_672X4QRBR9.p8
```

Verify that the credentials can access the ComiNavi app without changing App
Store Connect state:

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios asc_check
```

The workspace doctor includes this live, read-only API check and verifies the
local key permissions:

```sh
Scripts/cominavi-ops doctor
```

Build a signed archive and IPA without uploading it:

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios build_testflight
```

This lane uses `Configuration/FastlaneExportOptions.plist`, whose destination is
`export`. Its `app-store` method spelling is Fastlane 2.232 compatible; the
existing `Configuration/TestFlightExportOptions.plist` retains Xcode's newer
`app-store-connect` spelling and its `upload` destination for the manual
`xcodebuild -exportArchive` workflow below.

Build and upload the current version to internal TestFlight testing, with the
[test build tools](#test-build-tools):

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios beta
```

Add `test_build_tools:true` to `build_testflight` or `external_beta` (or after
`Scripts/publish-external-testflight.sh`) for an acceptance build with the
tools. Such a build must not go to App Review.

To upload an existing IPA instead, set `IPA_PATH` and run `bundle exec fastlane
ios upload_ipa`. Set `CHANGELOG` to populate TestFlight's **What to Test** text.

Before external distribution, update both localized release-note files:

- `fastlane/testflight/what_to_test/ja.txt`
- `fastlane/testflight/what_to_test/en-US.txt`

Build the committed `main` snapshot in an isolated worktree, upload it, submit
it to the `External Beta` group, notify testers, and verify the resulting App
Store Connect state with the one-command publisher:

```sh
Scripts/publish-external-testflight.sh
```

Uncommitted files in the primary checkout are deliberately excluded. The
signed archive, IPA, and dSYM remain under `build/fastlane`. Set
`COMINAVI_ALLOW_NON_MAIN_RELEASE=1` only when intentionally releasing a
different branch. Lane options such as `group:"Another Group"` can be passed
after the script name.

The publisher and underlying long-running Fastlane lanes atomically update
`build/fastlane/operation-status.json`. Inspect or wait for the release through
the shared operation contract instead of inferring completion from quiet
Fastlane or App Store Connect output:

```sh
Scripts/cominavi-ops status testflight
Scripts/cominavi-ops wait testflight --timeout 7200
```

The underlying Fastlane lane remains available directly as
`bundle exec fastlane ios external_beta`.

Submit an existing IPA with the same external workflow:

```sh
IPA_PATH=/absolute/path/to/ComiNavi.ipa \
  FASTLANE_SKIP_UPDATE_CHECK=1 \
  bundle exec fastlane ios upload_external_ipa
```

Read the version and build number from the TestFlight build settings:

```sh
BUILD_SETTINGS="$(xcodebuild \
  -project ComiNavi.xcodeproj \
  -scheme ComiNavi-TestFlight \
  -configuration TestFlight \
  -destination 'generic/platform=iOS' \
  -showBuildSettings)"

APP_VERSION="$(printf '%s\n' "${BUILD_SETTINGS}" | \
  awk '$1 == "MARKETING_VERSION" { print $3; exit }')"
BUILD_NUMBER="$(printf '%s\n' "${BUILD_SETTINGS}" | \
  awk '$1 == "CURRENT_PROJECT_VERSION" { print $3; exit }')"
```

If that build is already uploaded, submit it without uploading another binary:

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios submit_external \
  app_version:"${APP_VERSION}" \
  build_number:"${BUILD_NUMBER}"
```

Check an external build without modifying App Store Connect:

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios check_external \
  app_version:"${APP_VERSION}" \
  build_number:"${BUILD_NUMBER}"
```

`TESTFLIGHT_EXTERNAL_GROUP`, `CHANGELOG_JA`, and `CHANGELOG_EN_US` can override
the checked-in defaults. External lanes wait for Apple to finish processing,
submit the build for Beta App Review, enable automatic tester notification, and
fail unless the build is assigned to the requested group in an expected review
or testing state.

The defaults can be overridden with `ASC_KEY_ID`, `ASC_ISSUER_ID`, and
`ASC_KEY_FILEPATH`; see `fastlane/.env.example`. Increase
`CURRENT_PROJECT_VERSION` before each upload because App Store Connect does not
accept a build number twice.

## Prepare an archive

1. Sign in to an Apple Developer account in Xcode that has access to team
   `F25GFFJL49`.
2. Confirm an App Store Connect app exists for `llc.mikunet.cominavi`.
3. Select a generic iOS device and the `ComiNavi-TestFlight` scheme.
4. Choose **Product > Archive**.
5. In Organizer, choose **Distribute App > App Store Connect > Upload**.

For command-line archiving:

```sh
xcodebuild \
  -project ComiNavi.xcodeproj \
  -scheme ComiNavi-TestFlight \
  -configuration TestFlight \
  -destination 'generic/platform=iOS' \
  -archivePath /tmp/ComiNavi-TestFlight.xcarchive \
  -allowProvisioningUpdates \
  archive
```

To upload the archived build to App Store Connect after the archive succeeds:

```sh
xcodebuild \
  -exportArchive \
  -archivePath /tmp/ComiNavi-TestFlight.xcarchive \
  -exportPath /tmp/ComiNavi-TestFlight-export \
  -exportOptionsPlist Configuration/TestFlightExportOptions.plist \
  -allowProvisioningUpdates
```

The export keeps the dSYM in the `.xcarchive` but temporarily skips copying it
into the App Store upload. Xcode 26.6 can otherwise fail its packaging step with
`Copy failed` when a non-Apple `rsync` appears before `/usr/bin/rsync` in
`PATH`. Xcode Cloud's post-clone script also unlinks an incompatible Homebrew
`rsync` from its ephemeral worker before the archive starts. Keep the archive so
the matching dSYM remains available for crash symbolication.

The TestFlight archive uploads its dSYM and source context to Sentry before the
archive is accepted. Install and authenticate the current CLI locally:

```sh
brew install getsentry/tools/sentry
sentry auth login
```

Xcode Cloud installs the pinned CLI version automatically. Configure
`SENTRY_AUTH_TOKEN` as a secret Xcode Cloud environment variable; a TestFlight
archive fails with an actionable build error if the CLI is missing,
unauthenticated, or cannot finish processing the debug symbols.

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
`ComiNavi.xcodeproj/project.pbxproj` are authoritative. Inspect them with the
build-settings command above and increase `CURRENT_PROJECT_VERSION` before
every upload.
