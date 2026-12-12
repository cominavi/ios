import Foundation
import ImageIO
import OSLog
import Observation

@MainActor
protocol PrimarySharedPlanCircleProviding {
    func publicCircleIDs(eventNumber: Int) async -> Set<Int>
    /// Each plan circle's state marker (design §5.20), by public circle ID.
    func markers(eventNumber: Int) async -> [Int: SharedPlanMapMarker]
}

extension PrimarySharedPlanCircleProviding {
    func markers(eventNumber: Int) async -> [Int: SharedPlanMapMarker] { [:] }
}

@MainActor
final class SharedPlanPrimaryMapCircleProvider: PrimarySharedPlanCircleProviding {
    private let store: SharedPlanStore
    private let currentUserID: String?
    private let preference: SharedPlanPrimaryPlanPreference

    init(
        store: SharedPlanStore,
        currentUserID: String?,
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.currentUserID = currentUserID
        preference = SharedPlanPrimaryPlanPreference(defaults: defaults)
    }

    func publicCircleIDs(eventNumber: Int) async -> Set<Int> {
        if !store.isLoaded {
            await store.load()
        }
        guard let primaryPlanID = Self.primaryPlanID(
            store: store,
            userID: currentUserID,
            eventNumber: eventNumber,
            preference: preference
        ),
            let primaryPlan = store.plans.first(where: { $0.id == primaryPlanID })
        else {
            return []
        }
        return Set(primaryPlan.circleKeys.lazy.filter {
            $0.comiketNo == eventNumber
        }.map(\.wcID))
    }

    func markers(eventNumber: Int) async -> [Int: SharedPlanMapMarker] {
        guard let planID = Self.primaryPlanID(
            store: store,
            userID: currentUserID,
            eventNumber: eventNumber,
            preference: preference
        ) else { return [:] }
        await store.loadBoard(planID: planID)
        guard let board = store.board(planID: planID, me: currentUserID) else { return [:] }
        var markers: [Int: SharedPlanMapMarker] = [:]
        for circle in board.circles where circle.key.comiketNo == eventNumber {
            markers[circle.key.wcID] = SharedPlanMapMarker.marker(for: circle)
        }
        return markers
    }

    /// The plan the Shared Plans tab shows (design §4.3), when it is an
    /// active plan for this Comiket.
    static func primaryPlanID(
        store: SharedPlanStore,
        userID: String?,
        eventNumber: Int,
        preference: SharedPlanPrimaryPlanPreference = SharedPlanPrimaryPlanPreference()
    ) -> String? {
        let planID = SharedPlanPrimaryPlanPreference.resolvedPlanID(
            preference.planID(userID: userID, comiketNo: eventNumber),
            among: store.plans,
            openComiket: eventNumber
        )
        guard let plan = store.plans.first(where: { $0.id == planID }),
              plan.comiketNo == eventNumber,
              plan.lifecycle == .active
        else { return nil }
        return plan.id
    }
}

@MainActor
@Observable
final class MapScreenModel {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "llc.mikunet.cominavi",
        category: "BookmarkSync"
    )
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum Scope: Equatable {
        case campus
        case venue
    }

    struct Selection: Identifiable, Equatable {
        var id: CatalogMapTable.ID { table.id }

        let table: CatalogMapTable
        let preferredSubspace: Int
        var circles: [CatalogMapCircle]
        var selectedCircleID: Int?
        var imageDataByCircleID: [Int: Data]
        var isLoading: Bool
        let address: ComiketSpaceAddress

        var selectedCircle: CatalogMapCircle? {
            circles.first(where: { $0.id == selectedCircleID }) ?? circles.first
        }

        var selectedAddress: ComiketSpaceAddress {
            guard CatalogCirclePairing.isCombinedAB(circles) else {
                return address.selecting(subspace: selectedCircle?.subspace ?? preferredSubspace)
            }
            return ComiketSpaceAddress(
                day: address.day,
                hallName: address.hallName,
                blockName: address.blockName,
                spaceNumber: address.spaceNumber,
                subspace: nil,
                isCombinedAB: true
            )
        }
    }

    struct SearchResult: Identifiable, Equatable {
        let id: String
        let day: Int
        let mapID: Int
        let table: CatalogMapTable
        let subspace: Int
        /// `nil` when a space code names a table with no assigned circle.
        let circleID: Int?
        let circleName: String
        let penName: String
        let isSpaceCodeMatch: Bool
        let address: ComiketSpaceAddress

        var searchMatch: CatalogMapSearchMatch? {
            circleID.map {
                CatalogMapSearchMatch(
                    id: $0,
                    mapID: mapID,
                    tableID: table.id,
                    subspace: subspace,
                    circleName: circleName,
                    penName: penName
                )
            }
        }
    }

    struct SearchResultGroup: Identifiable, Equatable {
        var id: Int { day }

        let day: Int
        let results: [SearchResult]
    }

    let days: [UFDSchema.Day]
    var selectedDay: Int
    var selectedMapID: Int
    private(set) var scope: Scope
    private(set) var phase: Phase = .loading
    private(set) var scene: CatalogMapScene?
    private(set) var campusScene: BigSightCampusScene?
    private(set) var visibleCirclePlacements: [CatalogMapCirclePlacement] = []
    private(set) var visibleCircleArtwork: [Int: CGImage] = [:]
    var isSearchPresented = false
    private(set) var searchQuery = ""
    private(set) var searchMatches: [CatalogMapSearchMatch] = []
    private(set) var isSearching = false
    /// Search results for every event day, current day first. Days without
    /// results are omitted.
    private(set) var searchResultGroups: [SearchResultGroup] = []
    private(set) var showsGenreOverlay = false
    private(set) var genrePlacements: [CatalogMapGenrePlacement] = []
    private(set) var bookmarks: [Int: MapBookmark] = [:]
    private(set) var primarySharedPlanCircles: [CatalogBookmarkLocation] = []
    private(set) var bookmarkError: String?
    private(set) var sceneError: String?
    private(set) var locatedUser: LocatedMapUser?
    private(set) var destination: MapDestination?
    var selection: Selection?
    /// The level the vector map shows (`VenueStyleFilter.levels`), 1F by
    /// default. It is kept in `levelDefaults`, so it survives leaving the
    /// Map tab and a relaunch.
    private(set) var venueLevel: Int {
        didSet {
            guard venueLevel != oldValue else { return }
            levelDefaults.set(venueLevel, forKey: Self.venueLevelDefaultsKey)
        }
    }

    @ObservationIgnored private let catalog: any MapCatalog
    @ObservationIgnored private let detailArtworkLoader: (any CircleDetailArtworkLoading)?
    @ObservationIgnored private let userPlanStore: any UserPlanStoring
    @ObservationIgnored private let bookmarkSyncCoordinator: BookmarkSyncCoordinator?
    @ObservationIgnored private let primarySharedPlanProvider:
        (any PrimarySharedPlanCircleProviding)?
    @ObservationIgnored let eventNumber: Int
    /// Which level shows a table; nil on the raster map, which has no
    /// levels and no level switcher.
    @ObservationIgnored let levelResolver: VenueLevelResolver?
    @ObservationIgnored private let levelDefaults: UserDefaults
    /// How venues and tables are placed; nil reads
    /// `VectorBaseMapSwitch.isEnabled(forComiket:)` on
    /// each load. Tests set a registration of their own.
    @ObservationIgnored private let placementOverride: VenuePlacementSource?
    private var placementSource: VenuePlacementSource {
        placementOverride ?? .current(eventNumber: eventNumber)
    }
    static let venueLevelDefaultsKey = "cominavi.map.venueLevel"
    @ObservationIgnored private let artworkCache = NSCache<NSNumber, CGImage>()
    @ObservationIgnored private var sceneCache: [CatalogMapScene.ID: CatalogMapScene] = [:]
    @ObservationIgnored private var sceneTask: Task<Void, Never>?
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var viewportTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var genreTask: Task<Void, Never>?
    @ObservationIgnored private var bookmarkTask: Task<Void, Never>?
    @ObservationIgnored private var bookmarkUpdatesTask: Task<Void, Never>?
    @ObservationIgnored private var bookmarkSyncTask: Task<Void, Never>?
    @ObservationIgnored private var primarySharedPlanTask: Task<Void, Never>?
    @ObservationIgnored private var hasAttemptedInitialBookmarkSync = false

    #if DEBUG
        var cachedSceneDays: Set<Int> {
            Set(sceneCache.keys.map(\.day))
        }

        var retainedSceneDays: Set<Int> {
            var retained = cachedSceneDays
            if let scene {
                retained.insert(scene.id.day)
            }
            if let campusScene {
                retained.insert(campusScene.id.day)
            }
            return retained
        }
    #endif

    var halls: [UFDSchema.DayHall] {
        days.first(where: { $0.dayIndex == selectedDay })?.halls ?? []
    }

    var searchResultCount: Int {
        searchResultGroups.reduce(0) { $0 + $1.results.count }
    }

    var favoriteBookmarks: [Int: MapBookmark] {
        bookmarks.filter { $0.value.isFavorite }
    }

    init(
        days: [UFDSchema.Day],
        eventNumber: Int,
        selectedDay: Int? = nil,
        selectedMapID: Int? = nil,
        initialScope: Scope = .campus,
        catalog: any MapCatalog,
        detailArtworkLoader: (any CircleDetailArtworkLoading)? = nil,
        userPlanStore: any UserPlanStoring,
        bookmarkSyncCoordinator: BookmarkSyncCoordinator? = nil,
        primarySharedPlanProvider: (any PrimarySharedPlanCircleProviding)? = nil,
        levelResolver: VenueLevelResolver? = nil,
        levelDefaults: UserDefaults = .standard,
        placementSource: VenuePlacementSource? = nil
    ) {
        self.days = days
        self.eventNumber = eventNumber
        self.levelResolver = levelResolver ?? .current(eventNumber: eventNumber)
        self.levelDefaults = levelDefaults
        placementOverride = placementSource
        let storedLevel = levelDefaults.integer(forKey: Self.venueLevelDefaultsKey)
        venueLevel = VenueStyleFilter.levels.contains(storedLevel) ? storedLevel : VenueStyleFilter.defaultLevel
        let initialDay = selectedDay ?? days.first?.dayIndex ?? 1
        self.selectedDay = initialDay
        self.selectedMapID =
            selectedMapID
            ?? days.first(where: { $0.dayIndex == initialDay })?.halls.first?.externalMapId
            ?? 1
        scope = initialScope
        self.catalog = catalog
        self.detailArtworkLoader = detailArtworkLoader
        self.userPlanStore = userPlanStore
        self.bookmarkSyncCoordinator = bookmarkSyncCoordinator
        self.primarySharedPlanProvider = primarySharedPlanProvider
        artworkCache.totalCostLimit = 24 * 1_024 * 1_024
    }

    deinit {
        sceneTask?.cancel()
        selectionTask?.cancel()
        viewportTask?.cancel()
        searchTask?.cancel()
        genreTask?.cancel()
        bookmarkTask?.cancel()
        bookmarkUpdatesTask?.cancel()
        bookmarkSyncTask?.cancel()
        primarySharedPlanTask?.cancel()
    }

    func load() {
        sceneTask?.cancel()
        selectionTask?.cancel()
        viewportTask?.cancel()
        searchTask?.cancel()
        genreTask?.cancel()
        bookmarkTask?.cancel()
        selection = nil
        visibleCirclePlacements = []
        visibleCircleArtwork = [:]
        searchMatches = []
        isSearching = false
        genrePlacements = []
        bookmarks = [:]
        primarySharedPlanCircles = []
        sceneError = nil
        if locatedUser?.sceneID.day != selectedDay {
            locatedUser = nil
        }
        if destination?.sceneID.day != selectedDay {
            destination = nil
        }
        phase = .loading
        observeBookmarkUpdates()
        loadBookmarks()
        refreshPrimarySharedPlanCircles()

        let day = selectedDay
        let mapID = selectedMapID
        let scope = scope
        let halls = halls
        let cachedScenes = sceneCache
        let eventNumber = eventNumber
        let placementSource = placementSource
        // The vector map draws an open hall inside the campus too, so a hall
        // opened on another day (a day change from an open hall) still needs
        // the whole campus; its scenes carry no raster to fall back on.
        let loadsCampus = scope == .campus || VectorBaseMapSwitch.isEnabled(forComiket: eventNumber)
        sceneTask = Task { [weak self, catalog] in
            do {
                if loadsCampus {
                    var scenes: [Int: CatalogMapScene] = [:]
                    var firstError: Error?
                    for hall in halls {
                        try Task.checkCancellation()
                        let sceneID = CatalogMapScene.ID(day: day, mapID: hall.externalMapId)
                        if let cachedScene = cachedScenes[sceneID] {
                            scenes[hall.externalMapId] = cachedScene
                            continue
                        }
                        do {
                            let loaded = try await catalog.mapScene(
                                day: day,
                                mapID: hall.externalMapId,
                                comiketNo: eventNumber
                            )
                            try Task.checkCancellation()
                            scenes[hall.externalMapId] = loaded
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            firstError = firstError ?? error
                        }
                    }
                    try Task.checkCancellation()
                    guard !scenes.isEmpty else {
                        throw firstError ?? MapScreenError.missingCampusVenues
                    }
                    guard
                        let campus = BigSightCampusLayout.make(
                            eventNumber: eventNumber,
                            day: day,
                            halls: halls,
                            scenes: scenes,
                            placement: placementSource
                        )
                    else {
                        throw MapScreenError.missingCampusVenues
                    }
                    guard let self, self.selectedDay == day, self.scope == scope else { return }
                    for scene in scenes.values {
                        self.sceneCache[scene.id] = scene
                    }
                    if self.scene?.id.day != day {
                        self.scene = nil
                    }
                    self.campusScene = campus
                    if scope == .venue {
                        guard self.selectedMapID == mapID, let venueScene = scenes[mapID] else {
                            throw MapScreenError.missingCampusVenues
                        }
                        self.scene = venueScene
                        if self.showsGenreOverlay {
                            self.loadGenrePlacements()
                        }
                    }
                    self.phase = .ready
                    if !self.searchQuery.isEmpty {
                        self.updateSearchQuery(self.searchQuery)
                    }
                    return
                }

                let scene = try await catalog.mapScene(day: day, mapID: mapID, comiketNo: eventNumber)
                try Task.checkCancellation()
                guard let self,
                    self.selectedDay == day,
                    self.selectedMapID == mapID,
                    self.scope == scope
                else {
                    return
                }
                self.sceneCache[scene.id] = scene
                if self.campusScene?.id.day != day {
                    self.campusScene = nil
                }
                self.scene = scene
                self.phase = .ready
                if self.showsGenreOverlay {
                    self.loadGenrePlacements()
                }
                if !self.searchQuery.isEmpty {
                    self.updateSearchQuery(self.searchQuery)
                }
                self.loadBookmarks()
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                    self.selectedDay == day,
                    self.scope == scope,
                    scope == .campus || self.selectedMapID == mapID
                else {
                    return
                }
                if self.scene?.id.day != day {
                    self.scene = nil
                }
                if self.campusScene?.id.day != day {
                    self.campusScene = nil
                }
                let hasCurrentScene = switch scope {
                case .campus:
                    self.campusScene?.id.day == day
                case .venue:
                    self.scene?.id == CatalogMapScene.ID(day: day, mapID: mapID)
                }
                if hasCurrentScene {
                    self.phase = .ready
                    self.sceneError = error.localizedDescription
                } else {
                    self.scene = nil
                    self.campusScene = nil
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    func select(day: Int) {
        guard selectedDay != day else { return }
        selectedDay = day
        // Full hall artwork is decoded into each scene. Retaining scenes from
        // prior days can otherwise keep another campus worth of large images
        // alive after the visible transition has completed.
        sceneCache = sceneCache.filter { $0.key.day == day }
        selectedMapID = halls.first?.externalMapId ?? selectedMapID
        load()
    }

    func select(mapID: Int) {
        guard scope != .venue || selectedMapID != mapID else { return }
        scope = .venue
        selectedMapID = mapID
        if let cachedScene = sceneCache[.init(day: selectedDay, mapID: mapID)]
            ?? campusScene?.venues.first(where: {
                $0.id == mapID && $0.scene.id.day == selectedDay
            })?.scene
        {
            activateVenue(cachedScene)
        } else {
            load()
        }
    }

    func showCampus() {
        guard scope != .campus else { return }
        scope = .campus
        if showsGenreOverlay {
            toggleGenreOverlay()
        }
        selection = nil
        visibleCirclePlacements = []
        visibleCircleArtwork = [:]
        genrePlacements = []
        if campusScene?.id.day == selectedDay {
            phase = .ready
        } else {
            load()
        }
    }

    /// Venue options for `day`, or for the selected day when `nil`. Only the
    /// selected day's campus replaces the map's campus scene.
    func whereAmIVenues(day requestedDay: Int? = nil) async throws -> [WhereAmIVenueOption] {
        let day = requestedDay ?? selectedDay
        let halls = days.first(where: { $0.dayIndex == day })?.halls ?? []
        var scenes: [Int: CatalogMapScene] = [:]
        var firstError: Error?

        for hall in halls {
            let sceneID = CatalogMapScene.ID(day: day, mapID: hall.externalMapId)
            if let cached = sceneCache[sceneID] {
                scenes[hall.externalMapId] = cached
                continue
            }
            do {
                let loaded = try await catalog.mapScene(day: day, mapID: hall.externalMapId, comiketNo: eventNumber)
                try Task.checkCancellation()
                if selectedDay == day {
                    // Only the selected day's scenes enter the map's cache.
                    sceneCache[loaded.id] = loaded
                } else if requestedDay == nil {
                    // A lookup for "the current day" is obsolete once the map
                    // switches day. An explicit day (Go to Space keeps its own
                    // day until the attendee confirms) still gets its venues.
                    throw CancellationError()
                }
                scenes[hall.externalMapId] = loaded
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
            }
        }

        guard !scenes.isEmpty else {
            throw firstError ?? MapScreenError.missingCampusVenues
        }
        guard
            let campus = BigSightCampusLayout.make(
                eventNumber: eventNumber,
                day: day,
                halls: halls,
                scenes: scenes,
                placement: placementSource
            )
        else {
            throw MapScreenError.missingCampusVenues
        }
        if selectedDay == day {
            campusScene = campus
        } else if requestedDay == nil {
            throw CancellationError()
        }
        let hallsByMapID = Dictionary(uniqueKeysWithValues: halls.map { ($0.externalMapId, $0) })
        return campus.venues.map { placement in
            WhereAmIVenueOption(
                displayName: hallsByMapID[placement.id].map(BigSightVenue.localizedHallName(for:))
                    ?? placement.kind.displayName,
                placement: placement
            )
        }
    }

    /// Shows the attendee's position. With the vector map the map changes to
    /// the level of the space they are at, as it does for a selected circle
    /// (cominavi/cominavi#84).
    func locateUser(_ user: LocatedMapUser) {
        locatedUser = user
        selection = nil
        setSearchPresented(false)
        if changesLevel(user) {
            showLevel(of: user)
        }

        guard scope != .venue || selectedMapID != user.sceneID.mapID else { return }
        select(mapID: user.sceneID.mapID)
    }

    func updateGPSLocatedUser(_ user: LocatedMapUser) {
        guard user.source == .gps else {
            assertionFailure("GPS updates require a GPS-sourced user")
            return
        }
        guard let current = locatedUser,
            current.source == .gps,
            current.sceneID == user.sceneID
        else {
            locateUser(user)
            return
        }
        let previousLevels = current.hallOfFix == nil ? nil : levels(of: current)
        locatedUser = user
        // The level follows the attendee into a hall on another level. While
        // they stay on the same level, a level they chose themselves stays.
        if changesLevel(user), levels(of: user) != previousLevels {
            showLevel(of: user)
        }
    }

    func show(_ destination: MapDestination) {
        self.destination = destination
        selection = nil
        setSearchPresented(false)
        if let table = loadedTable(destination.tableID, in: destination.sceneID) {
            showLevel(of: table, mapID: destination.sceneID.mapID)
        }
    }

    /// Shows a shared location (a friend's link, or "Show on map" in a
    /// circle's details or Shared Plans) as the destination, on the level of
    /// its hall. False when the catalog has no such space. The caller selects
    /// the location's day first.
    func showSharedLocation(_ location: SharedComiketLocation) async throws -> Bool {
        let venues = try await whereAmIVenues()
        try Task.checkCancellation()
        guard let venue = venues.first(where: { $0.placement.scene.id == location.sceneID }),
            let table = venue.placement.scene.tableByID[location.tableID]
        else {
            return false
        }
        show(WhereAmIResolver.destination(at: table, in: venue, subspace: location.subspace))
        return true
    }

    // MARK: Levels

    /// Whether the map shows the level switcher: only the vector map has
    /// levels. The shipping raster map keeps its look until acceptance
    /// round 1 (cominavi/cominavi#70 decision 12).
    var showsLevelControl: Bool { levelResolver != nil }

    func select(level: Int) {
        guard VenueStyleFilter.levels.contains(level) else { return }
        venueLevel = level
    }

    /// The level of a search result when the map does not show it now, so
    /// the result can say where it is; nil when it is on the current level.
    func otherLevel(of result: SearchResult) -> Int? {
        guard let levels = levelResolver?.levels(of: result.table, mapID: result.mapID),
            !levels.contains(venueLevel)
        else { return nil }
        return VenueLevels.level(showing: levels, current: venueLevel)
    }

    /// Changes to the level of the table's hall when the map does not show
    /// it: a selected circle, a search result, a destination.
    private func showLevel(of table: CatalogMapTable, mapID: Int) {
        guard let levelResolver else { return }
        venueLevel = levelResolver.level(showing: table, mapID: mapID, current: venueLevel)
    }

    /// Whether placing the user may change the level: a space the attendee
    /// chose does, a GPS fix only inside a hall. Outside every hall (a 2F
    /// bridge, a plaza) the fix's table only names the nearest space.
    private func changesLevel(_ user: LocatedMapUser) -> Bool {
        user.source != .gps || user.hallOfFix != nil
    }

    private func showLevel(of user: LocatedMapUser) {
        guard let table = loadedTable(user.tableID, in: user.sceneID) else { return }
        showLevel(of: table, mapID: user.sceneID.mapID)
    }

    private func levels(of user: LocatedMapUser) -> [Int]? {
        guard let table = loadedTable(user.tableID, in: user.sceneID) else { return nil }
        return levelResolver?.levels(of: table, mapID: user.sceneID.mapID)
    }

    private func loadedTable(_ tableID: CatalogMapTable.ID, in sceneID: CatalogMapScene.ID) -> CatalogMapTable? {
        if let venue = campusScene?.venues.first(where: { $0.scene.id == sceneID }) {
            return venue.scene.tableByID[tableID]
        }
        return (sceneCache[sceneID] ?? (scene?.id == sceneID ? scene : nil))?.tableByID[tableID]
    }

    func clearDestination() {
        destination = nil
    }

    private func activateVenue(_ cachedScene: CatalogMapScene) {
        sceneTask?.cancel()
        selectionTask?.cancel()
        viewportTask?.cancel()
        genreTask?.cancel()
        bookmarkTask?.cancel()
        primarySharedPlanTask?.cancel()
        selection = nil
        scene = cachedScene
        visibleCirclePlacements = []
        visibleCircleArtwork = [:]
        genrePlacements = []
        phase = .ready
        if showsGenreOverlay {
            loadGenrePlacements()
        }
        loadBookmarks()
        refreshPrimarySharedPlanCircles()
    }

    @discardableResult
    func locateUser(
        at point: CGPoint,
        nearest table: CatalogMapTable,
        subspace: Int,
        mapID: Int? = nil
    ) -> LocatedMapUser? {
        let targetMapID = mapID ?? selectedMapID
        let placement =
            campusScene?.venues.first { venue in
                venue.id == targetMapID && venue.scene.tableByID[table.id] == table
            } ?? standalonePlacement(mapID: targetMapID, table: table)
        guard let placement
        else {
            return nil
        }

        let venue = WhereAmIVenueOption(
            displayName: halls.first(where: { $0.externalMapId == targetMapID })
                .map(BigSightVenue.localizedHallName(for:))
                ?? placement.kind.displayName,
            placement: placement
        )
        let user = WhereAmIResolver.locatedUser(
            at: table,
            in: venue,
            subspace: subspace,
            point: point,
            headingDegrees: nil,
            locationReading: nil,
            source: .mapLongPress
        )
        locateUser(user)
        return user
    }

    private func standalonePlacement(
        mapID: Int,
        table: CatalogMapTable
    ) -> BigSightVenuePlacement? {
        guard let scene,
            scene.id == CatalogMapScene.ID(day: selectedDay, mapID: mapID),
            scene.tableByID[table.id] == table,
            let campus = BigSightCampusLayout.make(
                eventNumber: eventNumber,
                day: selectedDay,
                halls: halls,
                scenes: [mapID: scene],
                placement: placementSource
            )
        else { return nil }
        return campus.venues.first
    }

    func select(circle: CatalogMapCircle) {
        guard selection?.circles.contains(where: { $0.id == circle.id }) == true else { return }
        selection?.selectedCircleID = circle.id
    }

    func select(table: CatalogMapTable, preferredSubspace: Int) {
        selectionTask?.cancel()
        showLevel(of: table, mapID: selectedMapID)
        selection = Selection(
            table: table,
            preferredSubspace: preferredSubspace,
            circles: [],
            selectedCircleID: nil,
            imageDataByCircleID: [:],
            isLoading: true,
            address: ComiketSpaceAddress(
                day: selectedDay,
                hallName: table.hallName ?? fallbackHallName,
                blockName: table.blockName,
                spaceNumber: table.id.spaceNumber,
                subspace: preferredSubspace
            )
        )

        let day = selectedDay
        selectionTask = Task { [weak self, catalog] in
            do {
                let circles = try await catalog.circles(day: day, tableID: table.id)
                try Task.checkCancellation()
                guard let self, self.selection?.id == table.id else { return }
                let selected =
                    circles.first(where: { $0.subspace == preferredSubspace }) ?? circles.first
                self.selection?.circles = circles
                self.selection?.selectedCircleID = selected?.id
                self.selection?.isLoading = false

                let images = (try? await catalog.circleImages(circleIDs: circles.map(\.id))) ?? [:]
                try Task.checkCancellation()
                guard self.selection?.id == table.id else { return }
                self.selection?.imageDataByCircleID = images

                guard let detailArtworkLoader else { return }
                let bestImages = await withTaskGroup(
                    of: (Int, Data?).self,
                    returning: [Int: Data].self
                ) { group in
                    for circle in circles {
                        let fallback = images[circle.id]
                        group.addTask {
                            let image = await detailArtworkLoader.bestImageData(
                                for: circle,
                                fallback: fallback
                            )
                            return (circle.id, image)
                        }
                    }

                    var loaded: [Int: Data] = [:]
                    for await (circleID, image) in group {
                        if let image {
                            loaded[circleID] = image
                        }
                    }
                    return loaded
                }
                try Task.checkCancellation()
                guard self.selection?.id == table.id else { return }
                self.selection?.imageDataByCircleID.merge(bestImages) { _, best in best }

                let decodedBestImages = try await Self.decodeImages(bestImages)
                try Task.checkCancellation()
                guard self.selection?.id == table.id else { return }
                let visibleCircleIDs = Set(self.visibleCirclePlacements.map(\.circleID))
                for (circleID, image) in decodedBestImages {
                    self.artworkCache.setObject(
                        image,
                        forKey: NSNumber(value: circleID),
                        cost: image.bytesPerRow * image.height
                    )
                    if visibleCircleIDs.contains(circleID) {
                        self.visibleCircleArtwork[circleID] = image
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.selection?.id == table.id else { return }
                self.selection?.isLoading = false
            }
        }
    }

    /// The catalog (Japanese) hall name for an address. It feeds the
    /// canonical Japanese text that staff read, so the last resort stays
    /// "会場"; the UI shows it through `ComiketSpaceAddress.localizedHallName`.
    private var fallbackHallName: String {
        if let venue = campusScene?.venues.first(where: { $0.id == selectedMapID }) {
            return WhereAmIResolver.canonicalVenueName(for: venue.kind)
        }
        return halls.first(where: { $0.externalMapId == selectedMapID })?.name ?? "会場"
    }

    /// Closing search keeps the query, so reopening it restores the results.
    func setSearchPresented(_ isPresented: Bool) {
        isSearchPresented = isPresented
    }

    /// Searches every event day, current day first. A query that reads as a
    /// space code ("東A01a") resolves to that table before the text matches.
    func updateSearchQuery(_ query: String) {
        searchQuery = query
        searchTask?.cancel()
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalizedQuery.isEmpty, phase == .ready else {
            isSearching = false
            searchMatches = []
            searchResultGroups = []
            return
        }

        isSearching = true
        let currentDay = selectedDay
        let searchDays =
            [currentDay] + days.map(\.dayIndex).filter { $0 != currentDay }.sorted()
        let spaceCode = ComiketSpaceCodeQuery.parse(normalizedQuery)
        searchTask = Task { [weak self, catalog] in
            do {
                try await Task.sleep(for: .milliseconds(80))
                guard let self else { return }
                var groups: [SearchResultGroup] = []
                for day in searchDays {
                    var results: [SearchResult] = []
                    if let spaceCode, spaceCode.day == nil || spaceCode.day == day {
                        results += await self.spaceCodeResults(for: spaceCode, day: day)
                    }
                    let matches = try await catalog.search(day: day, query: normalizedQuery)
                    let resolvedIDs = Set(results.map(\.id))
                    results += await self.searchResults(for: matches, day: day)
                        .filter { !resolvedIDs.contains($0.id) }
                    try Task.checkCancellation()
                    if !results.isEmpty {
                        groups.append(SearchResultGroup(day: day, results: results))
                    }
                }
                guard self.selectedDay == currentDay,
                    self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                        == normalizedQuery
                else {
                    return
                }
                self.searchResultGroups = groups
                self.searchMatches =
                    groups.first(where: { $0.day == currentDay })?.results
                    .compactMap(\.searchMatch) ?? []
                self.isSearching = false
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.searchMatches = []
                self.searchResultGroups = []
                self.isSearching = false
            }
        }
    }

    /// Opens a search result, switching day and hall first when needed.
    func select(_ result: SearchResult) {
        open(
            table: result.table,
            mapID: result.mapID,
            day: result.day,
            preferredSubspace: result.subspace
        )
    }

    /// Shows the circle sheet for a table on any day and hall. The day and
    /// hall switch first so the sheet and the map agree.
    func open(table: CatalogMapTable, mapID: Int, day: Int, preferredSubspace: Int) {
        if day != selectedDay {
            select(day: day)
        }
        if scope != .venue || selectedMapID != mapID {
            select(mapID: mapID)
        }
        select(table: table, preferredSubspace: preferredSubspace)
    }

    #if DEBUG
        /// Opens the circle sheet for a catalog location on the selected day,
        /// as a search result does (`-cominavi-ui-testing-map-open`,
        /// `MapUITestingHooks`). The launch request is consumed only when
        /// the hall loads and the sheet opens.
        func open(_ location: CatalogBookmarkLocation) async throws {
            precondition(location.day == selectedDay, "-cominavi-ui-testing-map-open: switch the day first")
            let scene = try await loadScene(day: location.day, mapID: location.mapID)
            guard let table = scene.tableByID[location.tableID] else {
                fatalError("-cominavi-ui-testing-map-open: no table \(location.tableID) on map \(location.mapID)")
            }
            guard selectedDay == location.day else { throw CancellationError() }
            MapUITestingHooks.didOpenCircle()
            open(
                table: table,
                mapID: location.mapID,
                day: location.day,
                preferredSubspace: location.subspace
            )
        }
    #endif

    /// Pins the space in the open circle sheet as the walking destination.
    func pinSelectionAsDestination() {
        guard let selection else { return }
        let table = selection.table
        let placement =
            campusScene?.venues.first { venue in
                venue.scene.id.day == selectedDay && venue.scene.tableByID[table.id] == table
            } ?? standalonePlacement(mapID: selectedMapID, table: table)
        guard let placement else { return }
        let venue = WhereAmIVenueOption(
            displayName: halls.first(where: { $0.externalMapId == placement.id })
                .map(BigSightVenue.localizedHallName(for:))
                ?? placement.kind.displayName,
            placement: placement
        )
        show(
            WhereAmIResolver.destination(
                at: table,
                in: venue,
                subspace: selection.selectedAddress.subspace
            ))
    }

    private func spaceCodeResults(
        for code: ComiketSpaceCodeQuery,
        day: Int
    ) async -> [SearchResult] {
        let dayHalls = days.first(where: { $0.dayIndex == day })?.halls ?? []
        var exactTables: [(mapID: Int, table: CatalogMapTable)] = []
        var caselessTables: [(mapID: Int, table: CatalogMapTable)] = []
        for hall in dayHalls {
            if let direction = code.direction,
                BigSightVenue.direction(matching: "\(hall.name) \(hall.mapName)") != direction
            {
                continue
            }
            guard let scene = try? await loadScene(day: day, mapID: hall.externalMapId) else {
                continue
            }
            for table in scene.tables where table.id.spaceNumber == code.spaceNumber {
                if code.matches(blockName: table.blockName) {
                    exactTables.append((hall.externalMapId, table))
                } else if code.matches(blockName: table.blockName, ignoringCase: true) {
                    caselessTables.append((hall.externalMapId, table))
                }
            }
        }

        var results: [SearchResult] = []
        for (mapID, table) in exactTables.isEmpty ? caselessTables : exactTables {
            let circles = (try? await catalog.circles(day: day, tableID: table.id)) ?? []
            let matching = circles.filter { code.subspace == nil || $0.subspace == code.subspace }
            if matching.isEmpty {
                // An unassigned table is still a place the attendee can walk to.
                results.append(
                    searchResult(
                        day: day,
                        mapID: mapID,
                        table: table,
                        subspace: code.subspace ?? 0,
                        circleID: nil,
                        circleName: "",
                        penName: "",
                        isSpaceCodeMatch: true
                    ))
            }
            for circle in matching {
                results.append(
                    searchResult(
                        day: day,
                        mapID: mapID,
                        table: table,
                        subspace: circle.subspace,
                        circleID: circle.id,
                        circleName: circle.circleName,
                        penName: circle.penName,
                        isSpaceCodeMatch: true
                    ))
            }
        }
        return results
    }

    private func searchResults(
        for matches: [CatalogMapSearchMatch],
        day: Int
    ) async -> [SearchResult] {
        var scenes: [Int: CatalogMapScene] = [:]
        for mapID in Set(matches.map(\.mapID)) {
            scenes[mapID] = try? await loadScene(day: day, mapID: mapID)
        }
        return matches.compactMap { match in
            guard let table = scenes[match.mapID]?.tableByID[match.tableID] else { return nil }
            return searchResult(
                day: day,
                mapID: match.mapID,
                table: table,
                subspace: match.subspace,
                circleID: match.id,
                circleName: match.circleName,
                penName: match.penName,
                isSpaceCodeMatch: false
            )
        }
    }

    private func searchResult(
        day: Int,
        mapID: Int,
        table: CatalogMapTable,
        subspace: Int,
        circleID: Int?,
        circleName: String,
        penName: String,
        isSpaceCodeMatch: Bool
    ) -> SearchResult {
        SearchResult(
            id: circleID.map { "\(day)-circle-\($0)" }
                ?? "\(day)-table-\(table.id.blockID)-\(table.id.spaceNumber)-\(subspace)",
            day: day,
            mapID: mapID,
            table: table,
            subspace: subspace,
            circleID: circleID,
            circleName: circleName,
            penName: penName,
            isSpaceCodeMatch: isSpaceCodeMatch,
            address: ComiketSpaceAddress(
                day: day,
                hallName: table.hallName ?? catalogHallName(day: day, mapID: mapID),
                blockName: table.blockName,
                spaceNumber: table.id.spaceNumber,
                subspace: subspace
            )
        )
    }

    /// The Japanese hall name for an address on any day, used when the
    /// catalog table carries no area name of its own.
    private func catalogHallName(day: Int, mapID: Int) -> String {
        let hall = days.first(where: { $0.dayIndex == day })?.halls
            .first(where: { $0.externalMapId == mapID })
        if let hall, let kind = BigSightVenue.kind(matching: "\(hall.name) \(hall.mapName)") {
            return WhereAmIResolver.canonicalVenueName(for: kind)
        }
        return hall?.name ?? "会場"
    }

    private func loadScene(day: Int, mapID: Int) async throws -> CatalogMapScene {
        let sceneID = CatalogMapScene.ID(day: day, mapID: mapID)
        if let cached = sceneCache[sceneID] {
            return cached
        }
        let loaded = try await catalog.mapScene(day: day, mapID: mapID, comiketNo: eventNumber)
        sceneCache[loaded.id] = loaded
        return loaded
    }

    func toggleGenreOverlay() {
        showsGenreOverlay.toggle()
        if showsGenreOverlay {
            loadGenrePlacements()
        } else {
            genreTask?.cancel()
            genrePlacements = []
        }
    }

    func bookmark(for circle: CatalogMapCircle?) -> MapBookmark? {
        guard let publicCircleID = circle?.publicCircleID else { return nil }
        return favoriteBookmarks[publicCircleID]
    }

    func toggleBookmark() {
        guard let selection,
            let circle = selection.selectedCircle,
            let publicCircleID = circle.publicCircleID,
            let scene
        else {
            return
        }

        let existingBookmark = bookmarks[publicCircleID]
        let isFavorite = existingBookmark?.isFavorite == true
        AppTrack.userIntent(
            isFavorite ? .favoriteRemoved : .favoriteAdded,
            data: [
                "event_number": eventNumber,
                "public_circle_id": publicCircleID,
                "source": "map",
            ]
        )
        bookmarkTask?.cancel()
        bookmarkError = nil

        if var existing = existingBookmark, isFavorite {
            let previousBookmarks = bookmarks
            bookmarks[publicCircleID] = nil
            existing.modifiedAt = Date()
            existing.syncState = .pendingDelete
            bookmarkTask = Task { [weak self, userPlanStore] in
                do {
                    try await userPlanStore.upsert(existing)
                    guard let self else { return }
                    self.scheduleBookmarkSync()
                } catch {
                    guard let self else { return }
                    self.bookmarks = previousBookmarks
                    self.bookmarkError = error.localizedDescription
                }
            }
            return
        }

        var bookmark = existingBookmark ?? MapBookmark(
            eventNumber: eventNumber,
            publicCircleID: publicCircleID,
            catalogCircleID: circle.id,
            updateID: circle.updateID,
            day: selectedDay,
            mapID: scene.id.mapID,
            tableID: selection.table.id,
            subspace: circle.subspace,
            color: .orange,
            memo: "",
            modifiedAt: Date(),
            syncState: .pendingUpsert
        )
        bookmark.color = .orange
        bookmark.modifiedAt = Date()
        bookmark.syncState = .pendingUpsert
        let previousBookmarks = bookmarks
        bookmarks[publicCircleID] = bookmark
        persist(bookmark, restoring: previousBookmarks)
    }

    private func persist(
        _ bookmark: MapBookmark,
        restoring previousBookmarks: [Int: MapBookmark]? = nil
    ) {
        bookmarkTask?.cancel()
        bookmarkError = nil
        bookmarkTask = Task { [weak self, userPlanStore] in
            do {
                try await userPlanStore.upsert(bookmark)
                guard let self else { return }
                self.scheduleBookmarkSync()
            } catch {
                guard let self else { return }
                if let previousBookmarks {
                    self.bookmarks = previousBookmarks
                } else {
                    self.bookmarks[bookmark.publicCircleID] = nil
                }
                self.bookmarkError = error.localizedDescription
            }
        }
    }

    private func loadBookmarks() {
        bookmarkTask?.cancel()
        let day = selectedDay
        bookmarkTask = Task { [weak self, userPlanStore, eventNumber] in
            do {
                let bookmarks = try await userPlanStore.allBookmarks(eventNumber: eventNumber)
                try Task.checkCancellation()
                guard let self, self.selectedDay == day else { return }
                self.bookmarks = Dictionary(
                    uniqueKeysWithValues: bookmarks.lazy
                        .filter { $0.day == day && $0.syncState != .pendingDelete }
                        .map { ($0.publicCircleID, $0) }
                )
                if !self.hasAttemptedInitialBookmarkSync {
                    self.hasAttemptedInitialBookmarkSync = true
                    self.scheduleBookmarkSync(delay: .zero)
                }
            } catch is CancellationError {
                // A newer load (another day) replaced this one.
                return
            } catch {
                guard let self else { return }
                self.bookmarkError = error.localizedDescription
            }
        }
    }

    private func observeBookmarkUpdates() {
        guard bookmarkUpdatesTask == nil else { return }
        bookmarkUpdatesTask = Task { [weak self, userPlanStore, eventNumber] in
            let updates = await userPlanStore.bookmarkUpdates(eventNumber: eventNumber)
            for await _ in updates {
                guard !Task.isCancelled, let self else { return }
                await self.refreshBookmarksFromStore()
            }
        }
    }

    private func refreshBookmarksFromStore() async {
        let day = selectedDay
        do {
            let bookmarks = try await userPlanStore.allBookmarks(eventNumber: eventNumber)
            try Task.checkCancellation()
            guard selectedDay == day else { return }
            self.bookmarks = Dictionary(
                uniqueKeysWithValues: bookmarks.lazy
                    .filter { $0.day == day && $0.syncState != .pendingDelete }
                    .map { ($0.publicCircleID, $0) }
            )
        } catch is CancellationError {
            return
        } catch {
            bookmarkError = error.localizedDescription
        }
    }

    func refreshPrimarySharedPlanCircles() {
        primarySharedPlanTask?.cancel()
        guard let primarySharedPlanProvider else {
            primarySharedPlanCircles = []
            return
        }

        let eventNumber = eventNumber
        let day = selectedDay
        primarySharedPlanTask = Task { [weak self, catalog, primarySharedPlanProvider] in
            let publicCircleIDs = await primarySharedPlanProvider.publicCircleIDs(
                eventNumber: eventNumber
            )
            guard !Task.isCancelled else { return }
            guard !publicCircleIDs.isEmpty else {
                guard let self, self.selectedDay == day else { return }
                self.primarySharedPlanCircles = []
                return
            }

            do {
                let locations = try await catalog.bookmarkLocations(
                    publicCircleIDs: Array(publicCircleIDs)
                )
                let markers = await primarySharedPlanProvider.markers(eventNumber: eventNumber)
                try Task.checkCancellation()
                guard let self, self.selectedDay == day else { return }
                self.primarySharedPlanCircles = locations.filter {
                    $0.day == day
                }.map { location in
                    var location = location
                    location.planMarker = markers[location.publicCircleID]
                    return location
                }.sorted { $0.publicCircleID < $1.publicCircleID }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.selectedDay == day else { return }
                self.primarySharedPlanCircles = []
            }
        }
    }

    private func scheduleBookmarkSync(delay: Duration = .milliseconds(350)) {
        guard let bookmarkSyncCoordinator else { return }
        bookmarkSyncTask?.cancel()
        let eventNumber = eventNumber
        let day = selectedDay
        bookmarkSyncTask = Task { [weak self, userPlanStore] in
            do {
                if delay != .zero {
                    try await Task.sleep(for: delay)
                }
                try await bookmarkSyncCoordinator.sync()
                try Task.checkCancellation()
                let bookmarks = try await userPlanStore.allBookmarks(eventNumber: eventNumber)
                try Task.checkCancellation()
                guard let self else { return }
                if self.selectedDay == day {
                    self.bookmarks = Dictionary(
                        uniqueKeysWithValues: bookmarks.lazy
                            .filter { $0.day == day && $0.syncState != .pendingDelete }
                            .map { ($0.publicCircleID, $0) }
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                Self.logger.error(
                    "Bookmark synchronization failed: \(error.localizedDescription, privacy: .public)"
                )
                #if DEBUG
                    print("Bookmark synchronization failed: \(error)")
                #endif
                self.bookmarkError = error.localizedDescription
            }
        }
    }

    func dismissBookmarkError() {
        bookmarkError = nil
    }

    func dismissSceneError() {
        sceneError = nil
    }

    private func loadGenrePlacements() {
        genreTask?.cancel()
        guard showsGenreOverlay, let scene else { return }
        let day = selectedDay
        let mapID = scene.id.mapID

        genreTask = Task { [weak self, catalog] in
            do {
                let placements = try await catalog.genrePlacements(day: day, mapID: mapID)
                try Task.checkCancellation()
                guard let self,
                    self.showsGenreOverlay,
                    self.selectedDay == day,
                    self.selectedMapID == mapID
                else {
                    return
                }
                self.genrePlacements = placements
            } catch {
                guard let self else { return }
                self.genrePlacements = []
            }
        }
    }

    func updateViewport(_ viewport: CatalogMapViewport) {
        guard viewport.sceneID == scene?.id else { return }
        viewportTask?.cancel()

        guard viewport.wantsCircleArtwork else {
            visibleCirclePlacements = []
            visibleCircleArtwork = [:]
            return
        }

        viewportTask = Task { [weak self, catalog] in
            do {
                try await Task.sleep(for: .milliseconds(140))
                let placements = try await catalog.circlePlacements(in: viewport)
                try Task.checkCancellation()
                guard let self, self.scene?.id == viewport.sceneID else { return }

                var artwork: [Int: CGImage] = [:]
                var missingIDs: [Int] = []
                for circleID in Set(placements.map(\.circleID)) {
                    if let cached = self.artworkCache.object(forKey: NSNumber(value: circleID)) {
                        artwork[circleID] = cached
                    } else {
                        missingIDs.append(circleID)
                    }
                }

                if !missingIDs.isEmpty {
                    let imageData = try await catalog.circleImages(circleIDs: missingIDs)
                    let decoded = try await Self.decodeImages(imageData)
                    try Task.checkCancellation()

                    for (circleID, image) in decoded {
                        self.artworkCache.setObject(
                            image,
                            forKey: NSNumber(value: circleID),
                            cost: image.bytesPerRow * image.height
                        )
                        artwork[circleID] = image
                    }
                }

                try Task.checkCancellation()
                guard self.scene?.id == viewport.sceneID else { return }
                self.visibleCirclePlacements = placements
                self.visibleCircleArtwork = artwork
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.visibleCirclePlacements = []
                self.visibleCircleArtwork = [:]
            }
        }
    }

    nonisolated private static func decodeImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(
            source, 0,
            [
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
    }

    nonisolated private static func decodeImages(
        _ imageData: [Int: Data]
    ) async throws -> [Int: CGImage] {
        try await decodeImages(imageData, using: decodeImage)
    }

    nonisolated static func decodeImages(
        _ imageData: [Int: Data],
        using decode: @escaping @Sendable (Data) -> CGImage?
    ) async throws -> [Int: CGImage] {
        let worker = Task.detached(priority: .userInitiated) {
            var decoded: [Int: CGImage] = [:]
            decoded.reserveCapacity(imageData.count)
            for (circleID, data) in imageData {
                try Task.checkCancellation()
                if let image = autoreleasepool(invoking: { decode(data) }) {
                    decoded[circleID] = image
                }
            }
            try Task.checkCancellation()
            return decoded
        }
        let decoded = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        return decoded
    }

    #if DEBUG
        static func fixture(
            primarySharedPlanProvider: (any PrimarySharedPlanCircleProviding)? = nil
        ) -> MapScreenModel {
            MapScreenModel(
                days: [
                    UFDSchema.Day(
                        id: "fixture-1",
                        dayIndex: 1,
                        date: DateComponents(year: 2026, month: 8, day: 15),
                        halls: [
                            UFDSchema.DayHall(
                                id: "fixture-hall",
                                name: "Fixture Hall",
                                mapName: "FIXTURE",
                                externalMapId: 1,
                                externalCorrespondingFloorId: 1,
                                areas: []
                            )
                        ]
                    )
                ],
                eventNumber: 104,
                initialScope: .venue,
                catalog: FixtureMapCatalog(),
                userPlanStore: InMemoryUserPlanStore(),
                primarySharedPlanProvider: primarySharedPlanProvider
            )
        }

        static func previewCampusFixture(
            userPlanStore: any UserPlanStoring = InMemoryUserPlanStore()
        ) -> MapScreenModel {
            MapScreenModel(
                days: [
                    UFDSchema.Day(
                        id: "campus-fixture-1",
                        dayIndex: 1,
                        date: DateComponents(year: 2026, month: 8, day: 15),
                        halls: [
                            previewHall(id: 101, name: "東123", mapName: "E123"),
                            previewHall(id: 102, name: "東7", mapName: "E7"),
                            previewHall(id: 103, name: "西12", mapName: "W12"),
                            previewHall(id: 104, name: "南12", mapName: "S12"),
                        ]
                    )
                ],
                eventNumber: 108,
                catalog: FixtureMapCatalog(),
                userPlanStore: userPlanStore
            )
        }

        private static func previewHall(id: Int, name: String, mapName: String) -> UFDSchema.DayHall
        {
            UFDSchema.DayHall(
                id: "campus-fixture-hall-\(id)",
                name: name,
                mapName: mapName,
                externalMapId: id,
                externalCorrespondingFloorId: id,
                areas: []
            )
        }
    #endif
}

private enum MapScreenError: LocalizedError {
    case missingCampusVenues

    var errorDescription: String? {
        String(localized: "This catalog does not contain a recognized Tokyo Big Sight venue map.")
    }
}
