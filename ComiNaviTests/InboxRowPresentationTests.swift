@testable import ComiNavi
import XCTest

final class InboxRowPresentationTests: XCTestCase {
    private let planID = "11111111-1111-4111-8111-111111111111"
    private let me = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    private let ren = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    private let members = [
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": "Mika",
        "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb": "Ren",
    ]

    func testARowSaysWhoDidWhatAndThenWhere() throws {
        let item = try XCTUnwrap(SharedPlanNotificationDisplayItem.collapsing([
            notification(.needFulfilledQuantity, actor: ren, payload: ["wcID": .integer(9001), "fulfilledQuantity": .integer(2)]),
        ]).first)

        let row = InboxRowPresentation.make(
            item: item,
            planName: "Team C104",
            memberName: { self.members[$0] },
            signedInUserID: me,
            circle: .init(name: "Sakura Works", place: "Day 1 A01a")
        )

        XCTAssertEqual(row.headline, "Ren marked 2 bought")
        XCTAssertEqual(row.location, "Team C104 · Sakura Works · Day 1 A01a")
        XCTAssertFalse(row.isConflict)
    }

    func testABuyerAssignmentNamesTheBuyerAndSaysYouForTheSignedInPerson() throws {
        XCTAssertEqual(try allocation(by: ren, to: me, quantity: 3), "Ren assigned 3 to you")
        XCTAssertEqual(try allocation(by: me, to: ren, quantity: 1), "Mika assigned 1 to Ren")
        // A buyer the plan no longer lists is not named.
        XCTAssertEqual(try allocation(by: ren, to: "gone", quantity: 1), "Ren changed who buys a purchase")
    }

    func testSettingYourOwnAllocationSaysYouWillBuy() throws {
        XCTAssertEqual(try allocation(by: ren, to: ren, quantity: 2), "Ren will buy 2")
        // The signed-in person's own claim, from another device.
        XCTAssertEqual(try allocation(by: me, to: me, quantity: 1), "You'll buy 1")
    }

    func testAZeroAllocationTakesTheBuyerOff() throws {
        XCTAssertEqual(try allocation(by: ren, to: me, quantity: 0), "Ren took you off this purchase")
        XCTAssertEqual(try allocation(by: me, to: ren, quantity: 0), "Mika took Ren off this purchase")
        XCTAssertEqual(try allocation(by: ren, to: ren, quantity: 0), "Ren is no longer buying this")
        XCTAssertEqual(try allocation(by: me, to: me, quantity: 0), "You're no longer buying this")
    }

    func testAZeroBoughtCountTakesBackBought() {
        let headline = { (bought: Int64) in
            InboxRowPresentation.headline(
                key: .needFulfilledQuantity,
                actor: "Sora",
                payload: ["fulfilledQuantity": .integer(bought)],
                isCircleAndPurchase: false
            )
        }
        XCTAssertEqual(headline(0), "Sora marked this not bought")
        XCTAssertEqual(headline(2), "Sora marked 2 bought")
    }

    func testSomeoneThePlanNoLongerListsIsAMember() {
        XCTAssertEqual(
            InboxRowPresentation.personName(userID: "gone", memberName: { _ in nil }, signedInUserID: me, you: nil),
            "A member"
        )
        // The actor goes by name, even the signed-in person's.
        XCTAssertEqual(
            InboxRowPresentation.personName(userID: me, memberName: { self.members[$0] }, signedInUserID: me, you: nil),
            "Mika"
        )
    }

    func testLocationUsesOneSeparatorAndSkipsWhatIsUnknown() {
        XCTAssertEqual(InboxRowPresentation.location(planName: "Team C104", circle: nil), "Team C104")
        XCTAssertEqual(
            InboxRowPresentation.location(planName: " ", circle: .init(name: "Sakura Works", place: nil)),
            "Shared Plan · Sakura Works"
        )
    }

    func testAPurchaseNamesItsItemAndAConflictAsksForReview() {
        XCTAssertEqual(
            InboxRowPresentation.headline(
                key: .needCreate,
                actor: "Ren",
                payload: ["itemName": .string(" New book ")],
                isCircleAndPurchase: false
            ),
            "Ren added “New book”"
        )
        XCTAssertEqual(
            InboxRowPresentation.headline(
                key: .circlePresence,
                actor: "Ren",
                payload: ["state": .string("removed")],
                isCircleAndPurchase: false
            ),
            "Ren removed a circle"
        )
    }

    func testAPurchaseGoesByTheNameItWasAddedWith() throws {
        func headline(_ type: SharedPlanOperationType, _ payload: [String: SharedPlanJSONValue], wantedBy: String) throws -> String {
            let need = SharedPlanJSONValue.string("need-1")
            let added = notification(.needCreate, actor: ren, payload: [
                "needID": need, "itemName": .string("New book"), "requesterUserID": .string(wantedBy),
            ])
            let change = notification(type, actor: ren, payload: payload.merging(["needID": need]) { $1 })
            return InboxRowPresentation.make(
                item: try XCTUnwrap(SharedPlanNotificationDisplayItem.collapsing([change]).first),
                planName: "Team C104",
                memberName: { self.members[$0] },
                signedInUserID: me,
                circle: nil,
                purchases: InboxRowPresentation.Purchase.index([change, added])
            ).headline
        }
        XCTAssertEqual(try headline(.needDelete, [:], wantedBy: me), "Ren removed your “New book”")
        XCTAssertEqual(try headline(.needDelete, [:], wantedBy: ren), "Ren removed “New book”")
        XCTAssertEqual(
            try headline(.needBuyerAllocation, ["buyerUserID": .string(me), "quantity": .integer(2)], wantedBy: ren),
            "Ren assigned 2 of “New book” to you"
        )
        XCTAssertEqual(
            try headline(.needWantedQuantity, ["wantedQuantity": .integer(3)], wantedBy: ren),
            "Ren changed the wanted quantity of “New book” to 3"
        )
        XCTAssertEqual(
            try headline(.needFulfilledQuantity, ["fulfilledQuantity": .integer(0)], wantedBy: ren),
            "Ren marked “New book” not bought"
        )
    }

    /// The headline of one buyer allocation, built as the Inbox builds it.
    private func allocation(by actor: String, to buyer: String, quantity: Int64) throws -> String {
        let item = try XCTUnwrap(SharedPlanNotificationDisplayItem.collapsing([
            notification(
                .needBuyerAllocation,
                actor: actor,
                payload: ["quantity": .integer(quantity), "buyerUserID": .string(buyer)]
            ),
        ]).first)
        return InboxRowPresentation.make(
            item: item,
            planName: "Team C104",
            memberName: { self.members[$0] },
            signedInUserID: me,
            circle: nil
        ).headline
    }

    private func notification(
        _ type: SharedPlanOperationType,
        actor: String,
        payload: [String: SharedPlanJSONValue]
    ) -> SharedPlanNotificationItem {
        let operation = SharedPlanOperationNotificationPayload(
            v: 1,
            planID: planID,
            operationID: "22222222-2222-4222-8222-222222222222",
            operationType: type,
            actorUserID: actor,
            payload: payload,
            heads: [String(repeating: "a", count: 64)],
            membershipEpoch: 1
        )
        return SharedPlanNotificationItem(
            id: String(repeating: "e", count: 64),
            kind: .sharedPlanEvent,
            planID: planID,
            eventType: type.rawValue,
            i18nKey: String(type.rawValue.dropLast(".v1".count)),
            payloadVersion: 1,
            payload: .operation(operation),
            createdAt: Date(timeIntervalSince1970: 1_786_320_000),
            readAt: nil
        )
    }
}
