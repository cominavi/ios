# ComiNavi mobile telemetry

The iOS owner maintains schema 2 in [telemetry.json](telemetry.json). The server owner maintains operation names in OpenAPI. Regenerate the two checked files with `python3 Scripts/check-observability.py --write` and review the diff. An event keeps the same meaning for every build in which it appears. Deprecate a name in this document and the contract before removing it. The first production build with `schema_version=2` marks the migration. Confirm the build number and the launch time from ingestion before annotating the chart.

## Records and ownership

| Family | Trigger and unit | Required values | Optional values | Deduplication |
| --- | --- | --- | --- | --- |
| PostHog `$screen` | Selected visible page in an active scene | `$screen_name` and `screen` from the same dictionary entry | `tab`, `presentation`, `entry_point` | Scene, layer, local instance and selected tab. No instance value leaves the process |
| PostHog `$rageclick` | SDK recognizes repeated taps | Visible page at capture or unknown | Same context as screen | SDK occurrence. No error issue |
| Existing iOS intents | Explicit action or authentication continuation | Fixed name, intent_category | Enumerated auth, reminder, source and profile-change properties allowed in AppTrack. Color only for product analytics | One call per intent. Split manual and resumed starts |
| iOS results | Operation completes at the named boundary | operation, outcome, origin_screen | duration_ms and duration_bucket, numeric observations | One terminal emission per Workflow object. An operation can have a separate queue record and a later delivery attempt |
| Sentry | Operation, stage, transport, or failure | app.workflow, app.stage, http.client, or platform event | screen, origin_screen, tab, operation, outcome, status and per-operation counts | Trace/span IDs in Sentry only. UI load remains a framework measurement |
| Shared Plan incidents | Confirmed failures and recovery | Existing stage, code and support code | Existing scrubbed plan_sync context only | Existing throttling, incident and confirmation policy |

All schema 2 app records carry an integer schema_version and string screen, tab, entry_point, presentation and catalog_mode. A missing tab is `none`. A missing page is `unknown`. Day and comiket_no are optional integers. Channel classification uses staging, testflight or release in analytics. Sentry also records the verified StoreKit channel when available. No filtered field may be reintroduced as a new tag. Manual feedback attachments and contact information belong only to an explicit submission.

PostHog counts attempts. Sentry samples traces. Do not divide a sampled span count by a product count or combine blank session IDs. Do not merge historical identities by time or device. Sign-out or direct account replacement clears breadcrumbs, image counts and identity. An account reset discards in-flight workflow transactions and product results. A sign-in that replaces an account records its verified result under the new identity without the old trace. A process killed before completion can leave no terminal event.

| Operation group | Meaning of a result | Typical dimensions |
| --- | --- | --- |
| authentication, identity_link, refresh | Profile verified, profile pending, rejection, cancellation or transport outcome | provider, resumed, invitation. The latter two are integer flags |
| catalog.discovery, catalog.open, catalog.download | List, preparation and install are distinct. A cache hit can satisfy a download request | installed, cached, visible, bytes, fallback, retries |
| map.event_layer | One coalesced launch or foreground refresh, including unchanged, unavailable and failed responses | One trace per refresh, independent of the UI transaction |
| app.interactive, map.ready, map.canvas, map.select | First ready signal, data ready, basemap drawn or unavailable, first table selection | day, kind (0 campus, 1 venue), cached scene count |
| explore.load, explore.index.build, explore.visible, explore.search, map.search | Computation, published result or settled search | main, circles, documents, results, count. Search text and IDs are forbidden |
| favorite_map.pdf, favorite_map.preview | File creation and appearance of the built document summary | main, pages, bytes |
| feed.refresh, feed.applied | Read, validate, persist, then adopt a changed generation | generation, age_seconds since prior success, foreground, coalesced, throttled, retries, overlay_mismatch, reset, fallback |
| favorite.save, favorites.sync, favorites.mirror | Local write, canonical server acknowledgement and optional compatibility mirror | pending, oldest_seconds, retries, quarantined |
| following_import, following_import.save, following_import.undo | Stream, match, write and reversal | results and count. Server logs identify the provider |
| shared_plan.* | Durable queue, outbox attempts, board readiness, content edits and transitions into synchronized or quarantined | queued, count, pending, oldest_seconds or age_seconds. Count outcomes separately |
| image.batch, circle.content | Bounded counters by pipeline category and gallery display outcomes | memory, disk, network, cancelled, offscreen, failed, visible, blank, prefetch. Loading and display counters are different populations |
| notification, reminder, deep_link, feedback | Only a callback or a confirmed local scheduling, routing or submission step | Filter opened, routed and terminal results by notification_source (push or inbox). APNs acceptance alone says nothing about delivery |
| app.memory_warning | One UIKit memory pressure notification | Page context |

## Read-only checks

The [product board](https://us.posthog.com/project/95410/dashboard/2564779) separates production, testing and the migration. The [stability board](https://cominavi.sentry.io/dashboard/11253169/) has separate hang, crash, watchdog, first display, HTTP and service panels. The original views remain available. The CLI reads the local PostHog token or POSTHOG_PERSONAL_API_KEY and the signed-in Sentry CLI. It prints aggregate counts only.

```sh
Scripts/observability-report "$BUILD" --hours 24
Scripts/observability-report "$BUILD" --hours 168
Scripts/verify-http-traces "$RELEASE" --channel appStore --window 7d
Scripts/audit-telemetry-alerts
```

Exit 2 means no schema 2 events or insufficient volume. At 100 nonempty page sessions and 1,000 pages, require 99% dictionary attribution and under 1% missing session IDs. The script uses all v2 records as a conservative session check. Inspect background events separately before deciding why a gate failed. Review any forbidden property occurrence immediately. The key scan covers a limited set of disallowed properties. Review the actual payload in isolated testing as well. A capped trace sample must be split into shorter windows. Raw samples and grouped trace coverage use separate Sentry queries. Run the trace check separately with --channel testFlight and --channel appStore for a promoted build. The staging bundle uses --channel staging. An empty channel sample proves no coverage. Older releases without build_channel do not match a named channel.

## Release procedure

1. Run Scripts/check, the unit and UI smoke plans, then build the TestFlight configuration. Use isolated test credentials for crash, hang, resume, installation, account and weak-network experiments. The normal Debug app disables production collection. Never run destructive diagnostics in the production project.
2. Exercise map, Explore, circle detail, full menu, dismiss, back, Profile, printable map. Check the eight names in TelemetryTests. Repeat with an interrupted pop, retained tab stacks, independent iPad scenes and a PDF still rendering in the background. Verify no duplicate page views on resume. Test a fresh install, forced termination, 10 seconds and 31 minutes in background, lock, offline recovery, OAuth return, logout, A to B switch and deletion. Compare presence and equality of identifiers locally without logging the values.
3. On an isolated service, inject an expired session followed by refresh success, a timeout, cancellation, a business 404, unknown 404, a 5xx and a redirect to another host. Check an allowed first-party parent span and the absence of third-party propagation. Keep shared-plan sync and healthy probes out of the HTTP sample. Check successful and rejected feed generations, old catalogs and delayed UI adoption. Use synthetic canaries, including in error messages and nested headers.
4. TestFlight device builds validate the app and dSYM UUIDs and require a successful upload. Fastlane also verifies reused archives. Check a symbolicated stack against the exact release and dist. After availability is confirmed, review the dry run of `Scripts/record-sentry-deploy "$APP" "$SHA" testflight` before setting SENTRY_DEPLOY_MODE=confirmed. Use production after App Store availability. Monitor each distribution separately.
5. Repeat the checks at 24 hours and seven days. Extend the observation window for undersized cohorts. On failure, use the previous board and disable the affected code path for the next launch with the Boolean defaults cominavi.telemetry.disableScreens, cominavi.telemetry.disableWorkflows or cominavi.telemetry.disableMetricKit. These are local controls. A deployed change requires a managed setting or a new build. Preserve sanitization and error capture. Never backfill guessed page names.

## Incident and cost review

On-call owns routing and recovery. For a hang, open the symbolicated stack and inspect the last operation start and visible page. For a slow request, compare operation, cache and retry context with the server parent and Worker release. For stale data, compare publisher generation, feed commit and visible adoption. For queue failures, inspect batch age, task status and the first later successful run. Check Cloudflare edge request counts independently of the Worker and Sentry samples. Do not enable raw invocation logging. No logs can indicate missing instrumentation.

The alert audit reads the four active C109 detectors, their enabled workflow and the production cron. It exercises boundary, warning, critical and recovery inputs locally. Its no-data output is a local sentinel. Actual Sentry delivery, minimum-volume behavior and recovery need an isolated receiving route. Review cross-environment crash-free session coverage before relying on one aggregate. During the event use the existing incident workflow. Outside the event review volumes before changing thresholds or mute intervals.

Each month compare `--hours 720` by build, event cardinality, events per valid session, upload bytes, queue growth during offline use, unexpected fields, symbol coverage and false alarms. Compare the same fixture on two device tiers under Instruments with and without the workflow switch, using Time Profiler, Allocations, Animation Hitches and energy instruments. Include cold launch, catalog install, map pan and zoom, Explore indexing, cover decoding and PDF creation. Use the Workflows signposts and MetricKit summaries. Store device tier, build, repetitions, thermal state and peak values. Keep raw device traces out of source control.
