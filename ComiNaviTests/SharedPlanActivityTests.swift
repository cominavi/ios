import Foundation
import Testing
@testable import ComiNavi

/// Activity reads the inbox as changes and groups them (design §5.17).
@Suite("Shared plan activity")
struct SharedPlanActivityTests {
    typealias Activity = SharedPlanActivity

    private let planID = "plan"
    private let me = "me"
    private let ren = "ren"
    private let mika = "mika"
    private let start = Date(timeIntervalSince1970: 1_723_340_000)

    @Test("A checkout at one circle is one line; another circle starts a new one")
    func groupsByActorFamilyAndCircle() {
        let first = need()
        let second = need()
        let elsewhere = need()
        let ledger = [
            create(first, wcID: 1, name: "新刊セット"),
            create(second, wcID: 1, name: "ポスター"),
            create(elsewhere, wcID: 2, name: "缶バッジ"),
        ]
        let notifications = [
            operation(.needFulfilledQuantity, actor: ren, ["wcID": 1, "needID": first, "fulfilledQuantity": 1], at: 0),
            operation(.needFulfilledQuantity, actor: ren, ["wcID": 1, "needID": second, "fulfilledQuantity": 1], at: 60),
            operation(.needFulfilledQuantity, actor: ren, ["wcID": 2, "needID": elsewhere, "fulfilledQuantity": 1], at: 120),
        ]

        let groups = Activity.groups(events(notifications, ledger: ledger))

        #expect(groups.map(\.events.count) == [1, 2])
        #expect(groups.map(\.wcIDs) == [[2], [1]])
        #expect(groups[1].itemCount() == 2)
    }

    @Test("A line about two people's wants of one item opens that item")
    func twoWantsOfOneItemTargetTheItem() {
        let yours = need()
        let theirs = need()
        let ledger = [
            create(yours, wcID: 1, name: "新刊", requester: me),
            create(theirs, wcID: 1, name: "新刊", requester: mika),
        ]
        let notifications = [
            operation(.needBuyerAllocation, actor: ren, ["wcID": 1, "needID": yours, "buyerUserID": ren, "quantity": 1], at: 0),
            operation(.needBuyerAllocation, actor: ren, ["wcID": 1, "needID": theirs, "buyerUserID": ren, "quantity": 1], at: 5),
        ]

        let groups = Activity.groups(events(notifications, ledger: ledger))

        #expect(groups.count == 1)
        #expect(groups.first?.target == .item(wcID: 1, needIDs: [yours, theirs]))
        #expect(groups.first?.isForYou == true)
    }

    @Test("Wants span circles; ten minutes apart starts a new line")
    func wantsSpanCirclesWithinTheWindow() {
        let notifications = [
            operation(.needCreate, actor: mika, ["wcID": 1, "needID": need(), "itemName": "A", "requesterUserID": mika, "wantedQuantity": 1], at: 0),
            operation(.needCreate, actor: mika, ["wcID": 2, "needID": need(), "itemName": "B", "requesterUserID": mika, "wantedQuantity": 1], at: 300),
            operation(.needCreate, actor: mika, ["wcID": 3, "needID": need(), "itemName": "C", "requesterUserID": mika, "wantedQuantity": 1], at: 300 + 601),
        ]

        let groups = Activity.groups(events(notifications, ledger: []))

        #expect(groups.map(\.events.count) == [1, 2])
        #expect(groups[1].wcIDs == [1, 2])
    }

    @Test("Decisions are never grouped")
    func decisionsStandAlone() {
        let notifications = [
            operation(.needResolveParent, actor: ren, ["wcID": 1, "needID": need()], at: 0),
            operation(.needResolveParent, actor: ren, ["wcID": 1, "needID": need()], at: 10),
        ]

        let groups = Activity.groups(events(notifications, ledger: []))

        #expect(groups.count == 2)
    }

    @Test("A claim's copies are the change from the previous claim")
    func claimQuantityIsTheChange() {
        let want = need()
        let raise = UUID()
        let ledger = [
            create(want, wcID: 1, name: "新刊セット", requester: mika, quantity: 5),
            allocation(want, buyer: ren, actor: ren, quantity: 1),
            allocation(want, buyer: ren, actor: ren, quantity: 3, id: raise),
        ]
        let notifications = [
            operation(.needBuyerAllocation, actor: ren, ["wcID": 1, "needID": want, "buyerUserID": ren, "quantity": 3], id: raise, at: 0),
        ]

        let event = events(notifications, ledger: ledger).first

        #expect(event?.kind == .buying)
        #expect(event?.copies == 2)
        #expect(event?.itemName == "新刊セット")
    }

    @Test("Taking someone's copies reads as a takeover and touches them")
    func takeoverIsRecognised() {
        let want = need()
        let lower = UUID()
        let ledger = [
            create(want, wcID: 1, name: "新刊", requester: mika),
            allocation(want, buyer: me, actor: me, quantity: 1),
            allocation(want, buyer: me, actor: ren, quantity: 0, id: lower),
            allocation(want, buyer: ren, actor: ren, quantity: 1),
        ]
        let notifications = [
            operation(.needBuyerAllocation, actor: ren, ["wcID": 1, "needID": want, "buyerUserID": me, "quantity": 0], id: lower, at: 0),
        ]

        let event = events(notifications, ledger: ledger).first

        #expect(event?.kind == .tookOver(fromUserID: me))
        #expect(event?.isForYou == true)
    }

    @Test("A removed want keeps its name from the ledger")
    func removedWantKeepsItsName() {
        let want = need()
        let ledger = [create(want, wcID: 1, name: "ボードゲーム", requester: me)]
        let notifications = [
            operation(.needDelete, actor: mika, ["wcID": 1, "needID": want], at: 0),
        ]

        let event = events(notifications, ledger: ledger).first

        #expect(event?.kind == .removed(wanterUserID: me))
        #expect(event?.itemName == "ボードゲーム")
        #expect(event?.isForYou == true)
    }

    @Test("Your own changes and settled questions are left out")
    func ownChangesAndClosedQuestionsAreLeftOut() {
        let notifications = [
            operation(.needCreate, actor: me, ["wcID": 1, "needID": need(), "itemName": "A", "requesterUserID": me, "wantedQuantity": 1], at: 0),
            conflict("open", at: 10),
            conflict("closed", at: 20),
        ]

        let events = Activity.events(
            notifications,
            planID: planID,
            ledger: [],
            me: me,
            openConflictIDs: ["open"]
        )

        #expect(events.map(\.kind) == [.needsDecision(conflictID: "open")])
    }

    @Test("A cleared mark reads as available again only after a sold-out mark")
    func clearedMarks() {
        let soldOut = UUID()
        let cleared = UUID()
        let unrelated = UUID()
        let ledger = [
            communication(key: "so1.abc", value: .boolean(true), id: soldOut),
            communication(key: "so1.abc", value: .null, id: cleared),
            communication(key: "memberOutcome", value: .null, id: unrelated),
        ]
        let notifications = [
            operation(.circleCommunicationSet, actor: ren, ["wcID": 1, "key": "so1.abc", "value": SharedPlanJSONValue.boolean(true)], id: soldOut, at: 0),
            operation(.circleCommunicationSet, actor: ren, ["wcID": 1, "key": "so1.abc", "value": SharedPlanJSONValue.null], id: cleared, at: 1),
            operation(.circleCommunicationSet, actor: ren, ["wcID": 1, "key": "memberOutcome", "value": SharedPlanJSONValue.null], id: unrelated, at: 2),
        ]

        let kinds = events(notifications, ledger: ledger).map(\.kind)

        #expect(kinds == [.soldOut, .availableAgain])
    }

    // MARK: Fixtures

    private func events(
        _ notifications: [SharedPlanNotificationItem],
        ledger: [SharedPlanBoardSource.LedgerEntry]
    ) -> [Activity.Event] {
        Activity.events(notifications, planID: planID, ledger: ledger, me: me, openConflictIDs: [])
    }

    private func need() -> UUID { UUID() }

    private func create(
        _ needID: UUID,
        wcID: Int,
        name: String,
        requester: String? = nil,
        quantity: Int = 1
    ) -> SharedPlanBoardSource.LedgerEntry {
        entry(.needCreate, actor: requester ?? mika, [
            "wcID": .integer(Int64(wcID)),
            "needID": .string(needID.uuidString),
            "requesterUserID": .string(requester ?? mika),
            "itemName": .string(name),
            "wantedQuantity": .integer(Int64(quantity)),
        ])
    }

    private func allocation(
        _ needID: UUID,
        buyer: String,
        actor: String,
        quantity: Int,
        id: UUID = UUID()
    ) -> SharedPlanBoardSource.LedgerEntry {
        entry(.needBuyerAllocation, actor: actor, [
            "wcID": .integer(1),
            "needID": .string(needID.uuidString),
            "buyerUserID": .string(buyer),
            "quantity": .integer(Int64(quantity)),
        ], id: id)
    }

    private func communication(key: String, value: SharedPlanJSONValue, id: UUID) -> SharedPlanBoardSource.LedgerEntry {
        entry(.circleCommunicationSet, actor: ren, [
            "wcID": .integer(1),
            "key": .string(key),
            "value": value,
        ], id: id)
    }

    private func entry(
        _ type: SharedPlanOperationType,
        actor: String,
        _ payload: [String: SharedPlanJSONValue],
        id: UUID = UUID()
    ) -> SharedPlanBoardSource.LedgerEntry {
        SharedPlanBoardSource.LedgerEntry(
            operationID: id,
            type: type,
            actorUserID: actor,
            payload: payload,
            timestamp: nil,
            previousValue: nil
        )
    }

    private func operation(
        _ type: SharedPlanOperationType,
        actor: String,
        _ payload: [String: Any],
        id: UUID = UUID(),
        at seconds: TimeInterval
    ) -> SharedPlanNotificationItem {
        SharedPlanNotificationItem(
            id: "event-\(id.uuidString)",
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: type.rawValue,
            i18nKey: type.rawValue,
            payloadVersion: 1,
            payload: .operation(SharedPlanOperationNotificationPayload(
                v: 1,
                planID: planID,
                operationID: id.uuidString.lowercased(),
                operationType: type,
                actorUserID: actor,
                payload: payload.mapValues(Self.json),
                heads: [],
                membershipEpoch: 1
            )),
            createdAt: start.addingTimeInterval(seconds),
            readAt: nil
        )
    }

    private func conflict(_ id: String, at seconds: TimeInterval) -> SharedPlanNotificationItem {
        SharedPlanNotificationItem(
            id: "conflict-\(id)",
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: "shared_plan.conflict.v1",
            i18nKey: "shared_plan.conflict",
            payloadVersion: 1,
            payload: .conflict(SharedPlanConflictNotificationPayload(
                v: 1,
                planID: planID,
                conflictID: id,
                path: ["circles", "1"],
                changeHashes: [],
                heads: [],
                membershipEpoch: 1
            )),
            createdAt: start.addingTimeInterval(seconds),
            readAt: nil
        )
    }

    /// A payload value as the server sends it.
    private static func json(_ value: Any) -> SharedPlanJSONValue {
        switch value {
        case let value as SharedPlanJSONValue: value
        case let value as Int: .integer(Int64(value))
        case let value as UUID: .string(value.uuidString)
        case let value as String: .string(value)
        default: .null
        }
    }
}
