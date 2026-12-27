import Foundation
import XCTest
@testable import ComiNavi

final class TelemetryTests: XCTestCase {
    @MainActor
    func testVisiblePathAndResumingDoNotCountPreloadsOrCancelledPops() {
        var events: [PageContext] = []
        let pages = PageTracker { events.append($0) }
        let circle = UUID(), menu = UUID()
        pages.select(.map, tab: .map)
        pages.settle()
        XCTAssertTrue(events.isEmpty)
        pages.activate(true)
        pages.settle()
        pages.select(.explore, tab: .explore)
        pages.settle()
        pages.present(circle, screen: .circle, tab: .explore, as: .push)
        pages.settle()
        pages.dismiss(circle)
        pages.present(circle, screen: .circle, tab: .explore, as: .push)
        pages.settle()
        pages.present(menu, screen: .menu, tab: .explore, as: .fullscreen)
        pages.settle()
        pages.activate(false)
        pages.activate(true)
        pages.settle()
        pages.dismiss(menu)
        pages.settle()
        pages.dismiss(circle)
        pages.settle()
        pages.select(.profile, tab: .profile)
        pages.settle()
        pages.present(circle, screen: .circle, tab: .explore, as: .push)
        pages.settle()
        pages.present(UUID(), screen: .pdf, tab: .profile, as: .push)
        pages.settle()
        XCTAssertEqual(events.map(\.screen), [.map, .explore, .circle, .menu, .circle, .explore, .profile, .pdf])
        XCTAssertEqual(events.last?.entry, .profile)
    }

    @MainActor
    func testRetainedTabAndInstanceAndAccountBoundary() {
        var events: [ProductScreen] = []
        let pages = PageTracker { events.append($0.screen) }
        pages.activate(true)
        pages.select(.map, tab: .map)
        let id = UUID()
        for instance in [1, 1, 2] {
            pages.present(id, screen: .circle, tab: .map, as: .push, instance: instance)
            pages.settle()
        }
        pages.select(.profile, tab: .profile)
        pages.settle()
        pages.select(.map, tab: .map)
        pages.settle()
        pages.select(.signIn, tab: nil)
        pages.settle()
        pages.select(.map, tab: .map)
        pages.settle()
        XCTAssertEqual(events, [.circle, .circle, .profile, .circle, .signIn, .map])
    }

    func testColdRestoreSwitchAndSignOutAreOrdered() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var identity = AppTrackIdentityCoordinator(defaults: defaults)
        var actions: [String] = []
        func sync(_ id: String?, restoring: Bool = false) {
            identity.sync(publicUserID: id, legacyUserID: "never", restoring: restoring, persistedID: "A",
                          onSentryUser: { actions.append($0 ?? "clear") },
                          onPostHogIdentify: { actions.append("identify " + $0) },
                          onPostHogReset: { actions.append("reset") })
        }
        sync(nil)
        sync("A")
        identity = AppTrackIdentityCoordinator(defaults: defaults)
        sync(nil, restoring: true)
        sync("B")
        sync("B")
        sync(nil)
        sync(nil)
        XCTAssertEqual(actions, ["clear", "A", "identify A", "reset", "B", "identify B", "B", "clear", "reset", "clear"])
    }

    func testEveryIntentFiltersSensitiveValuesForBothSinks() {
        let input: [String: Any] = ["plan_id": "CANARY", "public_circle_id": "CANARY", "memo": "CANARY",
                                    "provider": "CANARY", "source": "CANARY", "event_number": 109, "color": 1]
        for intent in AppTrack.UserIntent.allCases {
            let event = AppTrack.userIntentPostHogEvent(intent, data: input)
            let crumb = AppTrack.userIntentBreadcrumb(intent, data: input)
            XCTAssertFalse(String(describing: event).contains("CANARY"))
            XCTAssertFalse(String(describing: crumb.data).contains("CANARY"))
            XCTAssertNil(crumb.data?["color"])
            XCTAssertNil(event.properties["event_number"])
            XCTAssertEqual(event.properties["comiket_no"] as? Int, 109)
        }
    }

    @MainActor
    func testBackgroundWorkKeepsOriginAndOnlyFinishesOnce() {
        Telemetry.shared.show(.init(screen: .pdf, tab: .profile))
        let task = Workflow(.pdf)
        Telemetry.shared.show(.init(screen: .map, tab: .map))
        XCTAssertEqual(task.origin.screen, .pdf)
        XCTAssertTrue(task.finish(.ready))
        XCTAssertFalse(task.finish(.failed))
        XCTAssertEqual(ResultCode.failure(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(ResultCode.failure(CancellationError()), .cancelled)
    }
}
