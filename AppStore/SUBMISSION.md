# App Store submission profile

This file records the intended App Store Connect values for ComiNavi 1.0. The
uploadable localization files live under `fastlane/metadata`; Japanese is the
primary language and English (U.S.) is the secondary localization.

## App record

| Field | Value |
| --- | --- |
| Bundle ID | `llc.mikunet.cominavi` |
| Version | `1.0` |
| Build | Read `CURRENT_PROJECT_VERSION` from the TestFlight build settings at submission time |
| Primary language | Japanese |
| Category | Navigation |
| Secondary category | Reference |
| Price | Free |
| Copyright | 2026 MikuNet LLC |
| Marketing URL | `https://cominavi.net/` |
| Support URL | `https://cominavi.net/` |
| Privacy policy URL | `https://cominavi.net/privacy/` |
| Content rights | Uses third-party content |
| Non-exempt encryption | No (`ITSAppUsesNonExemptEncryption = false`) |
| Made for Kids | No |
| Release | Manual after approval |
| Phased release | Off for 1.0 |

Verify the support, marketing, and privacy URLs immediately before submission;
this repository does not record their live availability. The standard Apple
EULA is sufficient; the app has no purchases, subscriptions, ads, or custom
license agreement.

## Age rating answers

The committed `fastlane/age_rating.json` is intentionally conservative because
the Circle.ms catalog can contain R18 works and externally authored circle cuts,
descriptions, and X shinagaki posts.

| Capability or content | Answer |
| --- | --- |
| Age assurance / parental controls | No / No |
| Unrestricted web access | No; links open outside the app |
| User-generated content | Yes |
| Social media | No |
| Messaging and chat | No |
| Advertising | No paid advertising |
| Mature or suggestive themes | Frequent |
| Sexual content or nudity | Infrequent |
| Graphic sexual content and nudity | None |
| Profanity, horror, weapons, cartoon or realistic violence, alcohol references | Infrequent |
| Gambling, simulated gambling, contests, and loot boxes | None |
| Rating override | 18+ |

Graphic sexual content must remain `None`: an app declaring any frequency for
that category becomes Unrated and cannot be published on the App Store. If
production catalog or shinagaki content can display explicit uncensored images,
it must be filtered before submission rather than described with a lower answer.

## App privacy answers

Select **Yes, we collect data from this app**. The answers must include the app's
own behavior and Sentry, PostHog, Circle.ms, and cominavi.net processing.

| Data type | Purpose | Linked to user | Tracking |
| --- | --- | --- | --- |
| Name (ComiNavi profile display name) | App Functionality, Analytics | Yes | No |
| Email Address (provider identity or optional issue-report contact) | App Functionality | Yes | No |
| User ID (ComiNavi public user ID) | App Functionality, Analytics | Yes | No |
| Other User Content (favorite metadata, notes, and X posts shared to ComiNavi) | App Functionality | Yes | No |
| Product Interaction | Analytics | Yes after sign-in | No |
| Other Usage Data | Analytics | Yes after sign-in | No |
| Crash Data | App Functionality, Analytics | Yes after sign-in | No |
| Performance Data | App Functionality, Analytics | Yes after sign-in | No |
| Other Diagnostic Data | App Functionality, Analytics | Yes after sign-in | No |
| Other Data Types (Circle.ms R18 display preference) | Analytics | Yes | No |

Do not select location as collected. Location and heading are processed on the
device while Where Am I is open and are not retained or sent to the operator.
Circle.ms handles its own sign-in page, so ComiNavi does not receive the user's
Circle.ms email or password. Email Address must still be declared because a
Google or Apple identity can include an email address and issue reports accept
an optional contact email that is sent to Sentry.

Keep these answers and `ComiNavi/PrivacyInfo.xcprivacy` aligned with the shipped
authentication, profile, feedback, analytics, and diagnostics behavior. Do not
copy an earlier submission's answers without comparing them to those code
paths. If user identification is removed before release, the linked-data
answers and manifest can be reduced accordingly.

## Screenshots

The App Store screenshots are designed slides: a Japanese headline, the
app's screen in a drawn device frame, zoom cards of details, and stickers.
They were made on 2026-12-23 for version 1.0.1. The primary language is
Japanese, so the other localizations show the Japanese set.

| Folder in `AppStore/Screenshots/ja` | App Store display type | Size (px) |
| --- | --- | --- |
| `iPhone-6.9-inch` (6 slides) | `APP_IPHONE_67` | 1320 x 2868 |
| `iPad-13-inch` (6 slides) | `APP_IPAD_PRO_3GEN_129` | 2064 x 2752 |
| `iPhone-Duo` (`inner-01`…`inner-06`, `outer-01`, `outer-02`) | `APP_IPHONE_DUO` | inner 2853 x 2007 (landscape), outer 1398 x 2034 |

The iPhone Duo set adds the "Made for iPhone Duo" badge to the product page.
The app runs in landscape on the unfolded inner display, so the inner slides
are landscape and show each inner capture whole, at its own aspect.

**Data.** The captures use the fictional demo catalog of the Debug app
(`-cominavi-scenario-fictional-catalog`, see `docs/agent-debugging.md`). Every
circle name, pen name, description, X handle and cut on the slides is
invented. No real circle appears.

**Sources.** `AppStore/Screenshots/design/` contains the renderer
(`render.sh`, `render.py`, `style.css`), the slide layouts and copy
(`slides.py`, `slides_ipad.py`) and the spec (`spec.md`). The renderer
reads raw screenshots from `raw2/<device>/` next to the `design` folder and
writes to `final2/<device>/`. The raw screenshots are not in git. They were
taken in the offline Debug scenarios (`team`, `summer-run`) with the
fictional catalog, in Japanese, with the status bar at 9:41. To render
again, copy `design/` into a work folder that holds `raw2/`, then run
`design/render.sh all`. The render stops when a slide is not an App Store
size, when a screen or a zoom card is not a uniform scale of its capture
(0.5 % tolerance), when a file is missing, or when a PNG is not RGB.

**Upload.** The fastlane version in this repository has no
`APP_IPHONE_DUO` display type, so `upload_metadata` skips screenshots and
`upload_screenshots` uploads them with Spaceship. It deletes the version's
screenshot sets in every localization and uploads the `ja` set in slide
order:

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 fastlane ios upload_screenshots app_version:1.0.1
```

A version in review is locked. The lane stops then: cancel the review
submission first, upload, then submit the version again.

## App Review information

The reviewer notes are committed at
`fastlane/metadata/review_information/notes.txt`. App Review signs in with a
Circle.ms account that has the paid Comike Web Catalog **Gold** plan: Circle.ms
refuses its catalog API to any other account ("ユーザ権限不足 APIの利用には
Gold会員が必要です"), and a new account cannot get past Circle.ms's own
verification email. Set "Sign-in required" and test the account with its
email and password before each submission. The 10-tap demo data (C104) stays
as the second path; it has no Shared Plans.

The 2026-08-19 rejection (submission `029fe289`, reviewed on an iPad Air 11-inch)
cited 4.8 (Circle.ms sign-in without Sign in with Apple), 2.1 (the review
account could not sign in), 2.1(b) (business model of the paid Gold plan) and
2.1(a) (the reviewer's new Circle.ms account got no verification email). The
notes answer 2.1 and 2.1(b); the reply to App Review also explains that
Circle.ms sign-in opens the user's own third-party content, which 4.8 does not
cover, and that Sign in with Apple stands beside Google wherever Google shows.

Keep review contact details and Circle.ms credentials outside Git. The upload
lane requires these environment variables:

- `COMINAVI_REVIEW_FIRST_NAME`
- `COMINAVI_REVIEW_LAST_NAME`
- `COMINAVI_REVIEW_PHONE`
- `COMINAVI_REVIEW_EMAIL`
- `COMINAVI_REVIEW_DEMO_USER`
- `COMINAVI_REVIEW_DEMO_PASSWORD`

Prefer a dedicated review account rather than a developer's personal account.
The review account must be able to authorize the app and access an available
catalog throughout the review period.

## Safe metadata upload

The `upload_metadata` lane uploads metadata, age rating, and review
information. It explicitly does not upload screenshots or a binary, and does
not submit the version for review. Upload the screenshots with
`upload_screenshots` (see Screenshots).

The lane requires App Store Connect API-key authentication. Set `ASC_KEY_ID`,
`ASC_ISSUER_ID`, and `ASC_KEY_FILEPATH`; the `.p8` file must stay outside this
repository or at the ignored default path. See
[`docs/development-setup.md`](../docs/development-setup.md#app-store-connect-and-testflight)
for the Ruby, Bundler, and key setup.

```sh
FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios upload_metadata
```

Before the final submission, inspect the current build settings and live App
Store Connect state:

```sh
xcodebuild \
  -project ComiNavi.xcodeproj \
  -scheme ComiNavi-TestFlight \
  -configuration TestFlight \
  -destination 'generic/platform=iOS' \
  -showBuildSettings | \
  awk '$1 == "MARKETING_VERSION" || $1 == "CURRENT_PROJECT_VERSION"'

FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios asc_inventory
```

Confirm that the intended build has finished processing and that it was built
without the Profile Test Build tools (`docs/testflight.md`, "Test build
tools"); `fastlane ios beta` builds are internal only, and App Store Connect
does not offer them. Select it for the matching App Store version, set content
rights to **Uses Third-Party Content**, publish the privacy answers, and run App
Review precheck. Submit manually only after those checks pass.

## Pre-submission checks not encoded in metadata

- Reconcile `ComiNavi/PrivacyInfo.xcprivacy` with the table above. The current
  manifest does not declare Email Address even though provider identities and
  optional issue-report contacts can contain one.
- The App Review contact phone number and a dedicated review account must be
  supplied securely.
- The operator must confirm it has permission to redistribute Circle.ms catalog
  data and X post text/images in the app. Declaring third-party content is not a
  substitute for having the necessary rights.
- Because externally authored content is surfaced, confirm the shipped content
  filter and reporting path satisfy the App Review rules for objectionable or
  user-generated content before pressing Submit for Review.
