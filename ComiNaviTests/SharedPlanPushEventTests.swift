import Foundation
import Testing
@testable import ComiNavi

/// A tapped push opens what it was about (design §4.2, §9 item 6).
@Suite("Shared plan push events")
struct SharedPlanPushEventTests {
    @Test("The server's payload names the plan and the event")
    func parsesTheServerPayload() {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["loc-key": "shared_plan.need.fulfilled_quantity"]],
            "cominavi": [
                "version": 1,
                "kind": "sharedPlanEvent",
                "eventID": "evt_42",
                "planID": "plan_7",
                "eventType": "shared_plan.need.fulfilled_quantity.v1",
                "payloadVersion": 1,
            ],
        ]

        #expect(SharedPlanPushEvent.parse(userInfo) == SharedPlanPushEvent(planID: "plan_7", eventID: "evt_42"))
    }

    @Test("A push with only a key has words in every language", arguments: ["en", "ja", "ko", "zh-Hans", "zh-Hant"])
    func everyServerKeyIsLocalized(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        for key in SharedPlanNotificationLocalizationKey.allCases.map(\.rawValue) {
            let text = bundle.localizedString(forKey: key, value: nil, table: nil)
            #expect(text != key && !text.isEmpty, "\(language) has no text for \(key)")
        }
    }

    @Test("Other notifications and other versions are not plan events")
    func ignoresOtherNotifications() {
        let reminder: [AnyHashable: Any] = ["cominavi": ["kind": "eventReminder", "version": 1]]
        let future: [AnyHashable: Any] = [
            "cominavi": ["version": 2, "kind": "sharedPlanEvent", "eventID": "e", "planID": "p"],
        ]

        #expect(SharedPlanPushEvent.parse(reminder) == nil)
        #expect(SharedPlanPushEvent.parse(future) == nil)
        #expect(SharedPlanPushEvent.parse([:]) == nil)
    }

    @Test("A purchase opens its item; a question opens it even once settled")
    func targetsTheItemOrTheQuestion() {
        let need = UUID()
        let purchase = notification(id: "bought", payload: .operation(SharedPlanOperationNotificationPayload(
            v: 1,
            planID: "plan",
            operationID: UUID().uuidString.lowercased(),
            operationType: .needFulfilledQuantity,
            actorUserID: "ren",
            payload: [
                "wcID": .integer(12),
                "needID": .string(need.uuidString),
                "fulfilledQuantity": .integer(1),
            ],
            heads: [],
            membershipEpoch: 1
        )))
        let question = notification(id: "question", payload: .conflict(SharedPlanConflictNotificationPayload(
            v: 1,
            planID: "plan",
            conflictID: "c1",
            path: ["circles", "12", "needs", need.uuidString, "fulfilledQuantity"],
            changeHashes: [],
            heads: [],
            membershipEpoch: 1
        )))
        let notifications = [purchase, question]

        #expect(SharedPlanActivity.target(eventID: "bought", notifications: notifications, ledger: [])
            == .item(wcID: 12, needIDs: [need]))
        #expect(SharedPlanActivity.target(eventID: "question", notifications: notifications, ledger: [])
            == .decision(wcID: 12, conflictID: "c1"))
        #expect(SharedPlanActivity.target(eventID: "missing", notifications: notifications, ledger: []) == nil)
    }

    private func notification(id: String, payload: SharedPlanNotificationPayload) -> SharedPlanNotificationItem {
        SharedPlanNotificationItem(
            id: id,
            kind: .sharedPlanEvent,
            planID: "plan",
            eventType: "shared_plan.event.v1",
            i18nKey: "shared_plan.event",
            payloadVersion: 1,
            payload: payload,
            createdAt: Date(timeIntervalSince1970: 1_723_340_000),
            readAt: nil
        )
    }
}
