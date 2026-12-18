// Runs the layout guard's rules again on the trees a guard run saved, with
// no simulator: Scripts/guard-replay builds this file together with
// ComiNaviUITests/Guard/{LayoutAudit,StringCatalogIndex,LayoutGuardAllowlist}.swift.
//
// Each <state>.tree.json is read with the window, the safe area, the
// language and the state id from its <state>.guard.json. XCUITest's
// clipped-text audit cannot run here; its findings are not replayed.

import CoreGraphics
import Foundation

struct SavedReport: Decodable {
    let state: String
    let language: String
    let window: CGRect
    let safeArea: CGRect?
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else {
    FileHandle.standardError.write(Data("usage: guard-replay <guard output folder>...\n".utf8))
    exit(2)
}

let strings = try StringCatalogIndex.load()
let decoder = JSONDecoder()
var states = 0
var total = 0
for folder in arguments {
    let root = URL(fileURLWithPath: folder)
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
    let trees = walker.compactMap { $0 as? URL }
        .filter { $0.lastPathComponent.hasSuffix(".tree.json") }
        .sorted { $0.path < $1.path }
    for treeURL in trees {
        let reportURL = URL(fileURLWithPath: treeURL.path.replacingOccurrences(of: ".tree.json", with: ".guard.json"))
        guard let report = try? decoder.decode(SavedReport.self, from: Data(contentsOf: reportURL)) else { continue }
        let tree = try decoder.decode(AuditNode.self, from: Data(contentsOf: treeURL))
        let findings = LayoutAudit.findings(in: tree, context: AuditContext(
            window: report.window,
            safeArea: report.safeArea.flatMap { $0.isEmpty ? nil : $0 },
            language: report.language,
            strings: strings,
            scrolledToEnd: report.state.hasSuffix("-end")
        ))
        let kept = LayoutGuardAllowlist.split(findings, state: report.state).kept
        states += 1
        total += kept.count
        let folderName = treeURL.deletingLastPathComponent().lastPathComponent
        for finding in kept {
            print("\(report.state) [\(folderName)] \(finding)")
        }
    }
}
print("\(states) states replayed, \(total) findings.")
exit(total == 0 ? 0 : 1)
