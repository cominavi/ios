import Foundation
import PostHog
import Sentry
import os

enum ProductScreen: String, Sendable, CaseIterable {
    case unknown, signIn = "entry.sign_in", deletion = "entry.account_deletion"
    case setup = "catalog.setup", recovery = "catalog.recovery", catalog = "catalog.settings"
    case map = "map.home", search = "map.search", location = "map.where_am_i"
    case preview = "map.circle_preview", destination = "map.destination"
    case explore = "explore.home", filters = "explore.filters", following = "explore.following_import"
    case artwork = "artwork.lightbox", circle = "circle.detail", tag = "circle.tag", menu = "circle.menu_viewer"
    case plans = "plans.list", plan = "plans.detail", planCircle = "plans.circle", item = "plans.item"
    case join = "plans.join", invite = "plans.invite", people = "plans.people", activity = "plans.activity"
    case unsent = "plans.unsent", settlement = "plans.settlement", archived = "plans.archived"
    case addCircles = "plans.add_circles", create = "plans.create", importFavorites = "plans.import"
    case profile = "profile.home", account = "profile.account", pdf = "profile.printable_map"
    case checklist = "profile.checklist", directions = "profile.getting_there", links = "profile.official_links"
    case feedback = "feedback.compose", inbox = "profile.inbox", notifications = "profile.notifications"
    case attention = "profile.attention", storage = "profile.storage", favorites = "profile.favorites"
    case linked = "profile.circlems", sync = "profile.sync"
}

struct PageContext: Equatable, Sendable {
    enum Presentation: String, Sendable { case root, push, sheet, fullscreen, panel }
    let screen: ProductScreen
    let tab: AppTab?
    var presentation: Presentation = .root
    var entry: ProductScreen = .unknown
    var fields: [String: String] {
        ["screen": screen.rawValue, "tab": tab?.rawValue ?? "none",
         "entry_point": entry.rawValue, "presentation": presentation.rawValue]
    }
}

enum Work: String, CaseIterable, Sendable {
    case auth = "authentication", refresh = "authentication.refresh", link = "authentication.identity_link"
    case discovery = "catalog.discovery", catalog = "catalog.open", download = "catalog.download"
    case layer = "map.event_layer", canvas = "map.canvas", rendered = "explore.visible", previewPDF = "favorite_map.preview"
    case map = "map.ready", mapSearch = "map.search", selection = "map.select"
    case explore = "explore.load", index = "explore.index.build", search = "explore.search"
    case pdf = "favorite_map.pdf", feed = "feed.refresh", applied = "feed.applied"
    case save = "favorite.save", favorites = "favorites.sync", following = "following_import"
    case plan = "shared_plan.create", invite = "shared_plan.invitation_create", join = "shared_plan.invitation_accept"
    case edit = "shared_plan.edit", sync = "shared_plan.sync", administration = "shared_plan.administration"
    case write = "following_import.save", undo = "following_import.undo", mirror = "favorites.mirror"
    case outbox = "shared_plan.outbox", content = "shared_plan.visible"
    case image = "image.batch", detail = "circle.content", push = "notification", deepLink = "deep_link"
    case reminder = "reminder", feedback = "feedback", memory = "app.memory_warning", launch = "app.interactive"
}

enum ResultCode: String, Sendable {
    case success, failed, cancelled, interrupted, verified, rejected, network, offline, expired
    case pending, queued, recovered, conflict, quarantined, rollback, degraded, unavailable
    case limit, upstream, decoding, empty, cooldown, throttled, coalesced, unchanged, applied, invalid, denied
    case received, opened, routed, ready, registered, profilePending = "profile_pending"

    static func failure(_ error: Error) -> Self {
        if error is CancellationError { return .cancelled }
        if let e = error as? URLError {
            switch e.code {
            case .cancelled: return .cancelled
            case .notConnectedToInternet: return .offline
            default: return .network
            }
        }
        if let e = error as? CominaviServiceError {
            switch e {
            case .notLoggedIn: return .expired
            case .revisionConflict: return .conflict
            case .invalidResponse: return .invalid
            case .server(_, _, let status):
                if (500...599).contains(status) { return .failed }
                return status == 429 ? .cooldown : .rejected
            default: break
            }
        }
        if let e = error as? CirclemsAuthorizationFlowError {
            switch e {
            case .authorizationFailed: return .denied
            case .expired: return .expired
            case .invalidCallback: return .invalid
            case .flowPending: return .pending
            }
        }
        return .failed
    }
}

enum NotificationSource: String, Sendable { case push, inbox }

enum LoginProvider: String, Sendable { case apple, google, circlems }

enum ObservationField: String, Sendable {
    case count, pending, oldestSeconds = "oldest_seconds", retries, cached, bytes, generation
    case documents, reset, overlayMismatch = "overlay_mismatch", ageSeconds = "age_seconds"
    case offscreen, blank, decoded, memory, disk, network, failed, cancelled, visible, prefetch, empty, changed, main
    case circles, artwork, menu, profile, installed, manual, resumed, applied, pages, fallback
    case invitation, location, day, results, zero, provider, selected, kind, queued, offline, size
    case coalesced, throttled, foreground, conflicted, quarantined
}

// This snapshot is read by the SDK on its own thread. Never call the SDK
// while holding the snapshot lock (including from a before-send hook).
final class Telemetry: @unchecked Sendable {
    static let shared = Telemetry()
    private let lock = NSLock()
    private var page = PageContext(screen: .unknown, tab: nil)
    private var epoch = 0
    private var started: ContinuousClock.Instant?
    private var accepting = false
    private var edition: Int?
    private var demo = false
    private var day: Int?
    private var enabled = true
    private var screensEnabled = true
    var current: PageContext { lock.withLock { page } }
    var accountEpoch: Int { lock.withLock { epoch } }
    var active: Bool { lock.withLock { accepting && enabled } }
    var tracksScreens: Bool { lock.withLock { accepting && screensEnabled } }
    func changeAccount() { lock.withLock { epoch += 1 } }

    func configure() {
        lock.withLock {
            screensEnabled = !UserDefaults.standard.bool(forKey: "cominavi.telemetry.disableScreens")
            enabled = !UserDefaults.standard.bool(forKey: "cominavi.telemetry.disableWorkflows")
            #if !DEBUG
            accepting = true
            #endif
            started = .now
        }
    }

    func setCatalog(_ number: Int?, demo: Bool, day: Int) {
        lock.withLock { self.edition = number; self.demo = demo; self.day = day }
    }

    func properties(_ context: PageContext) -> [String: Any] {
        var fields: [String: Any] = context.fields
        fields["schema_version"] = 2
        lock.withLock {
            fields["comiket_no"] = edition
            fields["catalog_mode"] = demo ? "demo" : "live"
            fields["day"] = day
        }
        return fields
    }

    func annotate(_ event: PostHogEvent) -> PostHogEvent? {
        var fields = event.properties
        if event.event == "$rageclick" {
            guard tracksScreens else { return nil }
            let context = current
            fields.merge(properties(context)) { _, new in new }
            fields["$screen_name"] = context.screen.rawValue
            fields.removeValue(forKey: "$touch_x")
            fields.removeValue(forKey: "$touch_y")
            fields.removeValue(forKey: "$x")
            fields.removeValue(forKey: "$y")
        }
        #if COMINAVI_STAGING
        fields["build_channel"] = "staging"
        #else
        fields["build_channel"] = (fields["$is_testflight"] as? Bool == true) ? "testflight" : "release"
        #endif
        event.properties = fields
        return event
    }

    @MainActor
    func foreground() {
        guard active || tracksScreens else { return }
        Self.ensureSession(PostHogSDK.shared)
    }

    @MainActor
    static func ensureSession(_ sdk: PostHogSDK) {
        if sdk.getSessionId()?.isEmpty != false { sdk.startSession() }
    }

    @MainActor
    func show(_ next: PageContext, restoring: Bool = false) {
        lock.withLock { page = next }
        guard tracksScreens else { return }
        if next.screen != .unknown { foreground() }
        SentrySDK.configureScope { scope in
            for (key, value) in next.fields { scope.setTag(value: value, key: key) }
        }
        guard !restoring, next.screen != .unknown else { return }
        if [.profile, .plans, .signIn].contains(next.screen) { interactive() }
        AppDiagnostics.addBreadcrumb(next.screen.rawValue, category: "navigation.screen", data: next.fields)
        PostHogSDK.shared.screen(next.screen.rawValue, properties: properties(next))
    }

    func interactive() {
        let first = lock.withLock { defer { started = nil }; return started }
        if let first {
            record(.launch, .ready, elapsed: first.duration(to: .now))
        }
    }

    func record(_ work: Work, _ outcome: ResultCode, _ counts: [ObservationField: Int] = [:],
                origin: PageContext? = nil, elapsed: Duration? = nil, provider: LoginProvider? = nil,
                source: NotificationSource? = nil) {
        guard active else { return }
        let context = origin ?? current
        var p = properties(context)
        p["origin_screen"] = context.screen.rawValue
        p["operation"] = work.rawValue
        p["outcome"] = outcome.rawValue
        if let source { p["notification_source"] = source.rawValue }
        if let provider {
            p["provider"] = provider.rawValue
            p["trigger"] = counts[.resumed] == 1 ? "resume" : "manual"
        }
        if let elapsed {
            let parts = elapsed.components
            let ms = max(0, parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
            p["duration_ms"] = ms
            p["duration_bucket"] = [100, 500, 1000, 2000, 5000, 15000, 60000].first { ms < $0 }
                .map { "lt_\($0)" } ?? "gte_60000"
        }
        for (field, value) in counts { p[field.rawValue] = value }
        PostHogSDK.shared.capture(work.rawValue + ".finished", properties: p)
        if work != .image && work != .search {
            AppDiagnostics.addBreadcrumb(work.rawValue, category: "operation.result", data: p)
        }
    }
}

// A workflow owns its origin and lifetime. Concurrent work never replaces the
// active SDK transaction on the main thread or inherits a later account.
final class Workflow: @unchecked Sendable {
    // Structured child tasks inherit only the workflow that started their request.
    @TaskLocal static var current: Workflow?
    let work: Work
    let origin: PageContext
    private let epoch: Int
    private let provider: LoginProvider?
    private let source: NotificationSource?
    private let start = ContinuousClock.now
    private let lock = NSLock()
    private var closed = false
    private var milestones: Set<String> = []
    private var child: (any Span)?
    private static let metrics = OSSignposter(subsystem: "llc.mikunet.cominavi", category: "Workflows")
    private var interval: OSSignpostIntervalState?
    private let span: (any Span)?
    private var counts: [ObservationField: Int] = [:]

    init(_ work: Work, _ fields: [ObservationField: Int] = [:], provider: LoginProvider? = nil,
         source: NotificationSource? = nil, transaction: (any Span)? = nil) {
        self.source = source
        self.provider = provider
        self.work = work
        let telemetry = Telemetry.shared
        origin = telemetry.current
        epoch = telemetry.accountEpoch
        counts = fields
        if Self.metrics.isEnabled {
            interval = Self.metrics.beginInterval("Workflow", id: Self.metrics.makeSignpostID(),
                                                  "\(work.rawValue, privacy: .public)")
        }
        guard telemetry.active || transaction != nil else { span = nil; return }
        let transaction = transaction ?? SentrySDK.startTransaction(
            name: work.rawValue, operation: "app.workflow", bindToScope: false
        )
        if let source { transaction.setTag(value: source.rawValue, key: "notification_source") }
        transaction.setTag(value: origin.screen.rawValue, key: "origin_screen")
        transaction.setTag(value: origin.tab?.rawValue ?? "none", key: "tab")
        transaction.setTag(value: work.rawValue, key: "operation")
        if let provider { transaction.setTag(value: provider.rawValue, key: "provider") }
        span = transaction
        AppDiagnostics.addBreadcrumb(work.rawValue, category: "operation.start", data: origin.fields)
    }

    func requestSpan(description: String) -> (any Span)? {
        lock.withLock {
            guard !closed, epoch == Telemetry.shared.accountEpoch else { return nil }
            return span?.startChild(operation: "http.client", description: description)
        }
    }

    private func stage(_ name: StaticString) -> (any Span)? {
        span?.startChild(operation: "app.stage", description: String(describing: name))
    }

    // Sequential stages also close when a throwing or cancelled task exits.
    func phase(_ name: StaticString) {
        let started = lock.withLock {
            guard !closed else { return false }
            child?.finish()
            child = stage(name)
            return true
        }
        guard started else { return }
        if Self.metrics.isEnabled {
            Self.metrics.emitEvent("Stage", "\(String(describing: name), privacy: .public)")
        }
        if Telemetry.shared.active, [.auth, .map, .index, .pdf, .catalog, .download].contains(work) {
            AppDiagnostics.addBreadcrumb(String(describing: name), category: "operation.stage")
        }
    }

    func milestone(_ name: StaticString) {
        guard lock.withLock({ milestones.insert(String(describing: name)).inserted }) else { return }
        phase(name)
    }

    func increment(_ key: ObservationField) { lock.withLock { counts[key, default: 0] += 1 } }

    func set(_ key: ObservationField, _ value: Int) { lock.withLock { counts[key] = value } }

    @discardableResult
    func finish(_ result: ResultCode, _ fields: [ObservationField: Int] = [:]) -> Bool {
        let values: [ObservationField: Int]? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            return counts.merging(fields) { _, new in new }
        }
        guard let values else { return false }
        child?.finish()
        if let interval { Self.metrics.endInterval("Workflow", interval) }
        // Sentry captures the current scope at finish. Discard an unbound
        // transaction after logout instead of attaching the next account.
        guard epoch == Telemetry.shared.accountEpoch else {
            // A verified sign-in can itself replace the account. Report only
            // that confirmation with the new identity and visible page.
            if work == .auth, result == .verified {
                Telemetry.shared.record(.auth, .verified, [
                    .resumed: values[.resumed] ?? 0, .invitation: values[.invitation] ?? 0,
                ], origin: origin, elapsed: start.duration(to: .now), provider: provider)
            }
            return true
        }
        let outcome: ResultCode
        if work == .favorites && result == .success && values[.quarantined, default: 0] > 0 {
            outcome = .quarantined
        } else if work == .favorites && result == .success && values[.retries, default: 0] > 0 {
            outcome = .recovered
        } else {
            outcome = result
        }
        span?.setTag(value: outcome.rawValue, key: "outcome")
        for (key, value) in values { span?.setData(value: value, key: key.rawValue) }
        span?.finish()
        Telemetry.shared.record(work, outcome, values, origin: origin, elapsed: start.duration(to: .now),
                                provider: provider, source: source)
        return true
    }
    deinit { finish(.interrupted) }
}
