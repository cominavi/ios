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
        Entry(
            rule: .untranslated, states: [], element: "\"\(name)\"", other: nil,
            reason: "a plan's name in the scenarios (docs/agent-debugging.md): people type it, the app never translates it"
        )
    }

    /// The plan names of the debug scenarios.
    static let scenarioPlanNames = ["Day 1 West", "Day 2 Sweets", "Day 2 Kabe", "C104 trial", "Summer Run"]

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
