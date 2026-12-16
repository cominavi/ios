import Foundation
import Observation
import XCTest

@testable import ComiNavi

/// Guards for two app-wide policies: what a diagnostics event may carry, and
/// how the power policy hears about Low Power Mode.
final class AppPolicyGuardTests: XCTestCase {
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
