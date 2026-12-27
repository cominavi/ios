import Foundation
import Observation

/// What the person decided about one Comiket's X results on this iPhone:
/// the circles marked Not a Match, and when the search they last added from
/// was made. It belongs to the account whose results it describes, so it is
/// kept per account (`AccountDefaults`) and goes when the account is
/// deleted. Without a verified account the results live in memory, and so
/// does this.
struct XCircleSearchMemory {
    private let defaults: UserDefaults
    private let dismissedKey: String?
    private let addedFromSearchKey: String?

    init(publicUserID: String?, eventNumber: Int, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        dismissedKey = publicUserID.map {
            AccountDefaults.key("x-search.not-a-match.c\(eventNumber)", publicUserID: $0)
        }
        addedFromSearchKey = publicUserID.map {
            AccountDefaults.key("x-search.added-from-search.c\(eventNumber)", publicUserID: $0)
        }
    }

    var dismissedIDs: Set<Int> {
        guard let dismissedKey else { return [] }
        return Set(defaults.array(forKey: dismissedKey) as? [Int] ?? [])
    }

    func setDismissedIDs(_ ids: Set<Int>) {
        guard let dismissedKey else { return }
        if ids.isEmpty {
            defaults.removeObject(forKey: dismissedKey)
        } else {
            defaults.set(Array(ids).sorted(), forKey: dismissedKey)
        }
    }

    var addedFromSearchAt: Date? {
        guard let addedFromSearchKey else { return nil }
        return (defaults.object(forKey: addedFromSearchKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    func setAddedFromSearchAt(_ date: Date?) {
        guard let addedFromSearchKey else { return }
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: addedFromSearchKey)
        } else {
            defaults.removeObject(forKey: addedFromSearchKey)
        }
    }
}

/// Find Circles from X for one Comiket: the search, its stored matches and
/// the favorites made from them. One instance per event lives in a
/// registry, so leaving the page does not cancel a search and the Profile
/// row can show its progress.
@MainActor
@Observable
final class XCircleSearch {
    enum Phase: Equatable {
        case loading
        case start
        case searching
        case review
        case results
    }

    struct Progress: Equatable {
        var accountsChecked = 0
        var circlesFound = 0
    }

    struct Match: Identifiable {
        let imported: FollowingImportedCircle
        let address: ComiketSpaceAddress?
        let place: XCircleSearchPlace?

        var id: Int { imported.id }
        var publicCircleIDs: Set<Int> { Set(imported.publicCircleIDsByCatalogID.values) }
    }

    /// The last "Add to Favorites", kept so it can be undone until the page
    /// closes. Earlier records (a note without a favorite) come back as they
    /// were; new records are deleted through the normal sync.
    struct AddedFavorites: Equatable {
        let count: Int
        fileprivate let previousBookmarks: [MapBookmark]
        fileprivate let addedBookmarks: [MapBookmark]
    }

    /// The last Clear Results, kept so it can be undone until the page
    /// closes or a new search starts: what was stored, and the page as it
    /// was.
    struct ClearedResults {
        fileprivate let state: FollowingImportState
        fileprivate let sources: [ImportedCircleSource]
        fileprivate let matches: [Match]
        fileprivate let favoriteColors: [Int: BookmarkColor]
        fileprivate let selection: Set<Int>
        fileprivate let dismissedIDs: Set<Int>
        fileprivate let addedFromSearchAt: Date?
    }

    // MARK: Registry

    /// Observable so a view that asked for a search before it existed, like
    /// the Profile row, updates when one is opened.
    @MainActor
    @Observable
    fileprivate final class Registry {
        var searches: [Int: XCircleSearch] = [:]
    }

    private static let registry = Registry()

    /// The search of the data source's Comiket. A running search is kept
    /// even when the catalog object was replaced.
    static func shared(for dataSource: CirclemsDataSource) -> XCircleSearch {
        let eventNumber = dataSource.comiket.number
        if let existing = registry.searches[eventNumber],
           existing.dataSource === dataSource || existing.isSearching
        {
            return existing
        }
        let search = XCircleSearch(dataSource: dataSource)
        registry.searches[eventNumber] = search
        return search
    }

    /// The search of `eventNumber` if one was opened in this session.
    static func existing(eventNumber: Int) -> XCircleSearch? {
        registry.searches[eventNumber]
    }

    /// Sign-out and account deletion: stop every search and forget them.
    static func resetAll() {
        for search in registry.searches.values { search.stop() }
        registry.searches.removeAll()
    }

    // MARK: State

    let eventNumber: Int
    private(set) var isLoaded = false
    private(set) var isSearching = false
    private(set) var state: FollowingImportState?
    private(set) var matches: [Match] = []
    /// Favorite colour per match ID; a match is a favorite when any of its
    /// spaces is.
    private(set) var favoriteColors: [Int: BookmarkColor] = [:]
    private(set) var progress = Progress()
    private(set) var searchingUserName: String?
    /// When the search that the person added from was made, kept on this
    /// iPhone so that search's review ends for good once they add.
    private(set) var addedFromSearchAt: Date?
    private(set) var isChangingAccount = false
    private(set) var issue: XCircleSearchIssue?
    private(set) var lastAdded: AddedFavorites?
    private(set) var lastCleared: ClearedResults?
    private(set) var isSaving = false
    private(set) var rateLimitedUntil: Date?
    var selection: Set<Int> = []
    var userName = ""
    var color: BookmarkColor = .orange

    @ObservationIgnored private let dataSource: CirclemsDataSource
    @ObservationIgnored private let client: FollowingImportAPIClient
    @ObservationIgnored private let memory: XCircleSearchMemory
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Catalog circles matched so far, counted as the results count them:
    /// a circle with two spaces is one.
    @ObservationIgnored private var previewMatchedCircles: [Int: CirclemsDataSchema.ComiketCircleWC] = [:]
    @ObservationIgnored private var dismissedIDs: Set<Int>

    init(
        dataSource: CirclemsDataSource,
        client: FollowingImportAPIClient = FollowingImportAPIClient(),
        defaults: UserDefaults = .standard
    ) {
        self.dataSource = dataSource
        self.client = client
        eventNumber = dataSource.comiket.number
        // The account whose database holds these results.
        memory = XCircleSearchMemory(
            publicUserID: dataSource.userDataAccountID,
            eventNumber: eventNumber,
            defaults: defaults
        )
        dismissedIDs = memory.dismissedIDs
        addedFromSearchAt = memory.addedFromSearchAt
    }

    /// The review lasts until the person adds from this search, so stored
    /// results that nothing was added from still offer "Add to Favorites".
    var isReviewing: Bool {
        XCircleSearchRules.isReviewing(
            importedAt: state?.importedAt,
            addedFromSearchAt: addedFromSearchAt,
            matchIDs: Set(matches.map(\.id)),
            favoriteIDs: favoriteIDs
        )
    }

    var phase: Phase {
        if isSearching { return .searching }
        if !isLoaded { return .loading }
        if state == nil || isChangingAccount { return .start }
        return isReviewing ? .review : .results
    }

    var isUserNameValid: Bool {
        XCircleSearchRules.normalizedUserName(userName) != nil
    }

    /// When the next search is allowed, while the 6-hour wait runs.
    var availableAt: Date? {
        let date = [state?.nextAllowedAt, rateLimitedUntil].compactMap { $0 }.max()
        guard let date, date > Date() else { return nil }
        return date
    }

    var favoriteIDs: Set<Int> { Set(favoriteColors.keys) }

    var addCount: Int {
        XCircleSearchRules.idsToAdd(selection: selection, favoriteIDs: favoriteIDs).count
    }

    var sections: [[Match]] {
        XCircleSearchRules.sections(matches, place: \.place)
    }

    // MARK: Loading

    func load() async {
        guard !isSearching else { return }
        do {
            state = try await dataSource.userPlanStore.followingImportState(eventNumber: eventNumber)
            if userName.isEmpty { userName = state?.twitterUserName ?? "" }
            try await reloadMatches()
            if isReviewing, selection.isEmpty {
                selection = XCircleSearchRules.defaultSelection(
                    matchIDs: matches.map(\.id),
                    favoriteIDs: favoriteIDs
                )
            }
        } catch {
            // Left before the results were read: stay unloaded so the next
            // appearance loads again instead of keeping no matches.
            if Task.isCancelled { return }
            issue = .notSaved
        }
        isLoaded = true
    }

    /// Picks up favorites changed elsewhere, for example in a circle's
    /// details opened from the results.
    func refreshFavorites() async {
        guard let bookmarks = try? await dataSource.userPlanStore.allBookmarks(eventNumber: eventNumber)
        else { return }
        favoriteColors = Self.favoriteColors(of: matches, bookmarks: bookmarks)
    }

    // MARK: Searching

    func search() {
        guard let name = XCircleSearchRules.normalizedUserName(userName),
              availableAt == nil,
              !isSearching
        else { return }
        AppTrack.userIntent(.followingImportStarted, data: ["event_number": eventNumber])
        issue = nil
        lastAdded = nil
        lastCleared = nil
        progress = Progress()
        previewMatchedCircles.removeAll()
        searchingUserName = name
        isSearching = true
        searchTask = Task { [weak self] in
            await self?.performSearch(userName: name)
        }
    }

    /// Search again for the account of the stored results.
    func searchAgain() {
        if let name = state?.twitterUserName { userName = name }
        isChangingAccount = false
        search()
    }

    func stop() {
        searchTask?.cancel()
    }

    func changeAccount() {
        isChangingAccount = true
        issue = nil
        userName = ""
    }

    func cancelChangeAccount() {
        isChangingAccount = false
        issue = nil
        userName = state?.twitterUserName ?? ""
    }

    private func performSearch(userName: String) async {
        let trace = Workflow(.following)
        trace.phase("import.catalog")
        defer {
            isSearching = false
            searchingUserName = nil
            searchTask = nil
        }
        do {
            async let circles = dataSource.getCircles()
            async let extensions = dataSource.getCircleExtensions()
            let (catalogCircles, catalogExtensions) = await (circles, extensions)
            let extensionsByCircleID = await Task.detached(priority: .userInitiated) {
                Dictionary(catalogExtensions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }.value
            // Indexed once, while the first page of follows is on its way.
            let handleIndex = Task.detached(priority: .userInitiated) {
                FollowingCircleHandleIndex(circles: catalogCircles, extensions: catalogExtensions)
            }
            trace.phase("import.first_response")
            let payload = try await Workflow.$current.withValue(trace) {
                try await client.importFollowings(
                    twitterUserName: userName,
                    onProgress: { [weak self] update in
                        trace.milestone("import.stream")
                        let index = await handleIndex.value
                        let matches = await Task.detached(priority: .userInitiated) {
                            index.match(accounts: update.followings)
                        }.value
                        await self?.updateProgress(
                            update,
                            matchedCircles: matches.map(\.circle),
                            extensionsByCircleID: extensionsByCircleID
                        )
                    }
                )
            }
            try Task.checkCancellation()
            trace.phase("import.match")
            let index = await handleIndex.value
            let matches = await Task.detached(priority: .userInitiated) {
                index.match(accounts: payload.followings)
            }.value
            let matchedIDs = Set(matches.map(\.publicCircleID))
            trace.phase("import.persist")
            progress.accountsChecked = payload.followings.count
            let sources = matches.map { match in
                ImportedCircleSource(
                    eventNumber: eventNumber,
                    publicCircleID: match.publicCircleID,
                    twitterUserID: match.account.id,
                    twitterUserName: match.account.userName,
                    twitterDisplayName: match.account.name,
                    profilePictureURL: match.account.profilePicture,
                    firstImportedAt: payload.importedAt,
                    lastSeenAt: payload.importedAt
                )
            }
            let newState = FollowingImportState(
                eventNumber: eventNumber,
                twitterUserName: payload.twitterUserName,
                importedAt: payload.importedAt,
                nextAllowedAt: payload.nextAllowedAt,
                followingCount: payload.followings.count,
                matchedCircleCount: matchedIDs.count
            )
            // Results describe one account: another account's search
            // replaces them instead of adding to them.
            if let previous = state,
               previous.twitterUserName.caseInsensitiveCompare(payload.twitterUserName) != .orderedSame
            {
                try await dataSource.userPlanStore.clearFollowingImport(eventNumber: eventNumber)
                setDismissed([])
            }
            try await dataSource.userPlanStore.mergeFollowingImport(state: newState, sources: sources)
            state = newState
            self.userName = payload.twitterUserName
            isChangingAccount = false
            try await reloadMatches(circles: catalogCircles, extensions: catalogExtensions)
            selection = XCircleSearchRules.defaultSelection(
                matchIDs: self.matches.map(\.id),
                favoriteIDs: favoriteIDs
            )
            progress.circlesFound = self.matches.count
            trace.finish(self.matches.isEmpty ? .empty : .success, [.results: self.matches.count])
        } catch is CancellationError {
            trace.finish(.cancelled)
            // Stopped: the earlier results stay.
        } catch let error as URLError where error.code == .cancelled {
            trace.finish(.cancelled)
            // Stopped while the request was open.
        } catch {
            let issue = XCircleSearchIssue(error)
            switch issue {
            case .notSignedIn: trace.finish(.expired)
            case .offline: trace.finish(.offline)
            case .rateLimited: trace.finish(.cooldown)
            case .tooManyFollows: trace.finish(.limit)
            case .didNotFinish: trace.finish(error is DecodingError ? .decoding : .upstream)
            case .notSaved: trace.finish(.failed)
            }
            if case .rateLimited(let until) = issue { rateLimitedUntil = until }
            self.issue = issue
        }
    }

    private func updateProgress(
        _ update: FollowingImportProgress,
        matchedCircles: [CirclemsDataSchema.ComiketCircleWC],
        extensionsByCircleID: [Int: CirclemsDataSchema.ComiketCircleExtend]
    ) {
        guard isSearching else { return }
        for circle in matchedCircles { previewMatchedCircles[circle.id] = circle }
        let circleCount = CatalogCirclePairing.groups(
            circles: Array(previewMatchedCircles.values),
            extensionsByCircleID: extensionsByCircleID
        ).count
        progress = Progress(accountsChecked: update.fetchedCount, circlesFound: circleCount)
    }

    // MARK: Favorites

    func toggleSelection(_ match: Match) {
        guard favoriteColors[match.id] == nil else { return }
        if selection.contains(match.id) {
            selection.remove(match.id)
        } else {
            selection.insert(match.id)
        }
    }

    /// Adds the selected matches that are not favorites yet, in the chosen
    /// colour. Existing favorites are never recoloured.
    func addSelected() {
        let ids = XCircleSearchRules.idsToAdd(selection: selection, favoriteIDs: favoriteIDs)
        let targets = matches.filter { ids.contains($0.id) }
        guard !targets.isEmpty, !isSaving else { return }
        AppTrack.userIntent(
            .favoritesImported,
            data: [
                "event_number": eventNumber,
                "circle_count": targets.count,
                "source": "following_import",
            ]
        )
        let color = color
        isSaving = true
        issue = nil
        Task {
            defer { isSaving = false }
            do {
                let result = try await writeFavorites(targets, color: color)
                lastAdded = AddedFavorites(
                    count: targets.count,
                    previousBookmarks: result.previous,
                    addedBookmarks: result.added
                )
                setAddedFromSearch(state?.importedAt)
                Telemetry.shared.record(.write, .queued, [.count: result.added.count])
            } catch {
                Telemetry.shared.record(.write, .failure(error))
                issue = .notSaved
            }
        }
    }

    func undoAdd() {
        guard let added = lastAdded, !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            let now = Date()
            let restored = added.previousBookmarks.map { bookmark in
                var bookmark = bookmark
                bookmark.modifiedAt = now
                if bookmark.syncState != .pendingDelete { bookmark.syncState = .pendingUpsert }
                return bookmark
            }
            let removed = added.addedBookmarks.map { bookmark in
                var bookmark = bookmark
                bookmark.modifiedAt = now
                bookmark.syncState = .pendingDelete
                return bookmark
            }
            do {
                try await dataSource.userPlanStore.upsert(restored + removed)
                Telemetry.shared.record(.undo, .queued)
                lastAdded = nil
                setAddedFromSearch(nil)
                await refreshFavorites()
                scheduleBookmarkSync()
            } catch {
                Telemetry.shared.record(.undo, .failure(error))
                issue = .notSaved
            }
        }
    }

    /// The star of the results: a favorite is removed, anything else is
    /// added in the chosen colour.
    func toggleFavorite(_ match: Match) {
        guard !isSaving else { return }
        let isFavorite = favoriteColors[match.id] != nil
        AppTrack.userIntent(
            isFavorite ? .favoriteRemoved : .favoriteAdded,
            data: ["event_number": eventNumber, "circle_count": 1, "source": "following_import"]
        )
        let color = color
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                if isFavorite {
                    try await removeFavorites(match)
                } else {
                    _ = try await writeFavorites([match], color: color)
                }
            } catch {
                issue = .notSaved
            }
        }
    }

    /// "Not a Match": hides the circle from the results on this iPhone.
    func dismiss(_ match: Match) {
        var dismissed = dismissedIDs
        dismissed.insert(match.id)
        setDismissed(dismissed)
        matches.removeAll { $0.id == match.id }
        selection.remove(match.id)
        favoriteColors[match.id] = nil
    }

    /// The Undo of the last add lasts until the page closes.
    func leavePage() {
        lastAdded = nil
        lastCleared = nil
        if issue?.canRetry == true { issue = nil }
    }

    func dismissIssue() {
        issue = nil
    }

    /// Forgets the results on this iPhone. Favorites stay.
    func clearResults() async {
        let cleared: ClearedResults?
        do {
            let sources = try await dataSource.userPlanStore.importedCircleSources(eventNumber: eventNumber)
            cleared = state.map {
                ClearedResults(
                    state: $0,
                    sources: sources,
                    matches: matches,
                    favoriteColors: favoriteColors,
                    selection: selection,
                    dismissedIDs: dismissedIDs,
                    addedFromSearchAt: addedFromSearchAt
                )
            }
            try await dataSource.userPlanStore.clearFollowingImport(eventNumber: eventNumber)
        } catch {
            issue = .notSaved
            return
        }
        lastCleared = cleared
        setDismissed([])
        setAddedFromSearch(nil)
        state = nil
        matches = []
        favoriteColors = [:]
        selection = []
        lastAdded = nil
        isChangingAccount = false
        userName = ""
    }

    /// The account whose results the last Clear Results forgot, while it
    /// can still be undone.
    var clearedUserName: String? { lastCleared?.state.twitterUserName }

    /// Stores the cleared results again and shows the page as it was.
    func undoClear() async {
        guard let cleared = lastCleared, !isSearching else { return }
        do {
            try await dataSource.userPlanStore.mergeFollowingImport(
                state: cleared.state,
                sources: cleared.sources
            )
        } catch {
            issue = .notSaved
            return
        }
        lastCleared = nil
        setDismissed(cleared.dismissedIDs)
        setAddedFromSearch(cleared.addedFromSearchAt)
        state = cleared.state
        matches = cleared.matches
        favoriteColors = cleared.favoriteColors
        selection = cleared.selection
        isChangingAccount = false
        issue = nil
        userName = cleared.state.twitterUserName
        // Favorites may have changed while the results were gone.
        await refreshFavorites()
    }

    private func setAddedFromSearch(_ date: Date?) {
        addedFromSearchAt = date
        memory.setAddedFromSearchAt(date)
    }

    private func setDismissed(_ ids: Set<Int>) {
        dismissedIDs = ids
        memory.setDismissedIDs(ids)
    }

    private func writeFavorites(
        _ targets: [Match],
        color: BookmarkColor
    ) async throws -> (previous: [MapBookmark], added: [MapBookmark]) {
        let circles = targets.flatMap(\.imported.circles)
        let publicIDsByCatalogID = targets.reduce(into: [Int: Int]()) {
            $0.merge($1.imported.publicCircleIDsByCatalogID) { first, _ in first }
        }
        let locations = try await dataSource.mapCatalog.bookmarkLocations(
            updateIDs: circles.compactMap(\.updateId)
        )
        let locationsByCatalogID = Dictionary(
            locations.map { ($0.catalogCircleID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let now = Date()
        var bookmarks: [MapBookmark] = []
        var previous: [MapBookmark] = []
        var added: [MapBookmark] = []
        for circle in circles {
            guard let publicCircleID = publicIDsByCatalogID[circle.id],
                  let updateID = circle.updateId,
                  let location = locationsByCatalogID[circle.id]
            else { continue }
            if var existing = try await dataSource.userPlanStore.bookmark(
                eventNumber: eventNumber,
                publicCircleID: publicCircleID
            ) {
                // A favorite made since the results loaded keeps its colour.
                if existing.isFavorite { continue }
                previous.append(existing)
                existing.color = color
                existing.modifiedAt = now
                existing.syncState = .pendingUpsert
                bookmarks.append(existing)
            } else {
                let bookmark = MapBookmark(
                    eventNumber: eventNumber,
                    publicCircleID: publicCircleID,
                    catalogCircleID: circle.id,
                    updateID: updateID,
                    day: location.day,
                    mapID: location.mapID,
                    tableID: location.tableID,
                    subspace: location.subspace,
                    color: color,
                    memo: "",
                    modifiedAt: now,
                    syncState: .pendingUpsert
                )
                added.append(bookmark)
                bookmarks.append(bookmark)
            }
        }
        if !bookmarks.isEmpty {
            try await dataSource.userPlanStore.upsert(bookmarks)
            scheduleBookmarkSync()
        }
        await refreshFavorites()
        return (previous, added)
    }

    private func removeFavorites(_ match: Match) async throws {
        let now = Date()
        var removed: [MapBookmark] = []
        for publicCircleID in match.publicCircleIDs {
            guard var bookmark = try await dataSource.userPlanStore.bookmark(
                eventNumber: eventNumber,
                publicCircleID: publicCircleID
            ), bookmark.isFavorite else { continue }
            bookmark.modifiedAt = now
            bookmark.syncState = .pendingDelete
            removed.append(bookmark)
        }
        if !removed.isEmpty {
            try await dataSource.userPlanStore.upsert(removed)
            scheduleBookmarkSync()
        }
        await refreshFavorites()
    }

    private func scheduleBookmarkSync() {
        guard let coordinator = dataSource.bookmarkSyncCoordinator else { return }
        Task { try? await coordinator.sync() }
    }

    // MARK: Matches

    private func reloadMatches(
        circles: [CirclemsDataSchema.ComiketCircleWC]? = nil,
        extensions: [CirclemsDataSchema.ComiketCircleExtend]? = nil
    ) async throws {
        let sources = try await dataSource.userPlanStore.importedCircleSources(eventNumber: eventNumber)
        let catalogCircles: [CirclemsDataSchema.ComiketCircleWC]
        let catalogExtensions: [CirclemsDataSchema.ComiketCircleExtend]
        if let circles, let extensions {
            catalogCircles = circles
            catalogExtensions = extensions
        } else {
            // Stored results name their circles, so read only those: the
            // whole catalog takes seconds.
            let publicIDs = sources.map(\.publicCircleID)
            catalogExtensions = try await dataSource.getCircleExtensions(publicCircleIDs: publicIDs)
            catalogCircles = await dataSource.getCircles(publicCircleIDs: publicIDs).values
                .sorted { $0.id < $1.id }
        }
        // A cancelled catalog read returns no circles; never keep that as
        // "no matches".
        try Task.checkCancellation()
        let dismissed = dismissedIDs
        let imported = await Task.detached(priority: .userInitiated) {
            FollowingCircleMatcher.resolveImportedCircles(
                sources: sources,
                circles: catalogCircles,
                extensions: catalogExtensions
            ).filter { !dismissed.contains($0.id) }
        }.value
        let locations = (try? await dataSource.mapCatalog.bookmarkLocations(
            updateIDs: imported.flatMap(\.circles).compactMap(\.updateId)
        )) ?? []
        let locationsByCatalogID = Dictionary(
            locations.map { ($0.catalogCircleID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let resolved = imported.map { item in
            makeMatch(item, location: locationsByCatalogID[item.circle.id])
        }
        let bookmarks = try await dataSource.userPlanStore.allBookmarks(eventNumber: eventNumber)
        matches = resolved
        favoriteColors = Self.favoriteColors(of: resolved, bookmarks: bookmarks)
        selection.formIntersection(Set(resolved.map(\.id)))
    }

    private func makeMatch(_ item: FollowingImportedCircle, location: CatalogBookmarkLocation?) -> Match {
        let circle = item.circle
        guard let comiket = dataSource.comiket,
              let location,
              let blockID = circle.blockId,
              let blockOrder = comiket.blocks.firstIndex(where: { $0.externalBlockId == blockID }),
              let halls = comiket.days.first(where: { $0.dayIndex == location.day })?.halls,
              let hallOrder = halls.firstIndex(where: { $0.externalMapId == location.mapID })
        else {
            return Match(imported: item, address: nil, place: nil)
        }
        let address = ComiketSpaceAddress(
            day: location.day,
            hallName: location.resolvedHallName(in: comiket) ?? halls[hallOrder].name,
            blockName: comiket.blocks[blockOrder].name,
            spaceNumber: location.tableID.spaceNumber,
            subspace: item.isCombinedAB ? nil : location.subspace,
            isCombinedAB: item.isCombinedAB
        )
        let place = XCircleSearchPlace(
            day: location.day,
            hallOrder: hallOrder,
            blockOrder: blockOrder,
            spaceNumber: location.tableID.spaceNumber,
            subspace: location.subspace
        )
        return Match(imported: item, address: address, place: place)
    }

    private static func favoriteColors(of matches: [Match], bookmarks: [MapBookmark]) -> [Int: BookmarkColor] {
        let colorsByPublicID = Dictionary(
            bookmarks.compactMap { $0.isFavorite ? ($0.publicCircleID, $0.color) : nil },
            uniquingKeysWith: { first, _ in first }
        )
        return matches.reduce(into: [:]) { result, match in
            if let color = match.publicCircleIDs.sorted().lazy.compactMap({ colorsByPublicID[$0] }).first {
                result[match.id] = color
            }
        }
    }
}
