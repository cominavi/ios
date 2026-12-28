import Foundation

/// Findings of the layout guard that are how the screen is meant to look.
///
/// Each entry names the rule, the states it holds for, the element, and why
/// it is not a defect. Keep it short: an entry hides every finding it
/// matches, so match as narrowly as the element allows.
enum LayoutGuardAllowlist {
    struct Entry {
        let rule: AuditFinding.Rule
        /// State ids or id prefixes; empty: every state.
        let states: [String]
        /// A substring of the finding's element, or of its detail (which
        /// quotes the English text of an `untranslated` finding).
        let element: String
        /// A substring of the other element of an overlap; nil: any.
        let other: String?
        let reason: String

        func matches(_ finding: AuditFinding, state: String) -> Bool {
            finding.rule == rule
                && (states.isEmpty || states.contains { state == $0 || state.hasPrefix($0) })
                && (finding.element.contains(element) || (finding.other?.contains(element) ?? false)
                    || finding.detail.contains(element))
                && (other.map { other in
                    (finding.other?.contains(other) ?? false) || finding.element.contains(other)
                } ?? true)
        }
    }

    static let entries: [Entry] = scenarioPlanNames.map { name in
        // The name alone or inside a sentence ("Day 1 West에서 열기").
        Entry(
            rule: .untranslated, states: [], element: name, other: nil,
            reason: "a plan's name in the scenarios (docs/agent-debugging.md): people type it, the app never translates it"
        )
    } + scenarioTags.map { tag in
        Entry(
            rule: .untranslated, states: ["C"], element: "\"\(tag)\"", other: nil,
            reason: "a tag of the scenario circle (ScenarioEnrichment): tags are the circle's own words"
        )
    } + [
        Entry(
            rule: .untranslated, states: ["P"], element: "#shared-plan-notes", other: nil,
            reason: "a plan's note in the scenarios: people type it, the app never translates it"
        ),
        Entry(
            rule: .untranslated, states: ["M07"], element: "Button \"", other: nil,
            reason: "the venue menu's subtitle is the hall's catalog name, to match printed catalogs and signs "
                + "(MapTopChromeView.venueMenuContent)"
        ),
        Entry(
            rule: .untranslated, states: [], element: "#issue-report-message", other: nil,
            reason: "the text a person types into a problem report"
        ),
        Entry(
            rule: .truncated, states: ["P"], element: "UILabel #Day 1 West", other: nil,
            reason: "the board's navigation subtitle at large text sizes: the system bar draws and cuts it (cominavi/cominavi#110 plans-circle, not a defect)"
        ),
        Entry(
            rule: .brokenWord, states: ["M34"], element: "#manual-compass-overlay-toggle", other: nil,
            reason: "the location menu's Show Compass item: iOS lays out a UIAction title and hyphenates it at "
                + "large text sizes (cominavi/cominavi#110 g14, not a defect)"
        ),
        Entry(
            rule: .brokenWord, states: ["M04"], element: "UILabel #app-shell \"プロフィール\"", other: nil,
            reason: "the iPad tab sidebar at large text sizes: iOS lays out the tab title, and プロフィール is the "
                + "fixed term (cominavi/cominavi#110 g15, not a defect)"
        ),
        Entry(
            rule: .truncated, states: ["U36", "U37", "U38"], element: "UILabel #Report an issue", other: nil,
            reason: "the sheet's title at large text sizes: the system bar draws and cuts it (cominavi/cominavi#110 profile-app, not a defect)"
        ),
        Entry(
            rule: .untranslated, states: [], element: "\"App Check", other: nil,
            reason: "a library's product name on Licenses (Firebase App Check)"
        ),
        Entry(
            rule: .untranslated, states: [], element: "#circle-location-japanese-address", other: nil,
            reason: "the circle's address in Japanese, to match the staff's words and the signs (CircleDetailHeaderView)"
        ),
        Entry(
            rule: .truncated, states: ["C24"], element: "A remarkably long tag", other: nil,
            reason: "the scenario's tag that is made too long for the card, to show that it truncates"
        ),
        Entry(
            rule: .truncated, states: ["C"], element: "#shinagaki-post-text-", other: nil,
            reason: "a long post clamps at four lines under a More toggle (CircleShinagakiSectionView)"
        ),
        Entry(
            rule: .brokenWord, states: ["C", "G10-circle-quick-add"], element: "#shinagaki-items-", other: nil,
            reason: "item names from a circle's own list: long katakana compounds wrap where the system breaks them (CircleItemListView)"
        ),
    ]

    /// The plan names of the debug scenarios.
    static let scenarioPlanNames = ["Day 1 West", "Day 2 Sweets", "Day 2 Kabe", "C104 trial", "Summer Run"]
    /// The English tags of the scenario circle with more than one word.
    static let scenarioTags = ["Rhythm games", "Full color", "Fan art", "Free paper"]

    static func split(
        _ findings: [AuditFinding],
        state: String,
        entries: [Entry] = entries
    ) -> (kept: [AuditFinding], excused: [(finding: AuditFinding, reason: String)]) {
        var kept: [AuditFinding] = []
        var excused: [(AuditFinding, String)] = []
        for finding in findings {
            if let entry = entries.first(where: { $0.matches(finding, state: state) }) {
                excused.append((finding, entry.reason))
            } else {
                kept.append(finding)
            }
        }
        return (kept, excused)
    }
}
