import XCTest

/// Profile, its pages and sheets (U01-U47), and the screens before the app
/// (A01-A07): sign-in, onboarding, the catalog's loading and failure
/// surfaces. The visual sweep (cominavi/cominavi#110) shoots them in every
/// language, appearance and text size; they are not part of the UIKit
/// comparison of docs/uikit-baseline.md.
enum BaselineProfileStates {
    // MARK: Launch profiles

    /// The Profile tab of a scenario (docs/agent-debugging.md).
    ///
    /// The team scenario's plans make Needs Your Attention list the
    /// notifications that were never allowed. The row comes in once the
    /// plan list and the permission are read, and moves every row under it,
    /// so a team launch fixes the permission (not asked yet, unless `extra`
    /// names one) and waits for the row before any step.
    static func profile(_ scenario: String, extra: [String] = []) -> BaselineLaunch {
        let isTeam = scenario == "team"
        let namesPermission = extra.contains("-cominavi-notifications")
        let permission = isTeam && !namesPermission ? ["-cominavi-notifications", "not-determined"] : []
        // Without the plan list (plans offline) nothing is listed either.
        let attention: [BaselineSelector] =
            isTeam && !extra.contains("authorized") && !extra.contains("-cominavi-scenario-plans")
                ? [.id("profile-attention")] : []
        return BaselineLaunch(
            arguments: ["-cominavi-scenario", scenario, "-cominavi-ui-testing-hide-debugger"] + permission + extra,
            tab: .profile,
            ready: [.anyOf([.id("profile-account"), .id("profile-sign-in")])] + attention,
            readyTimeout: 60
        )
    }

    /// The Explore tab of a scenario whose catalog is held on a surface
    /// (`-cominavi-scenario-catalog`).
    static func heldCatalog(_ hold: String) -> BaselineLaunch {
        BaselineLaunch(
            arguments: ["-cominavi-scenario", "signed-in", "-cominavi-ui-testing-hide-debugger",
                        "-cominavi-scenario-catalog", hold],
            tab: .explore,
            ready: [.anyOf([.id("catalog-status-surface"), .id("catalog-error-surface")])],
            readyTimeout: 60
        )
    }

    static let back = BaselineSelector.id("BackButton")
    /// The Favorites rows' status and the Inbox count arrive after the root.
    static let rows = BaselineSettle(stableFor: 1.5, cap: 12)
    /// After a drag the scroll indicator fades.
    static let scrolled = BaselineSettle(stableFor: 2, cap: 12)

    /// Pushes a page from the Profile root: scrolls its row into view, taps
    /// it, and waits for the page's Back button.
    static func push(_ row: String) -> [BaselineStep] {
        [.scrollUntilVisible(.id(row)), .tap(.id(row)), .wait(back)]
    }

    // MARK: States

    static let all: [BaselineState] = root + account + pages + tools + entry

    static let root: [BaselineState] = [
        BaselineState(
            "U01-profile-team", .profileRoot, .launch(profile("team")),
            // The account row: at AX5 the Inbox row is below the screen.
            steps: [.wait(.id("profile-account"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Signed in, linked to Circle.ms, X results, inbox count"
        ),
        BaselineState(
            "U02-profile-team-middle", .profileRoot, .after("U01-profile-team"),
            steps: [.scrollUntilVisible(.id("profile-checklist"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Tool cards"
        ),
        BaselineState(
            "U03-profile-team-general", .profileRoot, .after("U02-profile-team-middle"),
            steps: [.scrollUntilVisible(.id("profile-paste-shared-location"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Notices, Color Labels, General with the Paste control"
        ),
        BaselineState(
            "U04-profile-team-end", .profileRoot, .after("U03-profile-team-general"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Storage, Support, version footer"
        ),
        BaselineState(
            "U05-profile-signed-out", .profileRoot, .launch(profile("signed-out")),
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Sign In row, footers of the turned-off sections"
        ),
        BaselineState(
            "U06-profile-signed-out-end", .profileRoot, .after("U05-profile-signed-out"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "The end of the signed-out root"
        ),
        BaselineState(
            "U07-profile-signed-in", .profileRoot, .launch(profile("signed-in")),
            steps: [.wait(.id("profile-account"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Signed in with Google only: Circle.ms not linked, X not searched"
        ),
        BaselineState(
            "U08-profile-sign-in-sheet", .profileRoot, .after("U05-profile-signed-out"),
            steps: [.tap(.id("profile-sign-in")), .wait(.id("sign-in-logo"))],
            mask: .none, layoutSensitive: true,
            note: "The sign-in sheet over Profile"
        ),
    ]

    static let account: [BaselineState] = [
        BaselineState(
            "U10-account", .profileAccount, .launch(profile("team")),
            steps: [.tap(.id("profile-account")), .wait(.id("profile-name-field"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Name, photo, sign-in methods"
        ),
        BaselineState(
            "U11-account-end", .profileAccount, .after("U10-account"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Sign Out and Delete Account"
        ),
        BaselineState(
            "U12-account-sign-out-sheet", .profileAccount, .after("U11-account-end"),
            steps: [.scrollUntilVisible(.id("profile-sign-out")), .tap(.id("profile-sign-out")),
                    .wait(.id("profile-sign-out-confirm"))],
            mask: .none, layoutSensitive: true,
            note: "Sign Out sheet"
        ),
        BaselineState(
            "U13-account-delete-sheet", .profileAccount, .after("U11-account-end"),
            steps: [.scrollUntilVisible(.id("profile-delete-account")), .tap(.id("profile-delete-account")),
                    .wait(.id("profile-delete-account-close")), .waitGone(.id("profile-delete-plans-checking"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Delete Account with plans that end"
        ),
        BaselineState(
            "U14-account-delete-plans-offline", .profileAccount,
            .launch(profile("team", extra: ["-cominavi-scenario-plans", "offline"])),
            steps: [.tap(.id("profile-account")), .wait(.id("profile-name-field")), .scrollToEnd(),
                    .scrollUntilVisible(.id("profile-delete-account")), .tap(.id("profile-delete-account")), .wait(.id("profile-delete-account-close")),
                    .waitGone(.id("profile-delete-plans-checking"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Delete Account when the plan list can't be fetched"
        ),
        BaselineState(
            "U15-account-change-photo", .profileAccount, .after("U10-account"),
            steps: [.tap(.id("profile-change-photo"))],
            mask: .none, layoutSensitive: true,
            note: "Change Photo menu"
        ),
        BaselineState(
            "U16-account-name-editing", .profileAccount, .launch(profile("team")),
            steps: [.tap(.id("profile-account")), .wait(.id("profile-name-field")),
                    .tap(.id("profile-name-field"))],
            mask: BaselineMask.none.withKeyboard, layoutSensitive: true,
            note: "The name field with the keyboard"
        ),
        BaselineState(
            "U17-profile-offline-change", .profileAccount,
            .launch(profile("team", extra: ["-cominavi-scenario-profile", "offline"])),
            steps: [.tap(.id("profile-account")), .wait(.id("profile-name-field")),
                    .tap(.id("profile-name-field")),
                    // Eight deletes clear "Mika" when the caret is at its end.
                    .type(String(repeating: "\u{8}", count: 8) + "Mika Kaede\n"), .waitKeyboardGone(), .tap(back),
                    .wait(.id("profile-account"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "A name change that waits for a connection: the account row says so"
        ),
    ]

    static let pages: [BaselineState] = [
        BaselineState(
            "U20-inbox", .profilePages, .launch(profile("team")),
            steps: push("profile-inbox"),
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Ten notifications with a conflict"
        ),
        BaselineState(
            "U21-notification-settings-authorized", .profilePages,
            .launch(profile("team", extra: ["-cominavi-notifications", "authorized"])),
            steps: push("profile-notification-settings"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U22-notification-settings-denied", .profilePages,
            .launch(profile("team", extra: ["-cominavi-notifications", "denied"])),
            steps: push("profile-notification-settings"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U23-notification-settings-not-determined", .profilePages,
            .launch(profile("team", extra: ["-cominavi-notifications", "not-determined"])),
            steps: push("profile-notification-settings"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U24-circlems-linked", .profilePages, .launch(profile("team")),
            steps: push("profile-circlems"),
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Copy Favorites to Circle.ms, linked"
        ),
        BaselineState(
            "U25-circlems-not-linked", .profilePages, .launch(profile("signed-in")),
            steps: push("profile-circlems"),
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Copy Favorites to Circle.ms, not linked"
        ),
        BaselineState(
            "U26-circlems-refused", .profilePages,
            .launch(profile("team", extra: ["-cominavi-scenario-circlems", "refused"])),
            steps: push("profile-circlems") + [.scrollUntilVisible(.id("profile-circlems-copy-now")),
                                                .tap(.id("profile-circlems-copy-now")),
                                                .scrollUntilVisible(.id("profile-circlems-sign-in-again"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Couldn't connect to Circle.ms"
        ),
        BaselineState(
            "U27-circlems-sign-in-again", .profilePages,
            .launch(profile("team", extra: ["-cominavi-scenario-circlems", "sign-in"])),
            steps: push("profile-circlems") + [.scrollUntilVisible(.id("profile-circlems-copy-now")),
                                                .tap(.id("profile-circlems-copy-now")),
                                                .scrollUntilVisible(.id("profile-circlems-sign-in-again"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Sign in to Circle.ms again"
        ),
        BaselineState(
            "U28-attention", .profilePages, .after("U27-circlems-sign-in-again"),
            // Back on Profile, the list is still scrolled down to Copy
            // Favorites to Circle.ms; at accessibility sizes the attention
            // row at the top has left the tree.
            steps: [.tap(back), .scrollToTop(), .scrollUntilVisible(.id("profile-attention")),
                    .tap(.id("profile-attention")),
                    .wait(back)],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Needs Your Attention with the Circle.ms sign-in"
        ),
        BaselineState(
            "U29-x-search-results", .profilePages, .launch(profile("team")),
            steps: push("profile-find-circles-from-x"),
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Find Circles from X, a stored result of 12 circles"
        ),
        BaselineState(
            "U30-x-search-results-end", .profilePages, .after("U29-x-search-results"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "U31-x-search-start", .profilePages, .launch(profile("x-import")),
            steps: push("profile-find-circles-from-x") + [.scrollUntilVisible(.id("x-search-username"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Find Circles from X, the form"
        ),
        BaselineState(
            "U32-x-search-review", .profilePages, .after("U31-x-search-start"),
            // Return in the field starts the search.
            // At accessibility sizes the field is under the floating Find
            // Circles button, which takes the tap. Two swipes lift it above
            // the button or past the top of the screen, and the scroll step
            // brings it back to the middle; at the end of the long form it
            // would have left the tree. At the default size the form fits
            // the screen and does not move.
            steps: [.swipe(.up), .swipe(.up), .scrollUntilVisible(.id("x-search-username")),
                    .tap(.id("x-search-username")), .type("mika_cominavi\n"),
                    .wait(.id("x-search-add"), timeout: 90)],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Review matches"
        ),
        BaselineState(
            "U33-storage", .profilePages, .launch(profile("team")),
            steps: push("profile-storage"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U34-licenses", .profilePages, .launch(profile("team")),
            steps: push("profile-licenses"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U35-licenses-end", .profilePages, .after("U34-licenses"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "U36-report-problem", .profilePages, .launch(profile("team")),
            steps: [.scrollUntilVisible(.id("profile-report-issue")), .tap(.id("profile-report-issue")),
                    .wait(.id("issue-report-send"))],
            mask: .none, settle: rows, layoutSensitive: true,
            note: "Report a Problem sheet"
        ),
        BaselineState(
            "U37-report-problem-typing", .profilePages, .after("U36-report-problem"),
            steps: [.tap(.id("issue-report-message")), .type("The map shows the wrong hall")],
            mask: BaselineMask.none.withKeyboard, layoutSensitive: true,
            note: "Report a Problem with the keyboard"
        ),
        BaselineState(
            "U38-report-problem-end", .profilePages, .after("U36-report-problem"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
    ]

    static let tools: [BaselineState] = [
        BaselineState(
            "U40-checklist", .profileTools, .launch(profile("team")),
            steps: push("profile-checklist"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U41-checklist-end", .profileTools, .after("U40-checklist"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "U42-getting-there", .profileTools, .launch(profile("team")),
            steps: push("profile-getting-there"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U43-getting-there-end", .profileTools, .after("U42-getting-there"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "U44-official-links", .profileTools, .launch(profile("team")),
            steps: push("profile-official-links"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
        BaselineState(
            "U45-official-links-end", .profileTools, .after("U44-official-links"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "U46-printable-map", .profileTools, .launch(profile("team")),
            steps: push("profile-favorite-map"),
            mask: .none, settle: BaselineSettle(stableFor: 2, cap: 20), layoutSensitive: true
        ),
        BaselineState(
            "U47-color-labels", .profileTools, .launch(profile("team")),
            steps: push("profile-favorite-color-labels"),
            mask: .none, settle: rows, layoutSensitive: true
        ),
    ]

    static let entry: [BaselineState] = [
        BaselineState(
            "A01-sign-in", .appEntry,
            .launch(BaselineLaunch(
                arguments: ["-cominavi-ui-testing-show-sign-in", "-cominavi-ui-testing-hide-debugger"],
                tab: .map, ready: [.id("sign-in-circlems")], readyTimeout: 60
            )),
            mask: .none, layoutSensitive: true,
            note: "The sign-in screen before the app"
        ),
        BaselineState(
            "A02-sign-in-end", .appEntry, .after("A01-sign-in"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "A03-explore-onboarding", .appEntry,
            .launch(BaselineLaunch(
                arguments: ["-cominavi-scenario", "team", "-cominavi-ui-testing-hide-debugger",
                            "-cominavi-ui-testing-show-explore-onboarding"],
                tab: .explore, ready: [.id("explore-zoom-onboarding-dismiss")]
            )),
            mask: .none, layoutSensitive: true,
            note: "The Explore zoom onboarding dialog"
        ),
        BaselineState(
            "A04-catalog-opening", .appEntry, .launch(heldCatalog("opening")),
            mask: .none, settle: .immediate(1), layoutSensitive: true,
            note: "Opening catalog… with a spinner"
        ),
        BaselineState(
            "A05-catalog-downloading", .appEntry, .launch(heldCatalog("downloading")),
            mask: .none, settle: .immediate(1), layoutSensitive: true,
            note: "Downloading catalog… at 37.5 %"
        ),
        BaselineState(
            "A06-catalog-failed", .appEntry, .launch(heldCatalog("failed")),
            mask: .none, layoutSensitive: true,
            note: "Catalog unavailable, Try Again"
        ),
        BaselineState(
            "A07-catalog-failed-download", .appEntry, .launch(heldCatalog("failed-download")),
            mask: .none, layoutSensitive: true,
            note: "The busiest error layout: Download Again, Log Out & Reset"
        ),
    ]
}
