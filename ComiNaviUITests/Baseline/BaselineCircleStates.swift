import XCTest

/// The 32 circle details states of docs/uikit-baseline.md (C01-C32), in the
/// order they are shot. Every page except C29 opens through hook E
/// (`-cominavi-ui-testing-open-circle`), pushed from the Explore tab.
enum BaselineCircleStates {
    // MARK: Launch profiles

    /// A circle page pushed from Explore. `enrichment` adds hook A's fake
    /// Circle.ms data (shinagaki, tags, withdrawal, a missing extension).
    static func circle(
        _ scenario: String,
        _ circleID: Int,
        enrichment: Bool = false,
        day: Int = 1,
        extra: [String] = []
    ) -> BaselineLaunch {
        BaselineLaunch(
            arguments: ["-cominavi-scenario", scenario, "-cominavi-ui-testing-day", String(day)]
                + (enrichment ? ["-cominavi-scenario-enrichment", "YES"] : [])
                + ["-cominavi-ui-testing-open-circle", String(circleID)]
                + extra,
            tab: .explore,
            ready: [.id("circle-detail-screen")]
        )
    }

    static let page = BaselineSelector.id("circle-detail-screen")

    /// After a drag: the scroll indicator stays a moment and then fades, so
    /// the screen must be still for longer than the standard half second.
    static let scrolled = BaselineSettle(stableFor: 2, cap: 12)

    // MARK: States

    static let all: [BaselineState] = basics + plans + favorites + enrichment + loading

    /// Page layouts without plans, favourites or enrichment.
    static let basics: [BaselineState] = [
        BaselineState(
            "C01-circle-bare-signed-out", .circleBasics, .launch(circle("signed-out", 9719)),
            mask: .none, layoutSensitive: true,
            note: "smycke 西あ01a: no shinagaki; header, location card, actions, empty banner, footer"
        ),
        // smycke's page is too short to scroll its header away, so the bar
        // title never appears there; 2832's long description is long enough.
        BaselineState(
            "C02-circle-bare-scrolled-title", .circleBasics, .launch(circle("signed-out", 2832)),
            // Two drags take the header away at the default size; the bar
            // shows the title only once the whole header, the action row
            // included, is under it, which takes more at the accessibility
            // sizes and on the unfolded iPhone Duo.
            steps: [.swipe(.up), .swipe(.up), .scrollUntilAbove(.id("circle-detail-header"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "假面特攻隊, signed out, header scrolled away: principal title and subtitle, scroll-edge bar"
        ),
        BaselineState(
            "C28-circle-sign-in-sheet", .circleBasics, .after("C01-circle-bare-signed-out"),
            steps: [.tap(.id("circle-shared-plan-action")), .wait(.id("sign-in-logo"))],
            mask: .none, layoutSensitive: false,
            note: "Sign-in sheet presentation"
        ),
        BaselineState(
            "C03-circle-links-signed-in", .circleBasics, .launch(circle("signed-in", 9732)),
            mask: .none, layoutSensitive: true,
            note: "KONMAI 西あ07b: X, pixiv and website chips; Add to Plan"
        ),
        BaselineState(
            "C30-circle-location-copied", .circleBasics, .after("C03-circle-links-signed-in"),
            steps: [.tap(.id("circle-location-copy-button"))],
            // The checkmark fades in for about 0.35 s and reverts after 2 s:
            // a short settle shoots it in between.
            mask: .none, settle: BaselineSettle(stableFor: 0.3, cap: 1.5), layoutSensitive: false,
            note: "Copied: green checkmark, shot before it reverts after 2 s"
        ),
        BaselineState(
            "C23-circle-cover-lightbox", .circleBasics, .after("C03-circle-links-signed-in"),
            steps: [.tap(.id("circle-cover-lightbox-button")), .wait(.id("shinagaki-lightbox"))],
            mask: .none, layoutSensitive: false,
            note: "Single-image lightbox (blank template cut)"
        ),
        BaselineState(
            "C04-circle-links-signed-in-end", .circleBasics, .after("C03-circle-links-signed-in"),
            steps: [.scrollToEnd()],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "About, footer, bottom inset over the tab bar"
        ),
        BaselineState(
            "C13-circle-combined-ab", .circleBasics, .launch(circle("team", 57)),
            mask: .none, layoutSensitive: true,
            note: "やんやんよ 東Ａ29ab (57+58; hook E takes the first id)"
        ),
        BaselineState(
            "C14-circle-long-name", .circleBasics, .launch(circle("signed-in", 3608)),
            mask: .none, layoutSensitive: true,
            note: "Full-width name beside the cut"
        ),
        BaselineState(
            "C15-circle-long-pen-name", .circleBasics,
            .launch(circle("signed-in", 14921, day: 2)),
            mask: .none, layoutSensitive: true,
            note: "Day 2 イ15b, long full-width pen name"
        ),
        BaselineState(
            "C16-circle-long-description", .circleBasics, .launch(circle("signed-in", 2832)),
            steps: [.scrollUntilVisible(.id("circle-data-sources-button"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "992-character description"
        ),
        BaselineState(
            "C17-circle-no-links", .circleBasics, .launch(circle("signed-in", 19)),
            mask: .none, layoutSensitive: false,
            note: "No X row, no chips, empty banner"
        ),
    ]

    /// Shared Plans on the page.
    static let plans: [BaselineState] = [
        BaselineState(
            "C05-circle-in-plan", .circlePlans, .launch(circle("summer-run", 9719)),
            mask: .none, layoutSensitive: true,
            note: "In Plan action"
        ),
        BaselineState(
            "C06-circle-in-plan-section", .circlePlans, .after("C05-circle-in-plan"),
            steps: [.scrollUntilVisible(.id("circle-plan-open"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "In Summer Run section"
        ),
        BaselineState(
            "C07-circle-in-plan-menu", .circlePlans, .after("C05-circle-in-plan"),
            // At AccessibilityXL the action is below the tab bar. It arrives
            // a moment after the page, and a scroll that does not find it
            // yet would drag.
            steps: [
                .wait(.id("circle-in-plan-action")),
                .scrollUntilVisible(.id("circle-in-plan-action")),
                .tap(.id("circle-in-plan-action")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Add an Item, Open in <plan>, Remove from Plan… (disabled: smycke has a bought item)"
        ),
        // smycke has a bought item, so its "Remove from Plan…" is disabled;
        // サボタージェスト 9724 is in Summer Run with nobody buying yet.
        BaselineState(
            "C08-circle-remove-from-plan-dialog", .circlePlans, .launch(circle("summer-run", 9724)),
            steps: [
                .tap(.id("circle-in-plan-action")),
                .tap(.localized(en: "Remove from Plan…", ja: "プランから外す…", zhHans: "移出计划…", zhHant: "移出計畫…", ko: "플랜에서 내보내기…")),
                .wait(.localized(en: "Remove from Plan", ja: "プランから外す", zhHans: "移出计划", zhHant: "移出計畫", ko: "플랜에서 내보내기")),
            ],
            mask: .none, layoutSensitive: false,
            note: "Remove サボタージェスト from Summer Run?"
        ),
        BaselineState(
            "C29-circle-from-plan", .circlePlans,
            .launch(BaselineLaunch(
                arguments: ["-cominavi-scenario", "summer-run", "-cominavi-ui-testing-day", "1"],
                tab: .plans,
                ready: [.id("circle:19016572")]
            )),
            steps: [
                .tap(.id("circle:19016572")),
                .tap(.id("shared-plan-circle-page")),
                .wait(page),
            ],
            mask: .none, layoutSensitive: false,
            note: "Pushed from the plan board: no plan control"
        ),
    ]

    /// The team scenario adds the "In Day 1 West" plan section a moment
    /// after the page is up, above the favourite settings: wait for it, or
    /// the settings look visible before they are pushed down.
    static let favoriteSettingsSteps: [BaselineStep] = [
        .wait(.id("circle-plan-open")),
        .scrollUntilVisible(.id("circle-user-plan-section")),
    ]

    /// Favourite and the user's own plan section.
    static let favorites: [BaselineState] = [
        BaselineState(
            "C09-circle-favorite-settings", .circleFavorites, .launch(circle("team", 9720)),
            steps: favoriteSettingsSteps,
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "GLOOMY SUNDAY, orange favourite: status row, colour strip, private note"
        ),
        BaselineState(
            "C10-circle-favorite-note-focused", .circleFavorites, .after("C09-circle-favorite-settings"),
            steps: [
                // A no-op where C09 leaves the note in view; at
                // AccessibilityXL in Japanese the favourite section is taller
                // than the screen, C09 stops at its top, and the note is below.
                .scrollUntilVisible(.id("circle-private-note")),
                .tap(.id("circle-private-note")),
                .type("memo"),
            ],
            mask: BaselineMask.none.withKeyboard, layoutSensitive: true,
            note: "The note above the keyboard"
        ),
        BaselineState(
            "C11-circle-favorite-custom-label", .circleFavorites,
            .launch(circle("team", 9720, extra: ["-cominavi.favorite-color-labels.v1", #"{ 1 = "Must buy"; }"#])),
            steps: favoriteSettingsSteps,
            mask: .none, settle: scrolled, layoutSensitive: false,
            note: "Badge with a custom label, from the argument domain"
        ),
    ]

    /// Hook A's fake Circle.ms enrichment.
    static let enrichment: [BaselineState] = [
        BaselineState(
            "C12-circle-plan-unavailable", .circleEnrichment, .launch(circle("team", 9723, enrichment: true)),
            mask: .none, layoutSensitive: true,
            note: "プリンのフタ without its extension record: favourite and plan disabled"
        ),
        BaselineState(
            "C18-circle-shinagaki", .circleEnrichment, .launch(circle("signed-in", 9721, enrichment: true)),
            // The section is taller than the screen, so its top alone is
            // "visible" at launch: scroll to the first post's gallery instead.
            steps: [.scrollUntilVisible(.id("shinagaki-media-gallery"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "農耕地: posts, match notice, confidence, 4-photo gallery"
        ),
        BaselineState(
            "C19-circle-shinagaki-expanded", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [
                .scrollUntilVisible(.prefix("shinagaki-post-expand-")),
                .tap(.prefix("shinagaki-post-expand-")),
                // The text grows below; bring "Show less" back on screen.
                .scrollUntilVisible(.prefix("shinagaki-post-expand-")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Show less, full text"
        ),
        BaselineState(
            "C20-circle-shinagaki-gallery-page-2", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [
                .scrollUntilVisible(.id("shinagaki-media-gallery")),
                // A slow held drag snaps back to page 1; a flick pages.
                .flick(.left, in: .id("shinagaki-media-gallery")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: false,
            note: "Snapped to page 2"
        ),
        BaselineState(
            "C21-circle-confidence-sheet", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [
                // A no-op where C18 leaves the indicator in view; on the
                // unfolded iPhone Duo it is under the navigation bar.
                .scrollUntilVisible(.prefix("shinagaki-confidence-indicator-")),
                .tap(.prefix("shinagaki-confidence-indicator-")),
                .wait(.id("shinagaki-confidence-sheet")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Medium sheet, three rows"
        ),
        BaselineState(
            "C22-circle-shinagaki-lightbox", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [
                .tap(.prefix("shinagaki-image-preview-")),
                .wait(.id("shinagaki-lightbox")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Dark lightbox, Page 1 of 4"
        ),
        BaselineState(
            "C24-circle-tags", .circleEnrichment, .launch(circle("signed-in", 9732, enrichment: true)),
            // At AccessibilityXL the 18 chips are taller than the screen:
            // bring the section's top up instead of stopping at its heading.
            steps: [
                .scrollUntilVisible(.id("circle-tags-section")),
                .showTopOfTall(.id("circle-tags-section")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "18 tags in a flow layout"
        ),
        BaselineState(
            "C25-circle-withdrawn", .circleEnrichment, .launch(circle("signed-in", 9728, enrichment: true)),
            steps: [.scrollUntilVisible(.id("circle-withdrawal-notice"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "きのした: high-confidence withdrawal notice"
        ),
        BaselineState(
            "C26-circle-data-sources-medium", .circleEnrichment, .launch(circle("signed-in", 9721, enrichment: true)),
            steps: [
                .scrollUntilVisible(.id("circle-data-sources-button")),
                .tap(.id("circle-data-sources-button")),
                .wait(.id("circle-data-sources-sheet")),
            ],
            mask: .none, layoutSensitive: true,
            note: "Official catalog + Public X evidence"
        ),
        BaselineState(
            "C27-circle-data-sources-large", .circleEnrichment, .after("C26-circle-data-sources-medium"),
            steps: [.dragSheetToTop(.id("circle-data-sources-sheet"))],
            mask: .none, layoutSensitive: false
        ),
        BaselineState(
            "C33-circle-item-list", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [.scrollUntilVisible(.id("shinagaki-items-note-182000000000000001"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Items read from the first post's pictures: set, bonuses, long name, sold out, unclear item left out"
        ),
        BaselineState(
            "C34-circle-item-list-folded", .circleEnrichment, .after("C18-circle-shinagaki"),
            steps: [.scrollUntilVisible(.id("shinagaki-items-note-182000000000000002"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Thirty items: the first eight and Show more"
        ),
        BaselineState(
            "C35-circle-item-list-unfolded", .circleEnrichment, .after("C34-circle-item-list-folded"),
            steps: [
                .tap(.prefix("shinagaki-items-expand-")),
                // The rows grow above; bring "Show less" back on screen.
                .scrollUntilVisible(.prefix("shinagaki-items-expand-")),
            ],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "The end of the thirty items and Show less"
        ),
        BaselineState(
            "C36-circle-attendance-post", .circleEnrichment, .launch(circle("signed-in", 9743, enrichment: true)),
            steps: [.scrollUntilVisible(.id("circle-attendance-post-link"))],
            mask: .none, settle: scrolled, layoutSensitive: true,
            note: "Only a post that says the circle attends: its text and link, no empty state"
        ),
    ]

    /// Hook G: held details and a failed cut.
    static let loading: [BaselineState] = [
        BaselineState(
            "C31-circle-loading", .circleLoading,
            .launch(circle("signed-in", 9732, extra: ["-cominavi-ui-testing-circle-load", "hold"])),
            // The spinner never stops, so the screen never settles: shoot at
            // a 3 s cap, after the push has finished. Only the spokes differ
            // between runs, inside the default allowance.
            mask: .none, settle: BaselineSettle(stableFor: 0.5, cap: 3), layoutSensitive: false,
            note: "Cut spinner while details are held"
        ),
        BaselineState(
            "C32-circle-cut-failed", .circleLoading,
            .launch(circle("signed-in", 9732, extra: ["-cominavi-ui-testing-circle-load", "fail-image"])),
            mask: .none, layoutSensitive: false,
            note: "Failed-image placeholder in the cut"
        ),
    ]
}
