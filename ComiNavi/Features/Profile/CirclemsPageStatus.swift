import Foundation

/// What the Circle.ms page's status card says about copying favorites: one
/// headline for the state, a line under it, how it looks, and which actions
/// it offers. Built from the copy store's state, so every state has a test.
struct CirclemsPageStatus: Equatable {
    enum Kind: Equatable {
        case copying
        case needsSignIn
        case couldNotConnect
        case didNotFinish
        case on
        case off
    }

    enum Tone: Equatable {
        /// Copying is on and nothing is wrong.
        case active
        /// Copying is off; nothing is wrong.
        case idle
        /// A copy is running.
        case busy
        /// The person may need to act.
        case warning
    }

    enum SignIn: Equatable {
        case none
        /// Signing in again may help: Circle.ms refused the connection.
        case offered
        /// Circle.ms asked for it, and copying waits for it.
        case required
    }

    let kind: Kind
    let tone: Tone
    let headline: String
    let detail: String
    /// A line in small type under the detail: what the last copy did, or
    /// when a copy that didn't finish was tried.
    let footnote: String?
    let signIn: SignIn
    /// Copy Now is on the page. It is there in every state but a Circle.ms
    /// sign-in request, which no copy can get past; while a copy runs it
    /// stays in its place, turned off.
    let offersCopyNow: Bool

    /// The card's words, line by line, for VoiceOver to announce when a
    /// copy ends: the person's focus is on the button they tapped, and the
    /// card may be off screen.
    var spokenSummary: String {
        [headline, detail, footnote].compactMap { $0 }.joined(separator: "\n")
    }

    /// Every state the card can show, dated `date`, so the card can take the
    /// height of the tallest: then a copy that starts, finishes or fails
    /// never moves the switch or Copy Now under the finger.
    static func everyState(date: Date) -> [CirclemsPageStatus] {
        typealias Outcome = CirclemsCopyStore.Outcome
        // Wide counts, so a large copy fits the room kept for its line.
        var copied = Outcome(kind: .copied, date: date, eventNumber: 0)
        copied.addedCount = 999
        copied.updatedCount = 999
        let failures: [Outcome] = CirclemsCopyStore.FailureReason.allCases.map { reason in
            var failed = Outcome(kind: .failed, date: date, eventNumber: 0)
            failed.reason = reason
            return failed
        }
        let outcomes: [Outcome?] = [nil, copied, Outcome(kind: .needsSignIn, date: date, eventNumber: 0)] + failures
        return [CirclemsPageStatus(isEnabled: true, isCopying: true, lastOutcome: nil)]
            + [true, false].flatMap { isEnabled in
                outcomes.map { CirclemsPageStatus(isEnabled: isEnabled, isCopying: false, lastOutcome: $0) }
            }
    }

    init(isEnabled: Bool, isCopying: Bool, lastOutcome: CirclemsCopyStore.Outcome?) {
        let tried = lastOutcome.map {
            String(localized: "Tried to copy \(ProfileFormatting.relativeDayAndTime($0.date))", table: "Profile")
        }
        if isCopying {
            kind = .copying
            tone = .busy
            headline = String(localized: "Copying to Circle.ms…", table: "Profile")
            detail = String(localized: "This takes a few seconds.", table: "Profile")
            footnote = nil
            signIn = .none
            offersCopyNow = true
            return
        }
        switch lastOutcome?.kind {
        case .needsSignIn:
            kind = .needsSignIn
            tone = .warning
            headline = String(localized: "Sign in to Circle.ms again", table: "Profile")
            detail = String(
                localized: "Circle.ms asked you to sign in again. Copying is paused until you do.",
                table: "Profile"
            )
            footnote = nil
            signIn = .required
            offersCopyNow = false
        case .failed:
            let reason = lastOutcome?.reason ?? .unavailable
            if reason == .circlemsConnection {
                kind = .couldNotConnect
                headline = String(localized: "Couldn't connect to Circle.ms", table: "Profile")
                signIn = .offered
            } else {
                kind = .didNotFinish
                headline = String(localized: "The last copy didn't finish", table: "Profile")
                signIn = .none
            }
            tone = .warning
            detail = reason.text
            footnote = tried
            offersCopyNow = true
        case .copied, nil:
            kind = isEnabled ? .on : .off
            tone = isEnabled ? .active : .idle
            headline = isEnabled
                ? String(localized: "Copying is on", table: "Profile")
                : String(localized: "Copying is off", table: "Profile")
            if let lastOutcome {
                // The time and the counts on lines of their own, so the
                // counts never break between "3 added," and "1 updated".
                let time = ProfileFormatting.relativeDayAndTime(lastOutcome.date)
                detail = String(localized: "Last copied \(time)", table: "Profile")
                footnote = String(
                    localized: "\(lastOutcome.addedCount) added, \(lastOutcome.updatedCount) updated",
                    table: "Profile"
                )
            } else {
                detail = isEnabled
                    ? String(localized: "Favorites you change are copied a moment later.", table: "Profile")
                    : String(localized: "Turn it on below, or copy once with Copy Now.", table: "Profile")
                footnote = nil
            }
            signIn = .none
            offersCopyNow = true
        }
    }
}
