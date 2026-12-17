import Foundation

/// What an Inbox row says, in Profile's words: who did what on the first
/// line, then where: the plan, the circle and its space.
///
/// "Ren marked 2 bought" / "Team C104 · Sakura Works · Day 1 A01a".
struct InboxRowPresentation: Equatable {
    let headline: String
    let location: String
    let isConflict: Bool

    /// A circle as the open catalog names it.
    struct Circle: Equatable {
        let name: String
        /// "Day 1 A01a", when the catalog places the circle.
        let place: String?
    }

    static func make(
        item: SharedPlanNotificationDisplayItem,
        planName: String?,
        memberName: (String) -> String?,
        signedInUserID: String?,
        circle: Circle?
    ) -> InboxRowPresentation {
        let notification = item.primary
        let key = SharedPlanNotificationLocalizationKey(rawValue: notification.i18nKey)
        let headline: String
        switch notification.payload {
        case .operation(let operation) where notification.payloadVersion == 1:
            // The actor goes by name even when it is the signed-in person,
            // since a change from their other device reads naturally that way.
            let actor = personName(
                userID: operation.actorUserID,
                memberName: memberName,
                signedInUserID: signedInUserID,
                you: nil
            )
            let purchase = item.notifications.lazy.compactMap { notification -> SharedPlanOperationNotificationPayload? in
                guard case .operation(let payload) = notification.payload,
                      payload.operationType == .needCreate
                else { return nil }
                return payload
            }.first
            headline = Self.headline(
                key: key,
                actor: actor,
                actorUserID: operation.actorUserID,
                payload: (item.isCircleAndPurchaseAddition ? purchase?.payload : nil) ?? operation.payload,
                isCircleAndPurchase: item.isCircleAndPurchaseAddition,
                buyer: { userID in
                    if userID == signedInUserID { return .you }
                    return memberName(userID)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        .nilIfEmpty
                        .map(Buyer.named)
                }
            )
        case .conflict:
            headline = String(localized: "A change in this plan needs review", table: "Profile")
        default:
            headline = String(localized: "Plan activity", table: "Profile")
        }
        return InboxRowPresentation(
            headline: headline,
            location: location(planName: planName, circle: circle),
            isConflict: key == .conflict
        )
    }

    /// The person's name in the plan, `you` for the signed-in person when
    /// given, or "A member" for someone the plan no longer lists.
    static func personName(
        userID: String,
        memberName: (String) -> String?,
        signedInUserID: String?,
        you: String?
    ) -> String {
        if let you, userID == signedInUserID { return you }
        if let name = memberName(userID)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return String(localized: "A member", table: "Profile")
    }

    /// Who a buyer allocation names: the signed-in person, or a member the
    /// plan lists by name.
    enum Buyer: Equatable {
        case you
        case named(String)

        var name: String {
            switch self {
            case .you: String(localized: "you", table: "Profile")
            case .named(let name): name
            }
        }
    }

    static func headline(
        key: SharedPlanNotificationLocalizationKey?,
        actor: String,
        actorUserID: String? = nil,
        payload: [String: SharedPlanJSONValue],
        isCircleAndPurchase: Bool,
        buyer: (String) -> Buyer? = { _ in nil }
    ) -> String {
        let quantity = payload["quantity"]?.integerValue.map(Int.init)
        switch key {
        case .circlePresence:
            return payload["state"]?.stringValue == "removed"
                ? String(localized: "\(actor) removed a circle", table: "Profile")
                : String(localized: "\(actor) added a circle", table: "Profile")
        case .circleResolveParent:
            return String(localized: "\(actor) chose what to keep for a circle", table: "Profile")
        case .circleMemoSplice:
            return String(localized: "\(actor) edited a circle memo", table: "Profile")
        case .needCreate:
            if isCircleAndPurchase {
                return String(localized: "\(actor) added a circle and a purchase", table: "Profile")
            }
            if let item = payload["itemName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !item.isEmpty
            {
                return String(localized: "\(actor) added “\(item)”", table: "Profile")
            }
            return String(localized: "\(actor) added a purchase", table: "Profile")
        case .needDelete:
            return String(localized: "\(actor) removed a purchase", table: "Profile")
        case .needResolveParent:
            return String(localized: "\(actor) chose what to keep for a purchase", table: "Profile")
        case .needWantedQuantity:
            if let wanted = payload["wantedQuantity"]?.integerValue.map(Int.init) {
                return String(localized: "\(actor) changed the wanted quantity to \(wanted)", table: "Profile")
            }
            return String(localized: "\(actor) changed the wanted quantity", table: "Profile")
        case .needBuyerAllocation:
            guard let quantity, let buyerID = payload["buyerUserID"]?.stringValue else {
                return String(localized: "\(actor) changed who buys a purchase", table: "Profile")
            }
            return allocationHeadline(
                actor: actor,
                isOwnAllocation: buyerID == actorUserID,
                // A buyer the plan no longer lists is not named: "A member
                // assigned 1 to A member" said nothing.
                buyer: buyer(buyerID),
                quantity: quantity
            )
        case .needFulfilledQuantity:
            // The service keeps the bought count as a total, so 0 takes
            // back an earlier "bought".
            if let bought = payload["fulfilledQuantity"]?.integerValue.map(Int.init) {
                return bought == 0
                    ? String(localized: "\(actor) marked this not bought", table: "Profile")
                    : String(localized: "\(actor) marked \(bought) bought", table: "Profile")
            }
            return String(localized: "\(actor) updated what's bought", table: "Profile")
        case .circleCommunicationSet:
            return String(localized: "\(actor) updated a circle's status", table: "Profile")
        case .conflict:
            return String(localized: "A change in this plan needs review", table: "Profile")
        case nil:
            return String(localized: "Plan activity", table: "Profile")
        }
    }

    /// A buyer allocation sets how many the buyer takes, as a total: someone
    /// who sets their own says they will buy, and 0 takes a buyer off.
    static func allocationHeadline(
        actor: String,
        isOwnAllocation: Bool,
        buyer: Buyer?,
        quantity: Int
    ) -> String {
        if isOwnAllocation {
            if buyer == .you {
                return quantity == 0
                    ? String(localized: "You're no longer buying this", table: "Profile")
                    : String(localized: "You'll buy \(quantity)", table: "Profile")
            }
            return quantity == 0
                ? String(localized: "\(actor) is no longer buying this", table: "Profile")
                : String(localized: "\(actor) will buy \(quantity)", table: "Profile")
        }
        guard let buyer else {
            return String(localized: "\(actor) changed who buys a purchase", table: "Profile")
        }
        return quantity == 0
            ? String(localized: "\(actor) took \(buyer.name) off this purchase", table: "Profile")
            : String(localized: "\(actor) assigned \(quantity) to \(buyer.name)", table: "Profile")
    }

    /// The plan, then the circle and its place, with one separator: the
    /// one the language uses elsewhere in Profile, "・" in Japanese.
    static func location(planName: String?, circle: Circle?) -> String {
        let plan = planName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [
            (plan?.isEmpty == false ? plan : nil) ?? String(localized: "Shared Plan", table: "Profile"),
            circle?.name,
            circle?.place,
        ]
        return ProfileFormatting.joined(parts.compactMap { $0 })
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
