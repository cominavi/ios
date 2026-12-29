import Foundation
import Observation
import Sentry
import XCTest

@testable import ComiNavi

/// Guards for two app-wide policies: what a diagnostics event may carry, and
/// how the power policy hears about Low Power Mode.
final class AppPolicyGuardTests: XCTestCase {
    /// The words of a path say which request it was. Its variable parts go.
    func testRecordedURLsKeepOnlyTheirRoute() {
        let account = "0123456789abcdef0123456789abcdef"
        let plan = "9b2f6f0e-5a0c-4c43-9e55-0d9a3f6f2c11"
        let cases = [
            ("https://cominavi.net/api/v2/invitations/aB3-_xYz09Qw",
             "https://cominavi.net/api/v2/invitations/{id}"),
            ("https://cominavi.net/api/v2/invitations/abcdefghijkl/accept",
             "https://cominavi.net/api/v2/invitations/{id}/accept"),
            ("https://cominavi.net/join/abcdefghijkl?fbclid=secret",
             "https://cominavi.net/join/{id}"),
            ("cominavi://join/abcdefghijkl", "cominavi://join/{id}"),
            ("https://cominavi.net/api/v2/plans/\(plan)/members/\(account)/reinstate",
             "https://cominavi.net/api/v2/plans/{id}/members/{id}/reinstate"),
            ("https://cominavi.net/api/v2/me/circlems-favorites/109/sync",
             "https://cominavi.net/api/v2/me/circlems-favorites/{id}/sync"),
            ("https://example.com/callback?code=secret&state=secret#secret",
             "https://example.com/callback"),
            ("GET https://cominavi.net/api/v2/plans/\(plan)",
             "GET https://cominavi.net/api/v2/plans/{id}"),
            ("https://api1.circle.ms/WebCatalog/GetCircle/?wcid=123",
             "https://api1.circle.ms/WebCatalog/GetCircle/"),
            ("https://notcircle.ms/WebCatalog", "https://notcircle.ms/{id}"),
            ("Favorite sync started", "Favorite sync started"),
        ]
        for (recorded, expected) in cases {
            XCTAssertEqual(DiagnosticURLs.redacted(recorded), expected)
        }
    }

    func testBreadcrumbsSpansAndEventsKeepOnlyTheRouteOfARequest() throws {
        let url = "https://cominavi.net/api/v2/invitations/tokenSECRET1"
        let requestData: [String: Any] = [
            "url": url,
            "method": "GET",
            "status_code": 200,
            "http.query": "code=SECRET",
            "http.fragment": "SECRET",
        ]

        let breadcrumb = Breadcrumb(level: .info, category: "http")
        breadcrumb.message = url
        breadcrumb.data = requestData
        let cleanBreadcrumb = DiagnosticURLs.redact(breadcrumb)
        XCTAssertFalse(String(describing: cleanBreadcrumb.serialize()).contains("SECRET"))
        XCTAssertEqual(cleanBreadcrumb.data?["status_code"] as? Int, 200)
        XCTAssertEqual(cleanBreadcrumb.data?["method"] as? String, "GET")

        let span = SentrySDK.startTransaction(name: "test", operation: "http.client")
        span.spanDescription = "GET \(url)"
        for (key, value) in requestData { span.setData(value: value, key: key) }
        XCTAssertTrue(String(describing: span.data).contains("SECRET"))
        let cleanSpan = DiagnosticURLs.redact(span)
        XCTAssertFalse(String(describing: cleanSpan.data).contains("SECRET"))
        XCTAssertEqual(cleanSpan.data["status_code"] as? Int, 200)
        XCTAssertEqual(
            cleanSpan.spanDescription,
            "GET https://cominavi.net/api/v2/invitations/{id}"
        )

        let event = Event(level: .error)
        let request = SentryRequest()
        request.url = url
        request.queryString = "code=SECRET"
        request.fragment = "SECRET"
        event.request = request
        let exception = Exception(value: "Failed: \(url)", type: "HTTPClientError")
        let mechanism = Mechanism(type: "NSError")
        mechanism.desc = "Failed: \(url)"
        mechanism.data = ["NSErrorFailingURLStringKey": url]
        exception.mechanism = mechanism
        event.exceptions = [exception]
        event.context = [
            "user info": ["NSErrorFailingURLStringKey": url, "nested": ["urls": [url]]],
            "response": ["status_code": 500],
        ]
        let cleanEvent = DiagnosticURLs.redact(event)
        XCTAssertFalse(String(describing: cleanEvent.serialize()).contains("SECRET"))
        XCTAssertEqual(cleanEvent.context?["response"]?["status_code"] as? Int, 500)
    }

    /// A failed X import is reported to Sentry. The report says where the
    /// response broke, never who imported or what the response said: the
    /// extras carry no `twitter_user_name` and no `response_body`.
    func testFollowingImportFailureEventHasActionableNonPIIDiagnostics() throws {
        let context = DecodingError.Context(
            codingPath: [FixtureCodingKey(stringValue: "importedAt")],
            debugDescription: "Expected an RFC 3339 timestamp."
        )
        let event = AppDiagnostics.followingImportFailureEvent(
            DecodingError.dataCorrupted(context),
            stage: "completion_decode",
            eventName: "done",
            dataByteCount: 481
        )

        XCTAssertEqual(event.message?.formatted, "The X following import response was invalid at completion_decode.")
        let extra = try XCTUnwrap(event.extra)
        XCTAssertEqual(extra["coding_path"] as? String, "importedAt")
        XCTAssertEqual(extra["data_byte_count"] as? Int, 481)
        XCTAssertNil(extra["twitter_user_name"])
        XCTAssertNil(extra["response_body"])
        XCTAssertEqual(
            Set(extra.keys),
            ["error_type", "stream_event", "data_byte_count", "coding_path", "debug_description"],
            "A new extra must not carry the user's account or the response"
        )
    }

    /// The system posts `NSProcessInfoPowerStateDidChange` on a global queue.
    /// The policy is main-actor state, so it must hop to the main actor
    /// before it reads or publishes the change.
    @MainActor
    func testPowerStateNotificationPostedOffTheMainThreadUpdatesThePolicy() async {
        let source = StubPowerStateSource(isLowPowerModeEnabled: false)
        let notificationCenter = NotificationCenter()
        let policy = AppPowerPolicy(source: source, notificationCenter: notificationCenter)
        XCTAssertFalse(policy.isLowPowerModeEnabled)

        source.isLowPowerModeEnabled = true
        await postOffTheMainThread(notificationCenter, until: policy)
        XCTAssertTrue(policy.isLowPowerModeEnabled)

        source.isLowPowerModeEnabled = false
        await postOffTheMainThread(notificationCenter, until: policy)
        XCTAssertFalse(policy.isLowPowerModeEnabled)
    }

    /// A Debug or Staging build takes the power condition from a launch
    /// argument, so the simulator can measure Low Power Mode and heat.
    func testALaunchArgumentForcesThePowerCondition() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "power-override-\(UUID().uuidString)"))
        XCTAssertNil(PowerConditionOverride.isLowPowerModeEnabled(defaults))
        XCTAssertNil(PowerConditionOverride.thermalState(defaults))
        defaults.set(true, forKey: PowerConditionOverride.lowPowerModeKey)
        defaults.set("serious", forKey: PowerConditionOverride.thermalStateKey)
        XCTAssertEqual(PowerConditionOverride.isLowPowerModeEnabled(defaults), true)
        XCTAssertEqual(PowerConditionOverride.thermalState(defaults), .serious)
        defaults.set("warm", forKey: PowerConditionOverride.thermalStateKey)
        XCTAssertNil(PowerConditionOverride.thermalState(defaults))
    }

    /// The map keeps the screen's rate on a hot iPhone and draws 30 frames
    /// per second only when the heat is critical. It keeps the coast and
    /// animated zoom.
    @MainActor
    func testOnlyCriticalHeatCapsTheMapFrameRate() async {
        let source = StubPowerStateSource(isLowPowerModeEnabled: false)
        let notificationCenter = NotificationCenter()
        let policy = AppPowerPolicy(source: source, notificationCenter: notificationCenter)
        XCTAssertNil(policy.mapFrameRateCap)
        XCTAssertEqual(policy.preferredMapFramesPerSecond(maximum: 120), 120)

        source.thermalState = .serious
        await postOffTheMainThread(
            notificationCenter, name: ProcessInfo.thermalStateDidChangeNotification, until: policy)
        XCTAssertNil(policy.mapFrameRateCap)
        XCTAssertEqual(policy.preferredMapFramesPerSecond(maximum: 120), 120)
        XCTAssertFalse(policy.suppressesNonessentialAnimation)
        XCTAssertTrue(policy.pausesNonessentialBackdrop)

        source.thermalState = .critical
        await postOffTheMainThread(
            notificationCenter, name: ProcessInfo.thermalStateDidChangeNotification, until: policy)
        XCTAssertEqual(policy.mapFrameRateCap, AppPowerPolicy.criticalMapFramesPerSecond)

        source.thermalState = .fair
        await postOffTheMainThread(
            notificationCenter, name: ProcessInfo.thermalStateDidChangeNotification, until: policy)
        XCTAssertNil(policy.mapFrameRateCap)
        XCTAssertFalse(policy.pausesNonessentialBackdrop)
    }

    /// Low Power Mode keeps 60 frames per second, the most that iOS shows in
    /// it, and critical heat still goes below that.
    @MainActor
    func testLowPowerModeKeepsTheMapAtSixtyFramesPerSecond() {
        let source = StubPowerStateSource(isLowPowerModeEnabled: true)
        XCTAssertEqual(AppPowerPolicy(source: source).preferredMapFramesPerSecond(maximum: 120), 60)
        source.thermalState = .serious
        XCTAssertEqual(AppPowerPolicy(source: source).preferredMapFramesPerSecond(maximum: 120), 60)
        source.thermalState = .critical
        XCTAssertEqual(AppPowerPolicy(source: source).preferredMapFramesPerSecond(maximum: 120), 30)
    }

    /// Posts a power-state or thermal-state notification from a detached
    /// task and waits until the policy publishes the new state.
    @MainActor
    private func postOffTheMainThread(
        _ notificationCenter: NotificationCenter,
        name: Notification.Name = .NSProcessInfoPowerStateDidChange,
        until policy: AppPowerPolicy
    ) async {
        let changed = expectation(description: "the policy publishes the new power state")
        withObservationTracking {
            _ = policy.isLowPowerModeEnabled
            _ = policy.thermalState
        } onChange: {
            changed.fulfill()
        }
        await Task.detached {
            notificationCenter.post(name: name, object: nil)
        }.value
        await fulfillment(of: [changed], timeout: 10)
    }

    private struct FixtureCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }
}

@MainActor
private final class StubPowerStateSource: AppPowerStateProviding {
    var isLowPowerModeEnabled: Bool
    var thermalState: ProcessInfo.ThermalState

    init(isLowPowerModeEnabled: Bool, thermalState: ProcessInfo.ThermalState = .nominal) {
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalState = thermalState
    }
}
