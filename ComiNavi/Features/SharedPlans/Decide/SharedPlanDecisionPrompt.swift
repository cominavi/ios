import Foundation

/// What the Decide sheet asks (design §3.6, §5.7): a question with names
/// and values, one sentence about what happened, and the answers, each with
/// who set it or what it does. A pure function of the board, so the same
/// disagreement reads the same wherever it opens.
struct SharedPlanDecisionPrompt: Equatable {
    /// What one answer writes.
    enum Action: Equatable, Sendable {
        /// Over-claimed: this buyer keeps the want, the others' unbought
        /// claims are lowered.
        case keepBuyer(String)
        /// Over-claimed, for the wanter: raise the quantity to cover every
        /// claim.
        case wantEvery(Int)
        /// Bought twice at once: write this count, which depends on both.
        case settleBoughtCount(Int)
        /// Keep one candidate's value.
        case selectCandidate(changeHash: String)
        /// Added twice: keep the oldest copy and both lists, with the
        /// chosen value for each overlapping field.
        case combine
    }

    struct Choice: Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let subtitle: String?
        /// The faces leading the row; empty for a value nobody owns.
        let faceUserIDs: [String]
        let action: Action
    }

    /// For a circle or want added twice with values that differ: one
    /// question per value, all answered before the lists combine.
    struct ValueQuestion: Equatable, Identifiable, Sendable {
        var id: String { conflict.conflictID }
        let conflict: SharedPlanDocumentConflict
        let title: String
        let choices: [Choice]
    }

    let id: String
    let question: String
    let detail: String?
    let choices: [Choice]
    let valueQuestions: [ValueQuestion]

    /// The names of the item and circle the question is about.
    struct Subject: Equatable, Sendable {
        let itemName: String?
        let circleName: String

        /// The thing the question names: the item, or the circle.
        var name: String { itemName ?? circleName }
    }

    // MARK: Person decisions

    static func make(
        _ decision: SharedPlanBoard.Decision,
        board: SharedPlanBoard,
        subject: Subject,
        nestedConflicts: [SharedPlanDocumentConflict] = []
    ) -> SharedPlanDecisionPrompt {
        let want = decision.needID.flatMap { needID in
            board.circle(decision.wcID)?.items.flatMap(\.wants).first { $0.needID == needID }
        }
        let candidates = decision.conflict?.candidates ?? []
        let time = decision.happenedAt.map(whenText)
        let me = board.me
        func name(_ userID: String) -> String { SharedPlanText.name(userID, in: board) }
        func ownerIsMe() -> Bool { want?.requesterUserID == me }
        let owner = want.map { name($0.requesterUserID) } ?? ""
        let item = subject.name

        switch decision.kind {
        case .overClaimed(let buyerIDs):
            let question = ownerIsMe()
                ? String(localized: "Who's buying your \(item)?", table: "SharedPlans", comment: "Decide: two people said they would buy your item")
                : String(localized: "Who's buying \(owner)'s \(item)?", table: "SharedPlans", comment: "Decide: two people said they would buy someone's item; the first argument is the person who wants it")
            let names = list(buyerIDs.map(name))
            var sentences = [time.map {
                String(localized: "\(names) each said they'd buy it \($0).", table: "SharedPlans", comment: "Decide: what happened; the second argument is when, like \"at 11:05\"")
            } ?? String(localized: "\(names) each said they'd buy it.", table: "SharedPlans", comment: "Decide: what happened")]
            if let want {
                sentences.append(ownerIsMe()
                    ? String(localized: "You want \(want.wanted).", table: "SharedPlans", comment: "Decide: how many copies you want")
                    : String(localized: "\(owner) wants \(want.wanted).", table: "SharedPlans", comment: "Decide: how many copies a person wants"))
            }
            var choices = buyerIDs.map { buyer -> Choice in
                let others = buyerIDs.filter { $0 != buyer }
                let subtitle: String
                if others.count == 1, let other = others.first {
                    subtitle = other == me
                        ? String(localized: "Your claim is removed", table: "SharedPlans", comment: "Decide: choosing this person removes your claim")
                        : String(localized: "\(name(other))'s claim is removed", table: "SharedPlans", comment: "Decide: choosing this person removes the other person's claim")
                } else {
                    subtitle = String(localized: "The others' claims are removed", table: "SharedPlans", comment: "Decide: choosing this person removes everyone else's claim")
                }
                return Choice(
                    id: "buyer.\(buyer)",
                    title: name(buyer),
                    subtitle: subtitle,
                    faceUserIDs: [buyer],
                    action: .keepBuyer(buyer)
                )
            }
            if let want, want.claimed <= SharedPlanWritePlanner.maximumQuantity {
                choices.append(Choice(
                    id: "every",
                    title: buyerIDs.count == 2
                        ? String(localized: "Both", table: "SharedPlans", comment: "Decide: keep both buyers")
                        : String(localized: "All of Them", table: "SharedPlans", comment: "Decide: keep every buyer"),
                    subtitle: ownerIsMe()
                        ? String(localized: "I want \(want.claimed)", table: "SharedPlans", comment: "Decide: keeping every buyer raises how many you want to this")
                        : String(localized: "\(owner) wants \(want.claimed).", table: "SharedPlans", comment: "Decide: how many another person wants"),
                    faceUserIDs: buyerIDs,
                    action: .wantEvery(want.claimed)
                ))
            }
            return SharedPlanDecisionPrompt(
                id: decision.id,
                question: question,
                detail: paragraph(sentences),
                choices: choices,
                valueQuestions: []
            )

        case let .boughtCount(base, countBoth):
            let question = ownerIsMe()
                ? String(localized: "How many of your \(item) were bought?", table: "SharedPlans", comment: "Decide: two people recorded buying your item at once")
                : String(localized: "How many of \(owner)'s \(item) were bought?", table: "SharedPlans", comment: "Decide: two people recorded buying someone's item at once")
            let actors = unique(candidates.map(\.actorUserID))
            let detail: String
            if actors.count == 1, let actor = actors.first {
                detail = time.map {
                    String(localized: "\(name(actor)) recorded it on two devices \($0).", table: "SharedPlans", comment: "Decide: one person recorded a purchase on two devices at once; the second argument is when, like \"at 11:05\"")
                } ?? String(localized: "\(name(actor)) recorded it on two devices at once.", table: "SharedPlans", comment: "Decide: one person recorded a purchase on two devices at once")
            } else {
                let names = list(actors.map(name))
                detail = time.map {
                    String(localized: "\(names) each recorded buying it \($0).", table: "SharedPlans", comment: "Decide: two people recorded a purchase at once; the second argument is when, like \"at 11:05\"")
                } ?? String(localized: "\(names) each recorded buying it.", table: "SharedPlans", comment: "Decide: two people recorded a purchase at once")
            }
            var sentences = [detail]
            if let want {
                sentences.append(ownerIsMe()
                    ? String(localized: "You want \(want.wanted).", table: "SharedPlans", comment: "Decide: how many copies you want")
                    : String(localized: "\(owner) wants \(want.wanted).", table: "SharedPlans", comment: "Decide: how many copies a person wants"))
            }
            let deltas = candidates.compactMap { candidate -> String? in
                guard let value = intValue(candidate.value) else { return nil }
                let delta = value - base
                return "\(name(candidate.actorUserID)) \(delta >= 0 ? "+" : "−")\(abs(delta))"
            }
            var choices = [Choice(
                id: "count-both",
                title: String(localized: "Count Both: \(countBoth)", table: "SharedPlans", comment: "Decide: count every recorded purchase"),
                subtitle: deltas.joined(separator: SharedPlanText.separator),
                faceUserIDs: actors,
                action: .settleBoughtCount(countBoth)
            )]
            for group in valueGroups(candidates) {
                guard let value = intValue(group.value) else { continue }
                let recorders = unique(group.candidates.map(\.actorUserID))
                let subtitle = group.candidates.count > 1
                    ? String(localized: "\(list(recorders.map(name))) recorded the same purchase", table: "SharedPlans", comment: "Decide: these people recorded the same copies")
                    : String(localized: "Recorded by \(list(recorders.map(name)))", table: "SharedPlans", comment: "Decide: who recorded this count")
                choices.append(Choice(
                    id: "value.\(group.candidates[0].changeHash)",
                    title: String(localized: "\(value) bought", table: "SharedPlans", comment: "Decide: this many copies were bought"),
                    subtitle: subtitle,
                    faceUserIDs: recorders,
                    action: .selectCandidate(changeHash: group.candidates[0].changeHash)
                ))
            }
            return SharedPlanDecisionPrompt(
                id: decision.id,
                question: question,
                detail: paragraph(sentences),
                choices: choices,
                valueQuestions: []
            )

        case .wantedCount:
            let question = ownerIsMe()
                ? String(localized: "How many do you want?", table: "SharedPlans", comment: "Decide: your quantity was changed twice at once")
                : String(localized: "How many does \(owner) want?", table: "SharedPlans", comment: "Decide: a person's quantity was changed twice at once")
            return valuePrompt(
                decision,
                question: question,
                candidates: candidates,
                time: time,
                board: board
            ) { value in
                intValue(value).map { $0.formatted() } ?? describe(value)
            }

        case .allocation(let buyer):
            let question: String
            switch (buyer == me, ownerIsMe()) {
            case (true, true):
                question = String(localized: "Are you buying your \(item)?", table: "SharedPlans", comment: "Decide: whether you are buying your own item")
            case (true, false):
                question = String(localized: "Are you buying \(owner)'s \(item)?", table: "SharedPlans", comment: "Decide: whether you are buying someone's item")
            case (false, true):
                question = String(localized: "Is \(name(buyer)) buying your \(item)?", table: "SharedPlans", comment: "Decide: whether a person is buying your item")
            case (false, false):
                question = String(localized: "Is \(name(buyer)) buying \(owner)'s \(item)?", table: "SharedPlans", comment: "Decide: whether a person is buying someone's item; the arguments are the buyer, the person who wants it, and the item")
            }
            return valuePrompt(
                decision,
                question: question,
                candidates: candidates,
                time: time,
                board: board
            ) { value in
                let quantity = intValue(value) ?? 0
                return quantity > 0
                    ? String(localized: "Yes, \(quantity)", table: "SharedPlans", comment: "Decide: yes, this person buys this many")
                    : String(localized: "No", table: "SharedPlans", comment: "Decide: no, this person does not buy it")
            }

        case .soldOut(let key):
            let what = key == "memberOutcome" ? subject.circleName : item
            return valuePrompt(
                decision,
                question: String(localized: "Is \(what) sold out?", table: "SharedPlans", comment: "Question: whether an item or circle is sold out; Decide asks it when two people disagree, and Mark as Sold Out asks it once before marking"),
                candidates: candidates,
                time: time,
                board: board
            ) { value in
                switch value {
                case .boolean(true), .string("unavailable"):
                    String(localized: "Sold Out", table: "SharedPlans", comment: "Decide: it is sold out")
                default:
                    String(localized: "Still Available", table: "SharedPlans", comment: "Decide: it is not sold out")
                }
            }

        case .pricePaid:
            return valuePrompt(
                decision,
                question: String(localized: "What did \(item) cost?", table: "SharedPlans", comment: "Decide: two people recorded different prices"),
                candidates: candidates,
                time: time,
                board: board
            ) { value in
                intValue(value).map(SharedPlanText.yen)
                    ?? String(localized: "No Price", table: "SharedPlans", comment: "Decide: no price recorded")
            }

        case .otherValue:
            return valuePrompt(
                decision,
                question: String(localized: "Which should stay?", table: "SharedPlans", comment: "Decide: two people changed the same detail at once"),
                candidates: candidates,
                time: time,
                board: board,
                describe: describe
            )

        case .addedTwice:
            let adders = unique(candidates.map(\.actorUserID))
            let names = list(adders.map(name))
            let questions = nestedConflicts.map { nested in
                ValueQuestion(
                    conflict: nested,
                    title: fieldTitle(nested.path, board: board, subject: subject),
                    choices: valueGroups(nested.candidates).map { group in
                        let setters = unique(group.candidates.map(\.actorUserID))
                        return Choice(
                            id: "value.\(group.candidates[0].changeHash)",
                            title: describeField(group.value, path: nested.path),
                            subtitle: String(localized: "Set by \(list(setters.map(name)))", table: "SharedPlans", comment: "Decide: who set this value"),
                            faceUserIDs: setters,
                            action: .selectCandidate(changeHash: group.candidates[0].changeHash)
                        )
                    }
                )
            }
            return SharedPlanDecisionPrompt(
                id: decision.id,
                question: String(localized: "\(subject.name) was added twice", table: "SharedPlans", comment: "Decide: two people added the same circle or item at once"),
                detail: String(localized: "\(names) added it at the same time. Both lists are kept; choose the details that differ.", table: "SharedPlans", comment: "Decide: what happened when a circle was added twice with different details"),
                choices: [Choice(
                    id: "combine",
                    title: String(localized: "Combine Lists", table: "SharedPlans", comment: "Decide: combine two copies of a circle into one"),
                    subtitle: nil,
                    faceUserIDs: [],
                    action: .combine
                )],
                valueQuestions: questions
            )
        }
    }

    // MARK: Automatic cases nobody settled (§3.6, 10 minutes online)

    static func make(
        _ resolution: SharedPlanBoard.AutomaticResolution,
        board: SharedPlanBoard,
        subject: Subject
    ) -> SharedPlanDecisionPrompt {
        func name(_ userID: String) -> String { SharedPlanText.name(userID, in: board) }
        let candidates = resolution.conflict.candidates
        let actors = unique(candidates.map(\.actorUserID))
        switch resolution.kind {
        case .combine:
            return SharedPlanDecisionPrompt(
                id: resolution.id,
                question: String(localized: "\(subject.name) was added twice", table: "SharedPlans", comment: "Decide: two people added the same circle or item at once"),
                detail: String(localized: "\(list(actors.map(name))) added it at the same time. Combining keeps both lists.", table: "SharedPlans", comment: "Decide: what happened when a circle was added twice"),
                choices: [Choice(
                    id: "combine",
                    title: String(localized: "Combine Lists", table: "SharedPlans", comment: "Decide: combine two copies of a circle into one"),
                    subtitle: String(localized: "Everyone's wants are kept", table: "SharedPlans", comment: "Decide: what combining does"),
                    faceUserIDs: actors,
                    action: .combine
                )],
                valueQuestions: []
            )
        case .keep, .removalStands:
            let removed = candidates.first { SharedPlanAutomaticResolver.presenceState($0.value) != "active" }
            let kept = candidates.first { SharedPlanAutomaticResolver.presenceState($0.value) == "active" }
            let remover = removed.map { name($0.actorUserID) } ?? ""
            let editor = kept.map { name($0.actorUserID) } ?? ""
            let choice: Choice? = if resolution.kind == .keep {
                kept.map {
                    Choice(
                        id: "keep",
                        title: String(localized: "Keep \(subject.name)", table: "SharedPlans", comment: "Decide: keep an item someone removed"),
                        subtitle: String(localized: "\(editor)'s change is kept", table: "SharedPlans", comment: "Decide: keeping an item keeps the change this person made to it"),
                        faceUserIDs: [$0.actorUserID],
                        action: .selectCandidate(changeHash: $0.changeHash)
                    )
                }
            } else {
                removed.map {
                    Choice(
                        id: "remove",
                        title: String(localized: "Remove \(subject.name)", table: "SharedPlans", comment: "Decide: let a removal stand"),
                        subtitle: String(localized: "\(editor) doesn't need to buy it", table: "SharedPlans", comment: "Decide: what letting the removal stand means for the person who changed it"),
                        faceUserIDs: [$0.actorUserID],
                        action: .selectCandidate(changeHash: $0.changeHash)
                    )
                }
            }
            return SharedPlanDecisionPrompt(
                id: resolution.id,
                question: resolution.kind == .keep
                    ? String(localized: "Keep \(subject.name)?", table: "SharedPlans", comment: "Decide: an item was removed while someone bought it")
                    : String(localized: "Remove \(subject.name)?", table: "SharedPlans", comment: "Decide: an item was removed while someone changed it"),
                detail: String(localized: "\(remover) removed it while \(editor) changed it.", table: "SharedPlans", comment: "Decide: what happened; the first person removed an item, the second changed it at the same time"),
                choices: choice.map { [$0] } ?? [],
                valueQuestions: []
            )
        case .equalValues:
            let first = candidates.first
            return SharedPlanDecisionPrompt(
                id: resolution.id,
                question: String(localized: "Confirm \(subject.name)", table: "SharedPlans", comment: "Decide: two people set the same value at once"),
                detail: String(localized: "\(list(actors.map(name))) set the same value at the same time.", table: "SharedPlans", comment: "Decide: what happened when two people set the same value"),
                choices: first.map {
                    [Choice(
                        id: "same",
                        title: describeField($0.value, path: resolution.conflict.path),
                        subtitle: String(localized: "Set by \(list(actors.map(name)))", table: "SharedPlans", comment: "Decide: who set this value"),
                        faceUserIDs: actors,
                        action: .selectCandidate(changeHash: $0.changeHash)
                    )]
                } ?? [],
                valueQuestions: []
            )
        }
    }

    // MARK: Helpers

    /// One choice per distinct value, with every candidate that wrote it,
    /// in the order the values first appear.
    struct ValueGroup {
        let value: SharedPlanJSONValue
        var candidates: [SharedPlanConflictCandidate]
    }

    static func valueGroups(_ candidates: [SharedPlanConflictCandidate]) -> [ValueGroup] {
        var groups: [ValueGroup] = []
        for candidate in candidates.sorted(by: { $0.changeHash < $1.changeHash }) {
            if let index = groups.firstIndex(where: { $0.value == candidate.value }) {
                groups[index].candidates.append(candidate)
            } else {
                groups.append(ValueGroup(value: candidate.value, candidates: [candidate]))
            }
        }
        return groups
    }

    private static func valuePrompt(
        _ decision: SharedPlanBoard.Decision,
        question: String,
        candidates: [SharedPlanConflictCandidate],
        time: String?,
        board: SharedPlanBoard,
        describe: (SharedPlanJSONValue) -> String
    ) -> SharedPlanDecisionPrompt {
        func name(_ userID: String) -> String { SharedPlanText.name(userID, in: board) }
        let actors = unique(candidates.map(\.actorUserID))
        let detail: String
        if actors.count == 1, let actor = actors.first {
            detail = time.map {
                String(localized: "\(name(actor)) changed it on two devices \($0).", table: "SharedPlans", comment: "Decide: one person changed something on two devices at once; the second argument is when, like \"at 11:05\"")
            } ?? String(localized: "\(name(actor)) changed it on two devices at once.", table: "SharedPlans", comment: "Decide: one person changed something on two devices at once")
        } else {
            let names = list(actors.map(name))
            detail = time.map {
                String(localized: "\(names) changed it at the same time, \($0).", table: "SharedPlans", comment: "Decide: two people changed something at once; the second argument is when, like \"at 11:05\"")
            } ?? String(localized: "\(names) changed it at the same time.", table: "SharedPlans", comment: "Decide: two people changed something at once")
        }
        let choices = valueGroups(candidates).map { group in
            let setters = unique(group.candidates.map(\.actorUserID))
            return Choice(
                id: "value.\(group.candidates[0].changeHash)",
                title: describe(group.value),
                subtitle: String(localized: "Set by \(list(setters.map(name)))", table: "SharedPlans", comment: "Decide: who set this value"),
                faceUserIDs: setters,
                action: .selectCandidate(changeHash: group.candidates[0].changeHash)
            )
        }
        return SharedPlanDecisionPrompt(
            id: decision.id,
            question: question,
            detail: detail,
            choices: choices,
            valueQuestions: []
        )
    }

    /// The field a nested value belongs to, as a short label.
    static func fieldTitle(
        _ path: [String],
        board: SharedPlanBoard,
        subject: SharedPlanDecisionPrompt.Subject
    ) -> String {
        let field = path.last ?? ""
        let parent = path.count >= 2 ? path[path.count - 2] : ""
        if parent == "buyerAllocations" {
            return String(localized: "\(SharedPlanText.name(field, in: board))'s claim", table: "SharedPlans", comment: "Decide: label of a buyer's claim when two copies differ")
        }
        if parent == "communicationState" {
            if field == "memberOutcome" {
                return String(localized: "Everything sold out", table: "SharedPlans", comment: "Decide: label of the whole-circle sold-out mark")
            }
            let hash = field.split(separator: ".", maxSplits: 1).last.map(String.init)
            let itemName = hash.flatMap { hash in
                board.circles.lazy.flatMap(\.items).first { $0.hash == hash }?.name
            } ?? subject.name
            if field.hasPrefix("pp.") {
                return String(localized: "Price of \(itemName)", table: "SharedPlans", comment: "Decide: label of a recorded price")
            }
            return String(localized: "\(itemName) sold out", table: "SharedPlans", comment: "Decide: label of an item's sold-out mark")
        }
        switch field {
        case "memo":
            return String(localized: "Notes", table: "SharedPlans", comment: "Decide: label of the circle's notes")
        case "wantedQuantity":
            return String(localized: "How many are wanted", table: "SharedPlans", comment: "Decide: label of a want's quantity")
        case "fulfilledQuantity":
            return String(localized: "How many were bought", table: "SharedPlans", comment: "Decide: label of a bought count")
        case "itemName":
            return String(localized: "Item name", table: "SharedPlans", comment: "Decide: label of an item's name")
        case "unitPrice":
            return String(localized: "Price", table: "SharedPlans", comment: "Decide: label of an item's listed price")
        default:
            return field
        }
    }

    static func describeField(_ value: SharedPlanJSONValue, path: [String]) -> String {
        let field = path.last ?? ""
        if field.hasPrefix("pp.") || field == "unitPrice", let yen = intValue(value) {
            return SharedPlanText.yen(yen)
        }
        if field.hasPrefix("so1.") || field == "memberOutcome" {
            switch value {
            case .boolean(true), .string("unavailable"):
                return String(localized: "Sold Out", table: "SharedPlans", comment: "Decide: it is sold out")
            default:
                return String(localized: "Still Available", table: "SharedPlans", comment: "Decide: it is not sold out")
            }
        }
        return describe(value)
    }

    static func describe(_ value: SharedPlanJSONValue) -> String {
        switch value {
        case .null:
            String(localized: "Nothing", table: "SharedPlans", comment: "Decide: a value that was cleared")
        case .boolean(let flag):
            flag
                ? String(localized: "Yes", table: "SharedPlans", comment: "Decide: a yes value")
                : String(localized: "No", table: "SharedPlans", comment: "Decide: no, this person does not buy it")
        case .integer(let number):
            number.formatted()
        case .string(let text):
            text.isEmpty
                ? String(localized: "Nothing", table: "SharedPlans", comment: "Decide: a value that was cleared")
                : text
        case .array, .object:
            String(localized: "Another value", table: "SharedPlans", comment: "Decide: a value that cannot be shown")
        }
    }

    static func intValue(_ value: SharedPlanJSONValue) -> Int? {
        value.integerValue.flatMap { Int(exactly: $0) }
    }

    /// Sentences run together as a paragraph: a space after a Latin full
    /// stop, none after "。", which carries its own space.
    static func paragraph(_ sentences: [String]) -> String {
        sentences.reduce("") { text, sentence in
            guard let last = text.last else { return sentence }
            return text + ("\u{3002}\u{FF01}\u{FF1F}".contains(last) ? "" : " ") + sentence
        }
    }

    static func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }

    static func unique(_ ids: [String]) -> [String] {
        var seen: [String] = []
        for id in ids where !seen.contains(id) { seen.append(id) }
        return seen
    }

    /// When it happened, as a phrase the sentence ends with: "at 11:05"
    /// today, "on Aug 10 at 22:58" another day.
    static func whenText(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return String(localized: "at \(clock)", table: "SharedPlans", comment: "Decide: when something happened today; the argument is a time like 11:05")
        }
        let day = date.formatted(.dateTime.month(.abbreviated).day())
        return String(localized: "on \(day) at \(clock)", table: "SharedPlans", comment: "Decide: when something happened on another day; the arguments are a date like Aug 10 and a time")
    }
}
