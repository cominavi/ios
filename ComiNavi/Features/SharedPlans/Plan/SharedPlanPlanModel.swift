import SwiftUI

/// The live state of one open plan, shared by its Plan screen, Circle
/// screens and item sheets: the board, the catalog details, which rows a
/// friend just changed, and which of your changes have not been sent.
@MainActor
@Observable
final class SharedPlanPlanModel {
    let store: SharedPlanStore
    let planID: String
    let me: String?
    let directory: SharedPlanCatalogDirectory
    @ObservationIgnored private let catalogSource: @MainActor () -> CirclemsDataSource?
    /// The catalog the app has now. A model outlives a catalog: the tab can
    /// be the first one on screen before any catalog exists, and the person
    /// can switch the Comiket while the board is open. So this is read each
    /// time and never kept.
    var catalogDataSource: CirclemsDataSource? { catalogSource() }
    /// What the last lookup of `followCatalog` was for.
    @ObservationIgnored private weak var followedCatalog: CirclemsDataSource?
    @ObservationIgnored private var followedHeads: [String]?

    /// Item rows a friend changed, with a generation that plays the row's
    /// highlight once (§7.2).
    private(set) var highlightGenerations: [String: Int] = [:]
    /// A lens asked for from outside the Plan screen (the accessory's
    /// "Nothing left", §5.5); the screen takes it and clears it.
    var requestedLens: SharedPlanBoard.Lens?
    /// Item rows a friend changed in the last 10 seconds.
    private(set) var justChangedItemIDs: Set<String> = []

    @ObservationIgnored private var seenOperationIDs: Set<UUID>?
    @ObservationIgnored private var expiry: [String: Task<Void, Never>] = [:]

    /// When each of your pending changes was first seen (§5.3.3).
    @ObservationIgnored private var unsentGrace = SharedPlanUnsentGrace()
    @ObservationIgnored private var unsentGraceTask: Task<Void, Never>?
    @ObservationIgnored private var unsentGraceDeadline: Date?
    /// Counts the moments a pending change became late, so the rows that
    /// read `unsentItemIDs` draw their clock then.
    private var unsentGraceTick = 0
    @ObservationIgnored private let now: @MainActor () -> Date

    /// The session is trying to connect and an attempt has already failed,
    /// or the first attempt has taken longer than `connectionPatience`. The
    /// reconnect loop goes back to "connecting" before every attempt, so
    /// the status alone cannot tell the first attempt from the tenth. A
    /// session that is connecting reads as offline only while this is set.
    private(set) var connectionIsFailing = false
    /// The board waited for the plan's first sync long enough: an attempt
    /// failed, or the wait took longer than `connectionPatience`. The board
    /// shows then and stays, through every later attempt and while the
    /// session connects at last. The first sync clears it, so a copy that
    /// Try Again rebuilds later waits for its own first sync.
    private(set) var hasStoppedWaitingForFirstSync = false
    @ObservationIgnored private var firstSyncPatienceTask: Task<Void, Never>?
    @ObservationIgnored private let connectionPatience: Duration
    @ObservationIgnored private var connectionPatienceTask: Task<Void, Never>?

    init(
        store: SharedPlanStore,
        planID: String,
        me: String?,
        directory: SharedPlanCatalogDirectory,
        catalogSource: @escaping @MainActor () -> CirclemsDataSource?,
        connectionPatience: Duration = .seconds(5),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.store = store
        self.planID = planID
        self.me = me
        self.directory = directory
        self.catalogSource = catalogSource
        self.connectionPatience = connectionPatience
        self.now = now
        followConnection()
    }

    /// Keeps `connectionIsFailing` and `hasStoppedWaitingForFirstSync` in
    /// step with the session, whether or not a screen is reading the model
    /// at that moment.
    private func followConnection() {
        let (status, isMissingFirstSync) = withObservationTracking {
            (store.syncStatuses[planID], self.isMissingFirstSync)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followConnection() }
        }
        let hasFailed = switch status {
        case .reconnecting?, .quarantined?: true
        default: false
        }

        if hasFailed {
            endConnectionPatience()
            if !connectionIsFailing { connectionIsFailing = true }
        } else if case .connecting? = status {
            // An attempt on a network that does not answer can take as long
            // as the request timeout.
            if !connectionIsFailing, connectionPatienceTask == nil {
                connectionPatienceTask = afterPatience { model in
                    model.connectionPatienceTask = nil
                    model.connectionIsFailing = true
                }
            }
        } else {
            // Connected, or no session: the next one starts with a first
            // attempt of its own.
            endConnectionPatience()
            if connectionIsFailing { connectionIsFailing = false }
        }

        // The wait is timed on its own and not by the attempt: a session
        // starts only after the plan list request, and a connected one can
        // still wait for the member list. Either can take a request timeout.
        if !isMissingFirstSync {
            endFirstSyncPatience()
            // Only a sync that turned editing on ends the exception. Nothing
            // is missing either while a sync issue is recorded, and the board
            // that shows then must not go back to the skeleton.
            if hasStoppedWaitingForFirstSync,
               case .synchronized(mutationsEnabled: true, _)? = status
            {
                hasStoppedWaitingForFirstSync = false
            }
        } else if hasFailed {
            endFirstSyncPatience()
            if !hasStoppedWaitingForFirstSync { hasStoppedWaitingForFirstSync = true }
        } else if !hasStoppedWaitingForFirstSync, firstSyncPatienceTask == nil {
            firstSyncPatienceTask = afterPatience { model in
                model.firstSyncPatienceTask = nil
                model.hasStoppedWaitingForFirstSync = true
            }
        }
    }

    private func afterPatience(_ act: @escaping @MainActor (SharedPlanPlanModel) -> Void) -> Task<Void, Never> {
        Task { [weak self, connectionPatience] in
            try? await Task.sleep(for: connectionPatience)
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }

    private func endConnectionPatience() {
        connectionPatienceTask?.cancel()
        connectionPatienceTask = nil
    }

    private func endFirstSyncPatience() {
        firstSyncPatienceTask?.cancel()
        firstSyncPatienceTask = nil
    }

    var plan: SharedPlan? { store.plans.first { $0.id == planID } }

    /// Set when fetching the member list failed, so the board stops
    /// waiting for it.
    var memberListUnavailable = false

    /// The board waits (§5.2.7) while something of the first sync is missing
    /// and an attempt can still bring it soon: once an attempt has failed,
    /// or the wait has taken too long, the board shows and stays.
    var isWaitingForMembers: Bool {
        guard isMissingFirstSync, !hasStoppedWaitingForFirstSync else { return false }
        switch store.syncStatuses[planID] {
        case nil, .idle?, .connecting?, .connected?, .synchronized?: return true
        default: return false
        }
    }

    /// No member list is on the device yet, or this device cannot edit until
    /// the session connects. A board shown now names friends "Someone" and
    /// you as having left, and the notices are decided from it ("Connect
    /// once to start editing" a second before editing turns on).
    var isMissingFirstSync: Bool {
        // An archived plan has no session to wait for.
        guard plan?.lifecycle == .active else { return false }
        if store.membersByPlanID[planID] == nil, !memberListUnavailable { return true }
        if case .synchronized? = store.syncStatuses[planID] { return false }
        // Only the missing connection is waited for; unsent changes keep
        // editing off whatever the session does.
        return store.localEditLimit(planID: planID) == nil
            && store.documentSnapshots[planID]?.syncIssue == nil
            && !store.permitsContentMutations(planID: planID)
    }

    /// The open catalog is this plan's Comiket and has not looked up the
    /// plan's circles yet. A board shown now has no day or hall headings
    /// and no circle names, and every row moves down a moment later when
    /// they arrive, so the board waits for the first lookup, which reads
    /// the device's catalog. Circles added later do not hide the board.
    var isWaitingForCatalog: Bool {
        guard store.boardSources[planID]?.circles.isEmpty == false, isCatalogOpen else {
            return false
        }
        return !directory.hasLookedUp
    }

    /// The open catalog is ready and is this plan's Comiket.
    var isCatalogOpen: Bool { openCatalog != nil }

    /// The open catalog, only while it is ready and is this plan's Comiket.
    /// Everything that reads circles for the plan uses this one: a circle
    /// of another Comiket must never get into the plan.
    var openCatalog: CirclemsDataSource? {
        guard let plan, let dataSource = catalogDataSource, dataSource.readiness == .ready,
              dataSource.loadedComiketNumber == plan.comiketNo
        else { return nil }
        return dataSource
    }

    var board: SharedPlanBoard? {
        guard !isWaitingForMembers, !isWaitingForCatalog else { return nil }
        return store.board(planID: planID, me: me, places: directory.places)
    }

    /// The catalog that names this plan's circles is not open (§5.2.6).
    var otherComiket: Int? {
        guard let plan else { return nil }
        if directory.comiketNo == plan.comiketNo { return nil }
        if let open = catalogDataSource?.loadedComiketNumber, open == plan.comiketNo { return nil }
        return plan.comiketNo
    }

    /// The plan's event is over. The days in the directory can be those of
    /// another Comiket, which say nothing about this plan.
    var isEventOver: Bool {
        guard let plan, directory.covers(comiketNo: plan.comiketNo) else { return false }
        return directory.isPastLastDay()
    }

    func catalog(_ wcID: Int) -> SharedPlanCatalogCircle? { directory.circles[wcID] }

    /// "QP:flapper", or "C105 circle" while the catalog is not open.
    func circleName(_ wcID: Int) -> String {
        if let name = directory.circles[wcID]?.name, !name.isEmpty { return name }
        if let otherComiket {
            return String(localized: "C\(otherComiket) circle", table: "SharedPlans", comment: "A circle whose catalog is not open; the argument is the Comiket number")
        }
        return ""
    }

    // MARK: Circle page and map

    /// The circle is in the open catalog, so it has a circle page and a
    /// place on the map (§5.4, §5.10).
    func hasCirclePage(_ wcID: Int) -> Bool {
        isCatalogOpen && catalog(wcID) != nil
    }

    /// The catalog record the circle page shows, read from the device, so
    /// the page is complete when it is pushed (§5.10).
    func circlePage(_ wcID: Int) async -> SharedPlanCirclePage? {
        guard hasCirclePage(wcID), let dataSource = openCatalog,
              let record = await dataSource.getCircles(publicCircleIDs: [wcID])[wcID]
        else { return nil }
        return SharedPlanCirclePage(circle: record, dataSource: dataSource)
    }

    /// The Map tab at the circle's space, the way a shared location link
    /// opens it.
    func showOnMap(_ wcID: Int) {
        guard let dataSource = openCatalog else { return }
        Task {
            guard let location = try? await dataSource.mapCatalog.bookmarkLocations(publicCircleIDs: [wcID]).first,
                  let shared = SharedComiketLocation(
                      eventNumber: dataSource.comiket.number,
                      sceneID: .init(day: location.day, mapID: location.mapID),
                      tableID: location.tableID,
                      subspace: location.subspace
                  )
            else {
                AppToast.showError(String(localized: "Couldn't find this space on the map"), subtitle: nil)
                return
            }
            AppData.sharedLocationInbox.receive(url: shared.url)
        }
    }

    // MARK: Loading

    /// Loads the board and the member list, then keeps the catalog details
    /// in step with the circles. Runs for the life of the Plan screen.
    func load() async {
        let trace = Workflow(.content)
        trace.phase("plan.board")
        await store.loadBoard(planID: planID)
        observeLedger()
        trace.phase("plan.catalog")
        await loadCatalog()
        trace.finish(board == nil ? .pending : .ready)
        try? await store.refreshAllAllocationMembers(planID: planID)
    }

    /// Your map favorites for this plan's Comiket, for Add to Plan (§5.8).
    func favoriteWCIDs() async -> [Int] {
        guard let plan, let dataSource = openCatalog else { return [] }
        let bookmarks = (try? await dataSource.userPlanStore.allBookmarks(eventNumber: plan.comiketNo)) ?? []
        return Array(Set(bookmarks.filter(\.isFavorite).map(\.publicCircleID)))
    }

    /// Every circle of this plan's catalog, for Add to Plan's search, or
    /// nil while that catalog is not open.
    func circleSearch() async -> SharedPlanCircleSearch? {
        await directory.circleSearch(dataSource: openCatalog)
    }

    /// Looks the plan's circles up whenever its catalog opens or the plan
    /// gets circles, whether or not the Plan screen is on top: a circle
    /// opened from a notification covers it before the catalog is open.
    func followCatalog() {
        let (catalog, heads) = withObservationTracking {
            (openCatalog, store.boardSources[planID]?.heads)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followCatalog() }
        }
        // A newer version of the same Comiket's catalog is another catalog,
        // so this compares the instance and not the Comiket number.
        guard catalog !== followedCatalog || heads != followedHeads else { return }
        followedCatalog = catalog
        followedHeads = heads
        guard catalog != nil, heads != nil else { return }
        Task { await loadCatalog() }
    }

    func loadCatalog() async {
        guard let plan, let source = store.boardSources[planID] else { return }
        await directory.load(
            wcIDs: source.circles.map(\.key.wcID),
            planComiketNo: plan.comiketNo,
            dataSource: catalogDataSource
        )
    }

    // MARK: Editing

    /// Why ticks, verbs and Me Too are off, or nil when editing works (§8.1).
    var disabledReason: String? {
        if let plan, plan.lifecycle != .active {
            if plan.role == .owner {
                return String(localized: "Archived. You can reopen it.", table: "SharedPlans", comment: "Why editing is off, for the plan's owner")
            }
            if let owner = store.membersByPlanID[planID]?.first(where: { $0.role == .owner }) {
                return String(localized: "Archived. Only \(owner.displayName) can reopen it.", table: "SharedPlans", comment: "Why editing is off; the argument is the plan's owner")
            }
            return String(localized: "This plan is archived.", table: "SharedPlans", comment: "Why editing is off")
        }
        if let limit = store.localEditLimits[planID] {
            switch limit {
            case let .syncBacklog(_, pending):
                return String(localized: "Go online to share \(pending) earlier changes", table: "SharedPlans", comment: "Why editing is off")
            case .compactionRequired:
                return String(localized: "This plan is too large to add more. Remove old items or start a new plan.", table: "SharedPlans", comment: "Why editing is off")
            }
        }
        if store.documentSnapshots[planID]?.syncIssue != nil {
            return String(localized: "Share or discard your earlier changes first", table: "SharedPlans", comment: "Why editing is off")
        }
        if !store.permitsContentMutations(planID: planID) {
            return String(localized: "Connect once to start editing", table: "SharedPlans", comment: "Why editing is off")
        }
        return nil
    }

    var context: SharedPlanBoardRows.Context {
        let reason = disabledReason
        return SharedPlanBoardRows.Context(
            canEdit: reason == nil,
            disabledReason: reason,
            unsentItemIDs: unsentItemIDs,
            justChangedItemIDs: justChangedItemIDs,
            highlightGenerations: highlightGenerations
        )
    }

    /// Items with a change of yours that is late: not acknowledged while
    /// offline, or after 5 seconds online (§5.3.3). A change that is sent
    /// at once never draws the clock (owner feedback 2026-12-18).
    var unsentItemIDs: Set<String> {
        _ = unsentGraceTick
        let pendingIDs = Set(store.documentSnapshots[planID]?.pendingOperationIDs ?? [])
        let time = now()
        unsentGrace.update(pending: pendingIDs, now: time)
        scheduleUnsentGrace(now: time)
        guard !pendingIDs.isEmpty,
              let source = store.boardSources[planID],
              let board
        else { return [] }
        let offline = isOffline
        var result: Set<String> = []
        for entry in source.ledger
        where pendingIDs.contains(entry.operationID)
            && unsentGrace.isLate(entry.operationID, offline: offline, now: time) {
            if let id = itemID(for: entry, in: board) { result.insert(id) }
        }
        return result
    }

    /// Wakes the rows when the next pending change turns late.
    private func scheduleUnsentGrace(now time: Date) {
        guard let deadline = unsentGrace.nextDeadline(now: time) else { return }
        if unsentGraceTask != nil, let scheduled = unsentGraceDeadline, scheduled <= deadline { return }
        unsentGraceTask?.cancel()
        unsentGraceDeadline = deadline
        unsentGraceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(deadline.timeIntervalSince(time)))
            guard !Task.isCancelled, let self else { return }
            self.unsentGraceTask = nil
            self.unsentGraceDeadline = nil
            self.unsentGraceTick += 1
        }
    }

    // MARK: Changes from others (§7.2)

    /// Diffs the operation ledger: each new operation by someone else
    /// highlights the row it changed.
    func observeLedger() {
        guard let source = store.boardSources[planID] else { return }
        let ids = Set(source.ledger.map(\.operationID))
        guard let seen = seenOperationIDs else {
            seenOperationIDs = ids
            return
        }
        let fresh = source.ledger.filter { !seen.contains($0.operationID) && $0.actorUserID != me }
        seenOperationIDs = ids
        guard !fresh.isEmpty, let board else { return }
        for entry in fresh {
            guard let id = itemID(for: entry, in: board) else { continue }
            highlightGenerations[id, default: 0] += 1
            justChangedItemIDs.insert(id)
            expiry[id]?.cancel()
            expiry[id] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.justChangedItemIDs.remove(id)
            }
        }
    }

    /// The item row an operation changed, if it changed one.
    private func itemID(for entry: SharedPlanBoardSource.LedgerEntry, in board: SharedPlanBoard) -> String? {
        guard let wcID = entry.wcID, let circle = board.circle(wcID) else { return nil }
        if let needID = entry.needID,
           let item = circle.items.first(where: { $0.wants.contains { $0.needID == needID } })
        {
            return SharedPlanBoardRows.itemID(wcID: wcID, hash: item.hash)
        }
        if let key = entry.payload["key"]?.stringValue,
           let hash = key.split(separator: ".", maxSplits: 1).last.map(String.init),
           key.hasPrefix("so1.") || key.hasPrefix("pp."),
           circle.items.contains(where: { $0.hash == hash })
        {
            return SharedPlanBoardRows.itemID(wcID: wcID, hash: hash)
        }
        return nil
    }

    // MARK: Sync text (§8.2)

    /// The subtitle: "C104 · 6 people", or what is not up to date.
    var subtitle: String {
        if store.boardSources[planID] == nil {
            return String(localized: "Getting the plan…", table: "SharedPlans", comment: "Subtitle while the plan is first downloaded")
        }
        let status = store.syncStatuses[planID] ?? .idle
        if case .quarantined = status {
            return String(localized: "Changes Not Shared", table: "SharedPlans", comment: "Short plan subtitle while sharing is paused")
        }
        // Why editing is off says more than "Offline" (§8.1): a device that
        // has never connected is refused, not out of signal.
        if let disabledReason { return disabledReason }
        switch status {
        case .quarantined:
            break
        case .connecting where !connectionIsFailing:
            // The first attempt of a session: not offline yet.
            break
        case .connecting, .reconnecting:
            let pending = store.documentSnapshots[planID]?.pendingOperationIDs.count ?? 0
            if pending > 0 {
                return String(localized: "Offline · \(pending) changes shared once online", table: "SharedPlans", comment: "Sync text")
            }
            return String(localized: "Offline", table: "SharedPlans", comment: "Sync text")
        case .idle, .connected, .synchronized:
            break
        }
        let count = board?.members.values.filter(\.isActive).count ?? 0
        let people = String(localized: "\(count) people", table: "SharedPlans", comment: "How many people are in the plan")
        guard let plan else { return people }
        return "C\(plan.comiketNo)" + SharedPlanText.separator + people
    }

    /// A session that is connecting for the first time is not offline:
    /// every open starts there, and most leave it within a second.
    var isOffline: Bool {
        switch store.syncStatuses[planID] ?? .idle {
        case .connecting: connectionIsFailing
        case .reconnecting, .quarantined: true
        default: false
        }
    }

    /// Active members, you first, then in the order they joined.
    var people: [SharedPlanBoard.Member] {
        guard let board else { return [] }
        let active = board.members.values.filter(\.isActive).sorted { $0.colorIndex < $1.colorIndex }
        let mine = active.filter { $0.userID == me }
        return mine + active.filter { $0.userID != me }
    }
}

/// A circle's catalog page, pushed from the Circle screen's header or a
/// circle row's menu (§5.10). Two pages are the same when they show the
/// same circle of the same Comiket.
struct SharedPlanCirclePage: Hashable {
    let circle: CirclemsDataSchema.ComiketCircleWC
    let dataSource: CirclemsDataSource

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.circle.id == rhs.circle.id && lhs.circle.comiketNo == rhs.circle.comiketNo
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(circle.id)
        hasher.combine(circle.comiketNo)
    }
}
