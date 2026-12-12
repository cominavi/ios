#if DEBUG
import Foundation
import os

/// Debug launch flags that put circle details in one state at launch, so the
/// screenshot baseline (docs/uikit-baseline.md) can photograph it without
/// typing into Explore search. Every flag is opt-in: without it the app
/// behaves as in a release build. A malformed value stops the app, so a typo
/// in a capture script cannot photograph the wrong state.
///
/// - `-cominavi-ui-testing-open-circle <catalog circle id>[,<id>]`: once
///   Explore has loaded, push the details of the circle with that catalog ID
///   (for a combined a+b space, either member's ID opens the pair; two IDs
///   must both belong to that one pair). It
///   implies the Explore tab unless `-cominavi-ui-testing-initial-tab` names
///   another one.
/// - `-cominavi-ui-testing-circle-load hold|fail-image`: `hold` keeps every
///   circle details and circle cut read waiting, so the loading state stays
///   on screen; `fail-image` makes every circle cut read fail.
///
/// Both read the catalog data source, so they hold for the SwiftUI page and
/// for any other page built on the same data source.
enum CircleUITestingHooks {
    static let openCircleArgument = "-cominavi-ui-testing-open-circle"
    static let circleLoadArgument = "-cominavi-ui-testing-circle-load"

    enum CircleLoad: String, CaseIterable, Sendable {
        case hold
        case failImage = "fail-image"
    }

    /// The catalog circle IDs to open, parsed once; empty without the flag.
    static let openCircleIDs = parseOpenCircleIDs(arguments: ProcessInfo.processInfo.arguments)

    /// How circle reads behave, parsed once; nil without the flag.
    static let circleLoad = parseCircleLoad(arguments: ProcessInfo.processInfo.arguments)

    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "llc.mikunet.cominavi",
        category: "ui-testing"
    )

    static func parseOpenCircleIDs(arguments: [String]) -> [Int] {
        guard let rawValue = value(of: openCircleArgument, in: arguments) else { return [] }
        // Empty components are kept, so "57,,58" has an empty ID and fails.
        let ids = rawValue.split(separator: ",", omittingEmptySubsequences: false).map {
            Int($0.trimmingCharacters(in: .whitespaces))
        }
        // A repeated ID ("57,57") fails too: a pair names two circles.
        guard (1...2).contains(ids.count), ids.allSatisfy({ ($0 ?? 0) > 0 }),
              Set(ids).count == ids.count
        else {
            invalid(openCircleArgument, rawValue, expected: "catalog circle IDs such as 9719 or 57,58")
        }
        return ids.compactMap { $0 }
    }

    static func parseCircleLoad(arguments: [String]) -> CircleLoad? {
        guard let rawValue = value(of: circleLoadArgument, in: arguments) else { return nil }
        guard let mode = CircleLoad(rawValue: rawValue) else {
            invalid(
                circleLoadArgument,
                rawValue,
                expected: CircleLoad.allCases.map(\.rawValue).joined(separator: " or ")
            )
        }
        return mode
    }

    // MARK: Opening a circle (hook E)

    @MainActor private static var didOpenCircle = false

    /// The Explore circle to push, once per launch: a later Explore appearance
    /// (after the person goes back) does not push it again. Before Explore
    /// has loaded (`loaded` false), it consumes nothing. Once it has loaded,
    /// the app stops when no Explore entry holds every requested ID, an
    /// empty catalog included.
    @MainActor
    static func takeCircleToOpen(from circles: [ExploreCircle], loaded: Bool) -> ExploreCircle? {
        guard !didOpenCircle, !openCircleIDs.isEmpty, loaded else {
            return nil
        }
        didOpenCircle = true
        guard let circle = circles.first(where: { candidate in
            openCircleIDs.allSatisfy { id in candidate.circles.contains { $0.id == id } }
        }) else {
            let ids = openCircleIDs.map(String.init).joined(separator: ",")
            log.error("No Explore circle holds catalog IDs \(ids, privacy: .public)")
            fatalError("\(openCircleArgument): no Explore circle holds catalog IDs \(ids)")
        }
        return circle
    }

    // MARK: Circle loading (hook G)

    /// Waits until the calling task is cancelled while `hold` is set;
    /// returns at once otherwise.
    static func holdCircleReadIfRequested() async {
        guard circleLoad == .hold else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3_600))
        }
    }

    static var failsCircleImage: Bool {
        circleLoad == .failImage
    }

    // MARK: Parsing

    private static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.lastIndex(of: flag) else { return nil }
        return arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
    }

    private static func invalid(_ flag: String, _ value: String, expected: String) -> Never {
        fatalError("Invalid value '\(value)' for \(flag). Use \(expected).")
    }
}
#endif
