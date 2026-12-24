#if DEBUG
import Foundation

/// `-cominavi-scenario-catalog opening|downloading|failed|failed-download|late`: the catalog tabs
/// stay on one loading or failure state instead of opening the demo catalog,
/// so that surface can be checked and photographed. See
/// docs/agent-debugging.md.
enum ScenarioCatalogHold: String, CaseIterable, Sendable {
    /// "Opening catalog…" with a spinner: the configuration never arrives.
    case opening
    /// "Downloading catalog…" at a fixed, partial progress.
    case downloading
    /// "Catalog unavailable" with Try Again: every load of the demo
    /// catalog fails as an incomplete download does.
    case failed
    /// "Catalog unavailable" in its busiest layout: a broken download of the
    /// ComiNavi catalog, so Download Again, the longer advice, and, on an
    /// account, Log Out & Reset.
    case failedDownload = "failed-download"
    /// The demo catalog opens, but only after `lateBy`: the tab on screen is
    /// up before any catalog exists, as on a cold launch on Shared Plans.
    case late

    static let lateBy = Duration.seconds(4)

    /// The catalog mode that the held source stands in for. Demo data has
    /// no account and offers only Try Again; the ComiNavi catalog offers a
    /// fresh download and Log Out & Reset.
    var catalogMode: CatalogDataMode {
        switch self {
        case .opening, .downloading, .failed, .late: .demo
        case .failedDownload: .cominavi
        }
    }
}

/// The catalog source of a held scenario. It lists three Comikets, so the
/// surface also offers Choose another Comiket, and every load of any of them
/// holds the same state. A load waits until the app cancels it, for example
/// when another Comiket is chosen.
struct ScenarioHeldCatalogSource: CatalogSource {
    /// Newest first, as the service lists them. The ids are made up and
    /// differ from the demo C104 (190), so a Comiket remembered from an
    /// earlier launch of the scenario is not chosen.
    static let events = [
        CatalogEvent(id: 9108, number: 108),
        CatalogEvent(id: 9107, number: 107),
        CatalogEvent(id: 9106, number: 106),
    ]

    let hold: ScenarioCatalogHold

    var mode: CatalogDataMode { hold.catalogMode }

    func availableEvents() async throws -> [CatalogEvent] {
        hold == .late ? [DemoCatalogSource.c104] : Self.events
    }

    func configuration(
        for event: CatalogEvent,
        progress: (@MainActor @Sendable (Readiness.Progress) -> Void)?
    ) async throws -> CatalogDataSourceConfiguration {
        switch hold {
        case .opening:
            break
        case .downloading:
            await progress?(Readiness.Progress(
                type: .image,
                totalBytes: 341_840_565,
                completedBytes: 128_190_212,
                bytesPerSecond: 7_650_000
            ))
        case .failed, .failedDownload:
            // A real failure, with its real, translated message. In the
            // ComiNavi mode, the library offers Download Again for it.
            throw CominaviCatalogError.sizeMismatch
        case .late:
            try await Task.sleep(for: ScenarioCatalogHold.lateBy)
            return try await DemoCatalogSource(resourceDirectory: DemoCatalogSource.bundledResourceDirectory)
                .configuration(for: event, progress: progress)
        }
        // Holds until cancelled; a year is longer than any session.
        try await Task.sleep(for: .seconds(365 * 24 * 60 * 60))
        throw CancellationError()
    }
}
#endif
