import XCTest

/// What one guard run checks and where it writes, from the environment. The
/// host passes each variable with a `TEST_RUNNER_` prefix (Scripts/guard
/// sets them).
struct LayoutGuardConfiguration {
    /// `GUARD_DIR`: the host folder for the reports, trees and screenshots.
    let directory: URL
    /// `GUARD_STATES`: ids or id prefixes, comma-separated; empty: all.
    let stateFilter: [String]
    /// `GUARD_LANGUAGES`: default every language the app ships.
    let languages: [BaselineLanguage]
    /// `GUARD_APPEARANCE`: `light` or `dark`, set on the simulator by the host.
    let appearance: BaselineAppearance
    /// `GUARD_CONTENT_SIZE`: a `UIContentSizeCategory` name.
    let contentSize: String?
    /// `GUARD_AX_AUDIT`: `0` turns off XCUITest's clipped-text audit, which
    /// takes a few seconds a state.
    let accessibilityAudit: Bool
    let commit: String
    let device: String

    /// Nil when `GUARD_DIR` is unset: the guard is opt-in.
    static func fromEnvironment() throws -> LayoutGuardConfiguration? {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["GUARD_DIR"], !path.isEmpty else { return nil }
        func list(_ name: String) -> [String] {
            (environment[name] ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        let languages = try list("GUARD_LANGUAGES").map { token in
            guard let language = BaselineLanguage(rawValue: token) else {
                throw SnapshotDriver.Failure("GUARD_LANGUAGES: unknown language \(token); use en, ja, zh-Hans, zh-Hant, ko")
            }
            return language
        }
        let appearanceToken = environment["GUARD_APPEARANCE"].flatMap { $0.isEmpty ? nil : $0 } ?? "light"
        guard let appearance = BaselineAppearance(rawValue: appearanceToken) else {
            throw SnapshotDriver.Failure("GUARD_APPEARANCE: unknown appearance \(appearanceToken); use light or dark")
        }
        let contentSize = environment["GUARD_CONTENT_SIZE"].flatMap { name -> String? in
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return nil }
            return trimmed.hasPrefix("UICTContentSizeCategory") ? trimmed : "UICTContentSizeCategory" + trimmed
        }
        return LayoutGuardConfiguration(
            directory: URL(fileURLWithPath: path),
            stateFilter: list("GUARD_STATES"),
            languages: languages.isEmpty ? BaselineLanguage.allCases : languages,
            appearance: appearance,
            contentSize: contentSize,
            accessibilityAudit: environment["GUARD_AX_AUDIT"] != "0",
            commit: environment["GUARD_COMMIT"] ?? "unknown",
            device: BaselineConfiguration.pathComponent(
                environment["GUARD_DEVICE"] ?? environment["SIMULATOR_DEVICE_NAME"] ?? "device"
            )
        )
    }

    /// The engine's configuration: the same states, filters and folders, and
    /// the layout probe on every launch.
    var engine: BaselineConfiguration {
        BaselineConfiguration(
            directory: directory,
            stateFilter: stateFilter.isEmpty ? ["@all"] : stateFilter,
            languages: languages,
            appearance: appearance,
            contentSize: contentSize,
            extraArguments: [LayoutAudit.probeArgument],
            commit: commit,
            device: device
        )
    }
}

extension LayoutAudit {
    static let probeArgument = "-cominavi-ui-testing-layout-probe"
}

/// Checks one state of the app: waits until its frames hold still, reads one
/// accessibility snapshot, runs the rules of `LayoutAudit` and XCUITest's
/// clipped-text audit, drops what the allowlist excuses, and writes what it
/// found next to a screenshot.
@MainActor
final class LayoutGuardInspector {
    private let configuration: LayoutGuardConfiguration
    private let strings: StringCatalogIndex
    private(set) var failures: [String] = []
    private(set) var checked = 0
    private var reported = 0

    /// The failures since the last call.
    func takeFailures() -> [String] {
        defer { reported = failures.count }
        return Array(failures[reported...])
    }

    init(configuration: LayoutGuardConfiguration) throws {
        self.configuration = configuration
        strings = try StringCatalogIndex.load()
    }

    func inspect(_ state: BaselineState, app: XCUIApplication, language: BaselineLanguage) throws {
        let driver = SnapshotDriver(app: app)
        try settle(driver)
        let snapshot = try driver.snapshot()
        let tree = Self.node(snapshot)
        let window = Self.window(of: snapshot)
        let placed = LayoutAudit.place(tree, window: window)
        let safeArea = placed.first { $0.node.identifier == LayoutAudit.probeIdentifier }?.node.frame
        var findings = LayoutAudit.findings(in: tree, context: AuditContext(
            window: window,
            safeArea: safeArea.flatMap { $0.isEmpty ? nil : $0 },
            language: language.rawValue,
            strings: strings,
            scrolledToEnd: state.id.hasSuffix("-end")
        ))
        // The shot shows the screen the tree describes: the clipped-text
        // audit below steps the text size and back, and a view can show a
        // frame of that change (cominavi/cominavi#110 PA14).
        let folder = configuration.engine.folder(language)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try BaselineShot(app).png.write(to: folder.appendingPathComponent(state.id + ".png"), options: .atomic)
        if configuration.accessibilityAudit {
            findings += try clippedText(app)
            // A chained state goes on from this screen: let it come back
            // to its text size first.
            try settle(driver)
        }
        let (kept, excused) = LayoutGuardAllowlist.split(findings, state: state.id)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(tree).write(to: folder.appendingPathComponent(state.id + ".tree.json"), options: .atomic)
        let report = Report(
            state: state.id, language: language.rawValue, appearance: configuration.appearance.rawValue,
            contentSize: configuration.contentSize ?? BaselineConfiguration.defaultContentSize,
            commit: configuration.commit, safeArea: safeArea, window: window,
            findings: kept, excused: excused.map { "\($0.finding) — \($0.reason)" }
        )
        try encoder.encode(report).write(to: folder.appendingPathComponent(state.id + ".guard.json"), options: .atomic)
        checked += 1
        let where_ = "\(state.id) [\(language.rawValue)-\(configuration.appearance.rawValue)]"
        print("GUARD \(where_): \(kept.count) findings, \(excused.count) excused")
        for finding in kept {
            failures.append("\(where_) \(finding)")
        }
    }

    struct Report: Encodable {
        let state, language, appearance, contentSize, commit: String
        let safeArea: CGRect?
        let window: CGRect
        let findings: [AuditFinding]
        let excused: [String]
    }

    // MARK: - Settling

    /// Waits until the snapshots, taken every 0.25 s, show the same elements
    /// in the same places for 0.75 s, at most 12 s: a sheet rising or a
    /// toast sliding in has frames that move.
    private func settle(_ driver: SnapshotDriver) throws {
        let deadline = Date().addingTimeInterval(12)
        var last = try signature(driver)
        var stableSince = Date()
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            let next = try signature(driver)
            if next != last {
                last = next
                stableSince = Date()
            } else if Date().timeIntervalSince(stableSince) >= 0.75 {
                return
            }
        }
    }

    private func signature(_ driver: SnapshotDriver) throws -> [String] {
        driver.allElements(in: try driver.snapshot())
            .filter { $0.identifier != LayoutAudit.probeIdentifier }
            .map { "\($0.elementType.rawValue) \($0.label) \(LayoutAudit.format($0.frame))" }
    }

    // MARK: - XCUITest's audit

    /// XCUITest's clipped-text audit: text cut by its container, which the
    /// probe cannot see in SwiftUI (`Text` is not a `UILabel`).
    private func clippedText(_ app: XCUIApplication) throws -> [AuditFinding] {
        var findings: [AuditFinding] = []
        try app.performAccessibilityAudit(for: [.textClipped]) { issue in
            let element = issue.element.map { element -> String in
                let id = element.identifier
                let label = element.label
                return "Element" + (id.isEmpty ? "" : " #" + id) + (label.isEmpty ? "" : " \"\(label.prefix(40))\"")
            } ?? "Element"
            findings.append(AuditFinding(rule: .truncated, element: element, other: nil, detail: issue.compactDescription))
            return true
        }
        return findings
    }

    // MARK: - Snapshot to tree

    static func node(_ snapshot: any XCUIElementSnapshot) -> AuditNode {
        AuditNode(
            SnapshotDriver.name(of: snapshot.elementType),
            snapshot.label,
            id: snapshot.identifier,
            value: (snapshot.value as? CustomStringConvertible)?.description ?? "",
            frame: snapshot.frame,
            children: snapshot.children.map(node)
        )
    }

    /// The app's largest window: on the unfolded iPhone Duo the app's own
    /// frame stays portrait while its window and elements are landscape.
    static func window(of root: any XCUIElementSnapshot) -> CGRect {
        root.children.filter { $0.elementType == .window }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }?
            .frame ?? root.frame
    }
}
