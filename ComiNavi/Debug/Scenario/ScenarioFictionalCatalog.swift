#if DEBUG
import Foundation

/// `-cominavi-scenario-fictional-catalog <directory>`: the demo catalog opens
/// from `<directory>` instead of the app bundle. The directory holds a copy
/// of the C104 demo databases in which every circle name, pen name,
/// description, link and cut is invented, for App Store screenshots
/// (`Scripts/appstore/make-fictional-catalog.py`). The script also writes
/// `fictional-catalog.json` with the two files' SHA-256 digests, which key
/// the map index, so an index built from the real demo catalog is never
/// reused.
///
/// While it is on, the scenario seeds also name their plans and write their
/// notes in Japanese (`ScenarioSeed.text(_:ja:)`), the store's language.
///
/// The simulator reads the directory from the Mac's disk. A missing or
/// malformed directory stops the app, so a screenshot never shows the real
/// catalog by mistake.
struct ScenarioFictionalCatalog: Sendable {
    static let launchArgument = "-cominavi-scenario-fictional-catalog"
    static let manifestName = "fictional-catalog.json"

    let directory: URL
    let mainDigest: String
    let imageDigest: String

    /// Parsed once from the process arguments.
    static let current: ScenarioFictionalCatalog? = parse(
        arguments: ProcessInfo.processInfo.arguments
    )

    private struct Manifest: Decodable {
        let mainDigest: String
        let imageDigest: String
    }

    static func parse(arguments: [String]) -> ScenarioFictionalCatalog? {
        guard let index = arguments.lastIndex(of: launchArgument) else { return nil }
        let path = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
        guard path.hasPrefix("/") else {
            fatalError("\(launchArgument) needs an absolute directory path, not '\(path)'.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let required = ["demo-c104-main.sqlite", "demo-c104-images.sqlite", manifestName]
        for name in required
        where !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            fatalError("\(launchArgument): \(directory.path) has no \(name).")
        }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(manifestName)),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              !manifest.mainDigest.isEmpty, !manifest.imageDigest.isEmpty
        else {
            fatalError("\(launchArgument): \(manifestName) in \(directory.path) is malformed.")
        }
        return ScenarioFictionalCatalog(
            directory: directory,
            mainDigest: manifest.mainDigest,
            imageDigest: manifest.imageDigest
        )
    }
}
#endif
