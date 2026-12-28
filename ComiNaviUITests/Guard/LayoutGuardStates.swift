import XCTest

/// The states the layout guard checks besides those of the screenshot
/// baseline (`BaselineCatalog`, which the sweep sessions of
/// cominavi/cominavi#110 extend to Explore, Shared Plans and Profile).
///
/// A defect that a person had to point out, on a screen the baseline does not
/// reach, gets a state here that shows it, so the guard keeps catching it.
/// The ids start with `G`, so they never clash with the baseline's.
enum LayoutGuardStates {
    static let catalog: [BaselineState] = BaselineCatalog.all + all

    static let all: [BaselineState] = [
        BaselineState(
            "G01-plan-rejected-item", .sweepPlans, .after("P22-plan-unsent"),
            steps: [
                .scrollUntilVisible(.id(BaselineSweepStates.standRow)),
                .tap(.id(BaselineSweepStates.standRow)),
                .wait(.id("shared-plan-recovery-details")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "G02-plan-recovery-options", .sweepPlans, .after("G01-plan-rejected-item"),
            steps: [.tap(.id("shared-plan-recovery-details")), .wait(.id("shared-plan-unsent"))],
            mask: .none, layoutSensitive: true
        ),
        // The C109 Toolbox. The demo catalog is C104, whose edition is long
        // over, so the baseline's Profile states show no notices, tickets or
        // reminders. These show them.
        BaselineState(
            "G03-toolbox-c109-rows", .guardCases, .launch(c109Toolbox()),
            steps: [.scrollUntilVisible(.id("profile-tickets"))],
            mask: .none, settle: BaselineProfileStates.scrolled, layoutSensitive: true,
            note: "Profile: Notices with its count, Tickets and Entry"
        ),
        BaselineState(
            "G04-toolbox-c109-tickets", .guardCases, .launch(c109Toolbox()),
            steps: BaselineProfileStates.push("profile-tickets"),
            mask: .none, settle: BaselineProfileStates.rows, layoutSensitive: true,
            note: "Tickets and Entry: five tickets with their times"
        ),
        BaselineState(
            "G05-toolbox-c109-tickets-end", .guardCases, .after("G04-toolbox-c109-tickets"),
            steps: [.scrollToEnd()],
            mask: .none, settle: BaselineProfileStates.scrolled, layoutSensitive: true,
            note: "Dates, Opening Hours, Official Links"
        ),
        BaselineState(
            "G06-toolbox-c109-notices", .guardCases, .launch(c109Toolbox()),
            steps: BaselineProfileStates.push("profile-notices"),
            mask: .none, settle: BaselineProfileStates.rows, layoutSensitive: true
        ),
        BaselineState(
            "G07-toolbox-c109-reminders", .guardCases,
            .launch(c109Toolbox(extra: ["-cominavi-notifications", "authorized"])),
            steps: BaselineProfileStates.push("profile-notification-settings")
                + [.scrollUntilVisible(.id("toolbox-reminder-corporate-close"))],
            mask: .none, settle: BaselineProfileStates.scrolled, layoutSensitive: true,
            note: "Six milestones, the Day 3 exception under Corporate booths close"
        ),
        BaselineState(
            "G08-toolbox-c109-reminder-days", .guardCases, .after("G07-toolbox-c109-reminders"),
            steps: [.scrollUntilVisible(.id("toolbox-reminder-day-3"))],
            mask: .none, settle: BaselineProfileStates.scrolled, layoutSensitive: true,
            note: "Reminder Days: three days with their dates"
        ),
        BaselineState(
            "G09-plan-buyers-end", .sweepPlans, .after("P07-plan-item-sheet"),
            steps: [.scrollToEnd(), .wait(.prefix("shared-plan-buyer-count-"))],
            mask: .none, layoutSensitive: true,
            note: "The item sheet expanded to show the active buyers and quantity controls"
        ),
        BaselineState(
            "G10-circle-quick-add", .guardCases,
            .launch(BaselineCircleStates.circle("team", 9721, enrichment: true)),
            steps: [
                .scrollUntilVisible(.id("shinagaki-plan-182000000000000001-3")),
                .tap(.id("shinagaki-plan-182000000000000001-3")),
                .wait(.id("shared-plan-undo")),
                .waitGone(.id("shared-plan-undo")),
                .scrollUntilVisible(.id("shinagaki-plan-182000000000000001-4")),
            ],
            mask: .none, settle: BaselineCircleStates.scrolled, layoutSensitive: true,
            note: "The parsed list with one item already wanted and the other rows available to add"
        ),
        BaselineState(
            "G11-plan-remove-purchases", .sweepPlans, .after("P13-plan-circle-screen"),
            steps: [
                .tap(.id("shared-plan-circle-more")),
                .tap(.id("shared-plan-circle-remove")),
                .wait(.id("shared-plan-circle-confirm-removal")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Removing smycke includes the purchases Aoi recorded"
        ),
        BaselineState(
            "G12-plan-edit-item", .sweepPlans, .after("P08-plan-item-more-menu"),
            steps: [.tap(.id("shared-plan-edit-item")), .wait(.id("shared-plan-edit-name"))],
            mask: .none, layoutSensitive: true,
            note: "Edit an item only Yuki wants"
        ),
        BaselineState(
            "G13-plan-shared-wants", .sweepPlans, .after("P01-plan-board"),
            steps: [
                .scrollUntilVisible(.id("item:19016572:7335cc61ed3a")),
                .tap(.id("item:19016572:7335cc61ed3a")),
                .wait(.id("shared-plan-item-more")),
                // Drag the subtitle in the center. Pressing More opens its menu.
                .dragSheetToTop(.text("smycke")),
                .wait(.id("shared-plan-add-for-someone")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Three people want a set, including two purchased copies"
        ),
        BaselineState(
            "G14-plan-requester", .sweepPlans, .after("P14-plan-add-item-sheet"),
            steps: [.tap(.id("shared-plan-requester")), .wait(.label("Ren"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "G30-plan-from-item-list", .guardCases,
            .launch(BaselineSweepStates.plans(
                "summer-run", ready: BaselineSweepStates.boardReady,
                extra: ["-cominavi-scenario-enrichment", "YES"]
            )),
            steps: [
                .scrollUntilVisible(.id("circle:19002241")),
                .tap(.id("circle:19002241")),
                .wait(.id("shared-plan-circle-page")),
                .scrollUntilVisible(BaselineSweepStates.addAnItem),
                .tap(BaselineSweepStates.addAnItem),
                .wait(.id("shared-plan-menu-item")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "G31-plan-item-list-prefill", .guardCases, .after("G30-plan-from-item-list"),
            steps: [.tap(.id("shared-plan-menu-item"))],
            mask: .none, layoutSensitive: true
        ),
    ]

    /// The team scenario's Profile with the C109 Toolbox: the event layer
    /// preview makes the demo catalog stand for C109, three days before it.
    private static func c109Toolbox(extra: [String] = []) -> BaselineLaunch {
        BaselineProfileStates.profile(
            "team",
            extra: ["-cominavi.map.eventLayerComiket", "109", "-cominavi-scenario-date", "2026-12-26T09:00"] + extra
        )
    }
}
