import XCTest

/// The states of the visual sweep's Explore and Shared Plans workstream
/// (cominavi/cominavi#110, "S2 sweep-plans-circle"): Explore (E) and Shared
/// Plans (P). The circle details page is C01-C36 in BaselineCircleStates.
/// Not part of the UIKit rewrite's 81-state baseline; select them with
/// `--states E,P`.
enum BaselineSweepStates {
    // MARK: Launch profiles

    static func explore(
        _ scenario: String = "team",
        day: Int = 1,
        extra: [String] = []
    ) -> BaselineLaunch {
        BaselineLaunch(
            arguments: ["-cominavi-scenario", scenario, "-cominavi-ui-testing-day", String(day)] + extra,
            tab: .explore,
            ready: [.anyOf([.id("explore-gallery"), .id("explore-list")])]
        )
    }

    static func plans(
        _ scenario: String,
        day: Int = 1,
        ready: BaselineSelector = .id("lens:all"),
        extra: [String] = []
    ) -> BaselineLaunch {
        BaselineLaunch(
            arguments: ["-cominavi-scenario", scenario, "-cominavi-ui-testing-day", String(day)] + extra,
            tab: .plans,
            ready: [ready]
        )
    }

    static func profile(_ scenario: String) -> BaselineLaunch {
        BaselineLaunch(
            arguments: ["-cominavi-scenario", scenario],
            tab: .profile,
            ready: [.id("profile-inbox")]
        )
    }

    static let scrolled = BaselineSettle(stableFor: 2, cap: 12)

    /// smycke, the first circle of Day 1 in Summer Run.
    static let firstCircle = BaselineSelector.id("circle:19016572")
    /// Summer Run's board has loaded. The decide notice is the first row at
    /// every text size; at AX5 the first circle is below the screen, and a
    /// launch that waited for it timed out.
    static var boardReady: BaselineSelector { decideNotice }
    /// smycke アクスタ: Yuki wants it and you are buying it.
    static let standRow = "item:19016572:edc9fec86a9b"

    /// The notice row of Summer Run's two open decisions; it has no identifier.
    static let decideNotice = BaselineSelector.localized(
        en: "2 items need your choice", ja: "選んでほしい項目が2件あります", zhHans: "2 个项目需要你选择",
        zhHant: "2 個項目需要你選擇", ko: "선택이 필요한 항목이 2개 있어요"
    )

    static let unsentNotice = BaselineSelector.localized(
        en: "Some changes didn't reach your friends", ja: "一部の変更がメンバーに届いていません",
        zhHans: "部分更改未送达成员", zhHant: "部分更改未送達成員", ko: "일부 변경이 멤버에게 전달되지 않았어요"
    )

    static let addAnItem = BaselineSelector.localized(
        en: "Add an Item", ja: "アイテムを追加", zhHans: "添加物品", zhHant: "加入物品", ko: "아이템 추가"
    )

    static let activityRow = BaselineSelector.localized(
        en: "Activity", ja: "アクティビティ", zhHans: "动态", zhHant: "動態", ko: "활동"
    )
    static let owesRow = BaselineSelector.localizedText(
        en: "Who Owes Whom", ja: "精算", zhHans: "谁欠谁", zhHant: "誰欠誰", ko: "정산"
    )

    static let all: [BaselineState] = exploreStates + planStates

    // MARK: Explore

    private static let listLayout = BaselineSelector.localized(en: "List", ja: "リスト", zhHans: "列表", zhHant: "清單", ko: "리스트")

    static let exploreStates: [BaselineState] = [
        BaselineState(
            "E01-explore-gallery", .sweepExplore, .launch(explore()),
            mask: .none, layoutSensitive: true,
            note: "Day 1 gallery at the default column count"
        ),
        BaselineState(
            "E02-explore-gallery-1-column", .sweepExplore,
            .launch(explore(extra: ["-cominavi-ui-testing-explore-columns", "1"])),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E03-explore-gallery-3-columns", .sweepExplore,
            .launch(explore(extra: ["-cominavi-ui-testing-explore-columns", "3"])),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E04-explore-gallery-4-columns", .sweepExplore,
            .launch(explore(extra: ["-cominavi-ui-testing-explore-columns", "4"])),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E05-explore-gallery-5-columns", .sweepExplore,
            .launch(explore(extra: ["-cominavi-ui-testing-explore-columns", "5"])),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E06-explore-gallery-scrolled", .sweepExplore, .after("E01-explore-gallery"),
            steps: [.swipe(.up, in: .id("explore-gallery")), .swipe(.up, in: .id("explore-gallery"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Cards under the bar: the scroll-edge effect"
        ),
        BaselineState(
            "E07-explore-day-2", .sweepExplore, .launch(explore(day: 2)),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E08-explore-view-options", .sweepExplore, .launch(explore()),
            steps: [.tap(.id("explore-view-options-button")), .wait(.id("explore-filter-button"))],
            mask: .none, layoutSensitive: true,
            note: "Filter…, Layout, Sort menu"
        ),
        BaselineState(
            "E09-explore-list", .sweepExplore, .after("E08-explore-view-options"),
            steps: [
                .tap(listLayout),
                .wait(.id("explore-list")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E10-explore-list-scrolled", .sweepExplore, .after("E09-explore-list"),
            steps: [.swipe(.up), .swipe(.up)],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "E11-explore-filter-sheet", .sweepExplore, .launch(explore()),
            steps: [
                .tap(.id("explore-view-options-button")),
                .tap(.id("explore-filter-button")),
                .wait(.id("explore-filter-sheet")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "E12-explore-filter-sheet-end", .sweepExplore, .after("E11-explore-filter-sheet"),
            steps: [
                .dragSheetToTop(.id("explore-filter-sheet")),
                .scrollToEnd(in: .id("explore-filter-sheet")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "E13-explore-filter-saved", .sweepExplore, .after("E11-explore-filter-sheet"),
            steps: [
                .scrollUntilVisible(.id("explore-saved-saved")),
                .tap(.id("explore-saved-saved")),
            ],
            mask: .none, layoutSensitive: false,
            note: "One filter on: Clear, the count"
        ),
        BaselineState(
            "E14-explore-filtered", .sweepExplore, .after("E13-explore-filter-saved"),
            steps: [.tap(.id("explore-filter-close")), .waitGone(.id("explore-filter-sheet"))],
            mask: .none, layoutSensitive: true,
            note: "The gallery with a filter on"
        ),
        // The four saved circles fit within the swipe budget even at
        // accessibility sizes. Remnants is last in catalog order.
        BaselineState(
            "E15-explore-list-end", .sweepExplore, .after("E14-explore-filtered"),
            steps: [
                .tap(.id("explore-view-options-button")),
                .wait(.id("explore-filter-button")),
                .tap(listLayout),
                .wait(.id("explore-list")),
                .scrollToEnd(in: .id("explore-list")),
                .wait(.id("explore-list-circle-1457")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "E16-explore-signed-out", .sweepExplore, .launch(explore("signed-out")),
            mask: .none, layoutSensitive: false
        ),
        BaselineState(
            "E17-explore-catalog-opening", .sweepExplore,
            .launch(explore(extra: ["-cominavi-scenario-catalog", "opening"])
                .waiting(for: [.id("catalog-status-surface")])),
            mask: .none, settle: BaselineSettle(stableFor: 0.5, cap: 3), layoutSensitive: true
        ),
        BaselineState(
            "E18-explore-catalog-failed", .sweepExplore,
            .launch(explore(extra: ["-cominavi-scenario-catalog", "failed-download"])
                .waiting(for: [.id("catalog-error-surface")])),
            mask: .none, layoutSensitive: true
        ),
    ]

    // MARK: Shared Plans

    static let planStates: [BaselineState] = [
        BaselineState(
            "P01-plan-board", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            mask: .none, layoutSensitive: true,
            note: "Summer Run, Day 1: notices, lens bar, first rows"
        ),
        BaselineState(
            "P02-plan-board-middle", .sweepPlans, .after("P01-plan-board"),
            steps: [.swipe(.up), .swipe(.up)],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Item rows in several statuses"
        ),
        BaselineState(
            "P03-plan-board-lower", .sweepPlans, .after("P02-plan-board-middle"),
            steps: [.swipe(.up), .swipe(.up)],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "P04-plan-board-end", .sweepPlans, .after("P03-plan-board-lower"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "P05-plan-lens-to-buy", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [.tap(.id("lens:toBuy"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P06-plan-lens-needs-buyer", .sweepPlans, .after("P05-plan-lens-to-buy"),
            steps: [.tap(.id("lens:needsBuyer"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P07-plan-item-sheet", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [
                .scrollUntilVisible(.id(standRow)),
                .tap(.id(standRow)),
                .wait(.id("shared-plan-item-more")),
            ],
            mask: .none, layoutSensitive: true,
            note: "smycke アクスタ, which you are buying"
        ),
        BaselineState(
            "P08-plan-item-more-menu", .sweepPlans, .after("P07-plan-item-sheet"),
            steps: [.tap(.id("shared-plan-item-more")), .wait(.id("trash"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P09-plan-sold-out-confirmation", .sweepPlans, .after("P07-plan-item-sheet"),
            steps: [.tap(.id("shared-plan-item-sold-out"))],
            mask: .none, settle: BaselineSettle(stableFor: 0.5, cap: 4), layoutSensitive: true
        ),
        BaselineState(
            "P10-plan-tick-undo-toast", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [
                .scrollUntilVisible(.id("\(standRow):tick")),
                .tap(.id("\(standRow):tick")),
                .wait(.id("shared-plan-undo")),
            ],
            mask: .none, settle: .immediate(1), layoutSensitive: true,
            note: "Bought: the Undo toast over the board"
        ),
        BaselineState(
            "P11-plan-decide-sheet", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [.tap(decideNotice), .wait(.id("decide-later"))],
            mask: .none, layoutSensitive: true,
            note: "Over-claimed, double-bought"
        ),
        BaselineState(
            "P12-plan-decide-next", .sweepPlans, .after("P11-plan-decide-sheet"),
            // The footer sits below the medium detent: a tap there lands
            // on the board and dismisses the sheet.
            steps: [
                .dragSheetToTop(.id("decide-later")),
                .scrollUntilVisible(.id("decide-next")),
                .tap(.id("decide-next")),
                .wait(.prefix("decide-choice-")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P13-plan-circle-screen", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [.scrollUntilVisible(firstCircle), .tap(firstCircle), .wait(.id("shared-plan-circle-page"))],
            mask: .none, layoutSensitive: true,
            note: "smycke in the plan: items, people"
        ),
        BaselineState(
            "P14-plan-add-item-sheet", .sweepPlans, .after("P13-plan-circle-screen"),
            steps: [
                .scrollUntilVisible(addAnItem),
                .tap(addAnItem),
                .wait(.id("shared-plan-add-item-name")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P15-plan-people", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [.tap(.id("shared-plan-people")), .wait(.id("shared-plan-people-screen"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P16-plan-people-end", .sweepPlans, .after("P15-plan-people"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Plan Tools, archive"
        ),
        BaselineState(
            "P17-plan-invite", .sweepPlans, .after("P15-plan-people"),
            steps: [
                .scrollUntilVisible(.id("shared-plan-invite-people")),
                .tap(.id("shared-plan-invite-people")),
                .wait(.id("shared-plan-invite-screen")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P18-plan-activity", .sweepPlans, .after("P15-plan-people"),
            steps: [
                .scrollUntilVisible(activityRow),
                .tap(activityRow),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "P19-plan-owes", .sweepPlans, .after("P15-plan-people"),
            steps: [
                .scrollUntilVisible(owesRow),
                .tap(owesRow),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
        BaselineState(
            "P20-plan-add-circles", .sweepPlans, .launch(plans("summer-run", ready: boardReady)),
            steps: [
                .scrollUntilVisible(.id("shared-plan-add-circles-button")),
                .tap(.id("shared-plan-add-circles-button")),
                .wait(.id("shared-plan-add-circles")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P21-plan-no-lease", .sweepPlans,
            .launch(plans("summer-run-no-lease", ready: boardReady)),
            mask: .none, layoutSensitive: true,
            note: "Editing off: the can't-edit notice"
        ),
        BaselineState(
            "P22-plan-unsent", .sweepPlans, .launch(plans("summer-run-unsent", ready: boardReady)),
            steps: [.wait(unsentNotice, timeout: 30)],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P23-plan-unsent-screen", .sweepPlans, .after("P22-plan-unsent"),
            steps: [.tap(.id("exclamationmark.icloud")), .wait(.id("shared-plan-unsent"))],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P24-plans-team", .sweepPlans, .launch(plans("team", ready: .id("lens:all"))),
            mask: .none, layoutSensitive: true,
            note: "Day 1 West with a conflict"
        ),
        BaselineState(
            "P25-plans-offline", .sweepPlans,
            .launch(plans(
                "team",
                ready: .anyOf([.id("shared-plan-list-try-again"), .id("shared-plan-list-unavailable")]),
                extra: ["-cominavi-scenario-plans", "offline"]
            )),
            mask: .none, settle: BaselineSettle(stableFor: 1, cap: 8), layoutSensitive: true
        ),
        BaselineState(
            "P26-plans-empty", .sweepPlans,
            .launch(plans("signed-in", ready: .anyOf([.id("shared-plan-empty-home"), .id("shared-plan-create-button")]))),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P27-plans-new-plan", .sweepPlans, .after("P26-plans-empty"),
            steps: [
                .scrollUntilVisible(.id("shared-plan-create-button")),
                .tap(.id("shared-plan-create-button")),
                .wait(.id("shared-plan-new-plan-name")),
            ],
            mask: .none, settle: BaselineSettle(stableFor: 1, cap: 8), layoutSensitive: true
        ),
        BaselineState(
            "P28-plans-signed-out", .sweepPlans,
            .launch(plans("signed-out", ready: .id("shared-plan-sign-in-button"))),
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "P29-plans-invite-sheet", .sweepPlans,
            .launch(plans("invite", ready: .anyOf([.id("shared-plan-join-button"), .id("shared-plan-join-plan-name")]))),
            mask: .none, layoutSensitive: true,
            note: "The invitation to Day 2 Kabe"
        ),
        BaselineState(
            "P31-profile-inbox", .sweepPlans, .launch(profile("team")),
            // Needs Your Attention can appear above Inbox after the first
            // snapshot and take the tap; then the Inbox title never shows
            // and the state fails instead of shooting the wrong screen.
            steps: [
                .tap(.id("profile-inbox")),
                .waitGone(.id("profile-inbox")),
                .wait(.localized(en: "Inbox", ja: "受信箱", zhHans: "收件箱", zhHant: "收件匣", ko: "받은 편지함")),
            ],
            mask: .none, settle: BaselineSettle(stableFor: 1, cap: 8), layoutSensitive: true,
            note: "Ten notifications with a conflict"
        ),
        BaselineState(
            "P32-profile-inbox-end", .sweepPlans, .after("P31-profile-inbox"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true
        ),
    ]
}
