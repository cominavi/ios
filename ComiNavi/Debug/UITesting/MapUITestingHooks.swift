#if DEBUG
import CoreLocation
import Foundation
import SwiftUI

/// Debug launch flags that put the Map screen in one state at launch, so the
/// screenshot baseline (docs/uikit-baseline.md) can photograph it without
/// coordinate drags or long-press menus. Every flag is opt-in: without it the
/// Map behaves as in a release build. A malformed value stops the app, so a
/// typo in a capture script cannot photograph the wrong state.
///
/// - `-cominavi-ui-testing-location <lat>,<lon>[,<accuracy m>]`,
///   `-cominavi-ui-testing-heading <degrees>`,
///   `-cominavi-ui-testing-location-authorization denied|restricted|not-determined|when-in-use`:
///   the location service reports these instead of Core Location.
/// - `-cominavi-ui-testing-location-mode manual|gps`: the mode the Map starts in.
/// - `-cominavi-ui-testing-map-open <catalog circle id>` and
///   `-cominavi-ui-testing-map-sheet-detent medium|large`: open the circle
///   sheet for that circle once the map is ready, at that detent.
/// - `-cominavi-ui-testing-map-phase loading|loading-after-first|failed`:
///   hold the map loading, hold every load after the first day's, or fail.
/// - `-cominavi-ui-testing-map-latency <ms>`: delay circle and search reads,
///   so "Loading circles…" in the circle sheet can be photographed.
/// - `-cominavi-ui-testing-day <n>`: the event day at launch, instead of the
///   remembered one.
/// - `-cominavi-ui-testing-map-camera <lat>,<lon>,<zoom>[,<turn>]`: the
///   camera at launch, its centre and its zoom as a multiple of the campus
///   limit (12 is table zoom), so a capture reaches any place without a
///   pinch. `<turn>` turns the map from north-up by that many degrees, or
///   `hall`, `hall+90`, `hall+180` and `hall+270` turn it from the hall grid.
enum MapUITestingHooks {
    // MARK: Day (hook F)

    /// `-cominavi-ui-testing-day <n>`.
    static var forcedDay: Int? {
        guard let value = value(of: "-cominavi-ui-testing-day") else { return nil }
        guard let day = Int(value), day > 0 else {
            invalid("-cominavi-ui-testing-day", value)
        }
        return day
    }

    @MainActor private static var unrememberedDay: Int?

    /// Called when a launch flag sets the selected day (`forcedDay`, or the
    /// day of the circle that `-cominavi-ui-testing-map-open` opens), so that
    /// change is not saved as the remembered day.
    @MainActor
    static func skipRemembering(day: Int) {
        unrememberedDay = day
    }

    /// False once, for the day change that `skipRemembering(day:)`
    /// announced; true for every other day change.
    @MainActor
    static func shouldRemember(day: Int) -> Bool {
        defer { unrememberedDay = nil }
        return unrememberedDay != day
    }

    // MARK: Location (hook B)

    enum LocationMode: String {
        case manual
        case gps
    }

    /// `-cominavi-ui-testing-location-mode manual|gps`.
    static var initialLocationMode: LocationMode? {
        guard let value = value(of: "-cominavi-ui-testing-location-mode") else { return nil }
        guard let mode = LocationMode(rawValue: value) else {
            invalid("-cominavi-ui-testing-location-mode", value)
        }
        return mode
    }

    /// A simulated location service when any location flag is present;
    /// nil leaves the real Core Location service in place.
    @MainActor
    static func makeLocationService() -> WhereAmILocationService? {
        let reading = freshReading()
        let heading = headingDegrees
        let authorization = authorizationStatus
        guard reading != nil || heading != nil || authorization != nil else { return nil }
        return WhereAmILocationService(
            simulatedReading: reading,
            simulatedHeading: heading,
            simulatedAuthorizationStatus: authorization
        )
    }

    /// GPS mode accepts only a reading less than 15 s old, so the reading is
    /// stamped again each time the Map starts location updates.
    @MainActor
    static func refreshSimulatedReading(of service: WhereAmILocationService) {
        guard let reading = freshReading() else { return }
        service.updateSimulation(reading: reading)
    }

    private static func freshReading() -> WhereAmILocationReading? {
        guard let value = value(of: "-cominavi-ui-testing-location") else { return nil }
        // Empty fields are kept, so "35.6,,139.7" has an empty field and fails.
        let fields = value.split(separator: ",", omittingEmptySubsequences: false)
        let parts = fields.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard (2...3).contains(fields.count),
            parts.count == fields.count,
            parts.allSatisfy(\.isFinite),
            (-90...90).contains(parts[0]),
            (-180...180).contains(parts[1]),
            parts.count == 2 || parts[2] >= 0
        else {
            invalid("-cominavi-ui-testing-location", value)
        }
        return WhereAmILocationReading(
            coordinate: GeographicCoordinate(latitude: parts[0], longitude: parts[1]),
            horizontalAccuracy: parts.count == 3 ? parts[2] : 5,
            timestamp: .now
        )
    }

    private static var headingDegrees: Double? {
        guard let value = value(of: "-cominavi-ui-testing-heading") else { return nil }
        guard let degrees = Double(value) else {
            invalid("-cominavi-ui-testing-heading", value)
        }
        return degrees
    }

    private static var authorizationStatus: CLAuthorizationStatus? {
        guard let value = value(of: "-cominavi-ui-testing-location-authorization") else {
            return nil
        }
        switch value {
        case "denied": return .denied
        case "restricted": return .restricted
        case "not-determined": return .notDetermined
        case "when-in-use": return .authorizedWhenInUse
        default: invalid("-cominavi-ui-testing-location-authorization", value)
        }
    }

    // MARK: Circle sheet (hook C)

    /// `-cominavi-ui-testing-map-open <catalog circle id>`.
    static var openCircleID: Int? {
        guard let value = value(of: "-cominavi-ui-testing-map-open") else { return nil }
        guard let id = Int(value) else { invalid("-cominavi-ui-testing-map-open", value) }
        return id
    }

    /// `-cominavi-ui-testing-map-sheet-detent medium|large`; medium is the
    /// sheet's own resting height.
    static var sheetDetent: PresentationDetent? {
        guard let value = value(of: "-cominavi-ui-testing-map-sheet-detent") else { return nil }
        switch value {
        case "medium": return .fraction(0.62)
        case "large": return .large
        default: invalid("-cominavi-ui-testing-map-sheet-detent", value)
        }
    }

    @MainActor private static var hasOpenedCircle = false
    @MainActor private static var pendingSheetDetent: PresentationDetent?

    /// Where the circle of `-cominavi-ui-testing-map-open` sits, until
    /// `didOpenCircle()`: the Map tab may appear again later and must not
    /// reopen it.
    @MainActor
    static func circleToOpen(
        in dataSource: CirclemsDataSource
    ) async -> CatalogBookmarkLocation? {
        guard let circleID = openCircleID, !hasOpenedCircle else { return nil }
        guard let circle = await dataSource.getCircle(circleID: circleID),
            let updateID = circle.updateId,
            let location = try? await dataSource.mapCatalog.bookmarkLocations(
                updateIDs: [updateID]
            ).first(where: { $0.catalogCircleID == circleID })
        else {
            fatalError("-cominavi-ui-testing-map-open: no circle \(circleID) on the map")
        }
        return location
    }

    /// Called just before the Map opens the sheet, so the sheet takes the
    /// detent of `-cominavi-ui-testing-map-sheet-detent`.
    @MainActor
    static func didOpenCircle() {
        hasOpenedCircle = true
        pendingSheetDetent = sheetDetent
    }

    /// The detent for the sheet that `didOpenCircle()` announced, once.
    @MainActor
    static func takeSheetDetent() -> PresentationDetent? {
        defer { pendingSheetDetent = nil }
        return pendingSheetDetent
    }

    // MARK: Camera (hook G)

    struct Camera {
        let coordinate: GeographicCoordinate
        /// A multiple of the campus limit, as `zoomFactor` in the map.
        let zoomFactor: CGFloat
        /// The map turn: radians from north-up, or from the hall grid when
        /// `fromHallGrid` is true.
        var turn: CGFloat = 0
        var fromHallGrid = false
    }

    /// `-cominavi-ui-testing-map-camera <lat>,<lon>,<zoom>`.
    static var camera: Camera? {
        guard let value = value(of: "-cominavi-ui-testing-map-camera") else { return nil }
        var fields = value.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var turn: CGFloat = 0
        var fromHallGrid = false
        if fields.count == 4 {
            var text = fields.removeLast()
            if text.hasPrefix("hall") {
                fromHallGrid = true
                text = String(text.dropFirst(4))
                if text.hasPrefix("+") { text.removeFirst() }
                if text.isEmpty { text = "0" }
            }
            guard let degrees = Double(text), degrees.isFinite else {
                invalid("-cominavi-ui-testing-map-camera", value)
            }
            turn = CGFloat(degrees * .pi / 180)
        }
        let parts = fields.compactMap { Double($0) }
        guard parts.count == 3, parts.allSatisfy(\.isFinite),
            (-90...90).contains(parts[0]), (-180...180).contains(parts[1]), parts[2] >= 1
        else {
            invalid("-cominavi-ui-testing-map-camera", value)
        }
        return Camera(
            coordinate: GeographicCoordinate(latitude: parts[0], longitude: parts[1]),
            zoomFactor: CGFloat(parts[2]),
            turn: turn,
            fromHallGrid: fromHallGrid
        )
    }

    @MainActor private static var hasPlacedCamera = false

    /// The camera of `-cominavi-ui-testing-map-camera`, once: the map's
    /// first fit after its campus loaded takes it.
    @MainActor
    static func takeCamera() -> Camera? {
        guard !hasPlacedCamera, let camera else { return nil }
        hasPlacedCamera = true
        return camera
    }

    // MARK: Map phase (hook D)

    enum MapPhase: String {
        /// Every scene load waits forever: "Loading campus…".
        case loading
        /// Scenes of the first day the map loads arrive; scenes of any other
        /// day wait forever: "Loading venue…" after a day change in a hall.
        case loadingAfterFirst = "loading-after-first"
        /// Every scene load fails: "Map unavailable".
        case failed
    }

    /// `-cominavi-ui-testing-map-phase`.
    static var mapPhase: MapPhase? {
        guard let value = value(of: "-cominavi-ui-testing-map-phase") else { return nil }
        guard let phase = MapPhase(rawValue: value) else {
            invalid("-cominavi-ui-testing-map-phase", value)
        }
        return phase
    }

    /// `-cominavi-ui-testing-map-latency <ms>`.
    static var latency: Duration? {
        guard let value = value(of: "-cominavi-ui-testing-map-latency") else { return nil }
        guard let milliseconds = Int(value), milliseconds >= 0 else {
            invalid("-cominavi-ui-testing-map-latency", value)
        }
        return .milliseconds(milliseconds)
    }

    /// The Map's catalog: `catalog` itself unless a phase or latency flag
    /// is present.
    static func mapCatalog(wrapping catalog: any MapCatalog) -> any MapCatalog {
        let phase = mapPhase
        let latency = latency
        guard phase != nil || latency != nil else { return catalog }
        return UITestingMapCatalog(base: catalog, phase: phase, latency: latency)
    }

    // MARK: Arguments

    /// The value after the last `flag`, as with other launch arguments the
    /// last one wins.
    private static func value(of flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.lastIndex(of: flag) else { return nil }
        guard arguments.indices.contains(index + 1) else { invalid(flag, "") }
        return arguments[index + 1]
    }

    private static func invalid(_ flag: String, _ value: String) -> Never {
        fatalError("\(flag): invalid value \"\(value)\"; see MapUITestingHooks")
    }
}

/// The Map's catalog under `-cominavi-ui-testing-map-phase` or
/// `-cominavi-ui-testing-map-latency`.
private struct UITestingMapCatalog: MapCatalog {
    let base: any MapCatalog
    let phase: MapUITestingHooks.MapPhase?
    let latency: Duration?
    private let firstDay = FirstDay()

    init(base: any MapCatalog, phase: MapUITestingHooks.MapPhase?, latency: Duration?) {
        self.base = base
        self.phase = phase
        self.latency = latency
    }

    func tableRegistration(comiketNo: Int) -> TableRegistration? {
        base.tableRegistration(comiketNo: comiketNo)
    }

    /// The first day whose scene the map asks for.
    private actor FirstDay {
        private var day: Int?

        func isFirst(_ day: Int) -> Bool {
            if self.day == nil { self.day = day }
            return self.day == day
        }
    }

    private struct Unavailable: LocalizedError {
        // The message of a catalog without Big Sight halls, which is
        // already translated.
        var errorDescription: String? {
            String(localized: "This catalog does not contain a recognized Tokyo Big Sight venue map.")
        }
    }

    private func gate(day: Int) async throws {
        switch phase {
        case nil:
            return
        case .loading:
            try await holdForever()
        case .loadingAfterFirst:
            if await !firstDay.isFirst(day) {
                try await holdForever()
            }
        case .failed:
            throw Unavailable()
        }
    }

    private func delay() async throws {
        guard let latency else { return }
        try await Task.sleep(for: latency)
    }

    private func holdForever() async throws -> Never {
        // Until the map cancels the load; a year is longer than any test.
        try await Task.sleep(for: .seconds(365 * 24 * 60 * 60))
        throw CancellationError()
    }

    func scene(day: Int, mapID: Int) async throws -> CatalogMapScene {
        try await gate(day: day)
        return try await base.scene(day: day, mapID: mapID)
    }

    func sceneWithoutArtwork(day: Int, mapID: Int) async throws -> CatalogMapScene {
        try await gate(day: day)
        return try await base.sceneWithoutArtwork(day: day, mapID: mapID)
    }

    func circles(day: Int, tableID: CatalogMapTable.ID) async throws -> [CatalogMapCircle] {
        try await delay()
        return try await base.circles(day: day, tableID: tableID)
    }

    func circles(
        forTables tables: Set<CatalogMapDayTable>
    ) async throws -> [CatalogMapDayTable: [CatalogMapCircle]] {
        try await base.circles(forTables: tables)
    }

    func circlePlacements(in viewport: CatalogMapViewport) async throws -> [CatalogMapCirclePlacement] {
        try await base.circlePlacements(in: viewport)
    }

    func circleImages(circleIDs: [Int]) async throws -> [Int: Data] {
        try await base.circleImages(circleIDs: circleIDs)
    }

    func search(day: Int, query: String) async throws -> [CatalogMapSearchMatch] {
        try await delay()
        return try await base.search(day: day, query: query)
    }

    func genrePlacements(day: Int, mapID: Int) async throws -> [CatalogMapGenrePlacement] {
        try await base.genrePlacements(day: day, mapID: mapID)
    }

    func bookmarkLocations(updateIDs: [Int]) async throws -> [CatalogBookmarkLocation] {
        try await base.bookmarkLocations(updateIDs: updateIDs)
    }

    func bookmarkLocations(publicCircleIDs: [Int]) async throws -> [CatalogBookmarkLocation] {
        try await base.bookmarkLocations(publicCircleIDs: publicCircleIDs)
    }
}
#endif
